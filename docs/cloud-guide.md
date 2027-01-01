# Cloud guide

How to run the shop on a managed Kubernetes cluster with managed services. Design reasons: `docs/adr/0015-cloud-overlay.md`. Threats: `docs/threat-model.md` (the rows named below). The kind setup stays the reference for everything this page does not change: `README.md`, `docs/release-and-rollback.md`.

Nothing in this repository applies the cloud overlay. `deploy/k8s/overlays/cloud` is a template that renders and passes a guard; whether the services it names behave as described is untested until you run it (R59, risk of render-only drift in ADR 0015). Read "Template values to replace" before the first apply.

## Versions

Checked on 2026-12-07 against upstream releases and CRDs. Nothing in this repository installs External Secrets or cert-manager, so neither is pinned in `deploy/versions.mk`; pin them where you install them.

| Item | Version | Published | Note |
|---|---|---|---|
| External Secrets Operator | v2.15.0 | 2026-11-10 | `external-secrets.io/v1` is the served and stored API; `v1beta1` is deprecated and not served |
| cert-manager | v1.21.3 | 2026-10-23 | Latest stable (v1.22.0-alpha.0 is a pre-release). `cert-manager.io/v1` |
| Envoy Gateway | v1.10.0 | 2026-11-06 | Pinned by digest in `deploy/versions.mk` (`ENVOY_GATEWAY_IMAGE`); the proxy image is the binary's digest-pinned default |
| Calico (kind only) | v3.32.4 | 2026-11-11 | Not used in the cloud: use your provider's CNI if it enforces NetworkPolicy |
| Keycloak | 26.8.4 | | `proxy-headers` and `proxy-trusted-addresses` exist at this version (compared in the source on 2026-12-29) |
| Kubernetes | 1.36 | | The Pod Security labels in the base are `restricted` at `v1.36` |

## Apply the checked render, not the overlay

`make k8s-cloud-guard` stages the overlay, adds the three shop image digests of `overlays/gitops` in a stage-only wrapper kustomization, renders it and checks the result. The checked render is written to `build/cloud-guard/cloud.yaml`. Apply those bytes:

```
make k8s-cloud-guard
kubectl apply -f build/cloud-guard/cloud.yaml
```

The committed overlay alone renders `ghcr.io/alui07/shop/<name>:latest`, a tag publishing never pushes, so a raw `kubectl apply -k` or a pipeline that renders the overlay fails to pull. The committed file names the repositories without digests on purpose: digest pull requests never touch it, and the checked render always carries signed digests (D84).

The kept render is written only when the guard runs on the real tree (`CLOUD_DEPLOY_DIR=deploy`); each run stages in its own temporary directory, so a probe run never overwrites the file you apply.

The digests come from the gitops overlay, which moves by reviewed pull request (ADR 0014), so they lag by one publish. **The first cloud install needs a Keycloak digest built at or after slice 6c.** An older image carries a realm with the literals `sslRequired: external` and SMTP host `mailpit`; the overlay still sets `SHOP_SMTP_HOST`, so the `import` guard passes, and `--override false` imports that realm once and never again, so later images do not fix it. The guard reads the repository's realm, not the image's. Before go-live run `kc.sh export` for the realm (a one-off pod from the same image and database) and check that `sslRequired` is `all` and the SMTP host is yours. If not, fix the live realm through the admin API.

## Expected files

The guard compares the render with committed, reviewed files, not with base (a base edit in the same pull request would otherwise pass). `make/cloud-render.expected.json` holds every object of the cloud render except the Deployments' `image` and `env` (checked by their own rules) and the `EnvoyProxy` (its own hand-maintained file, `make/cloud-envoyproxy.expected.json`, which regeneration never writes). Routes, the Gateway, the Certificate, `db-ca`, the egress policies, Services, HPAs, PDBs and the Namespace are in it, so **a real deployment that changes hosts, the database CA, egress addresses, routes or Services regenerates it with `make cloud-guard-expected-update` and reviews the diff** (the file is generated and exempt from the 500-line rule). A base change that alters it shows as a diff of a guard file. The ExternalSecrets are in the expected file too, so changing which stored key feeds which Secret needs a reviewed expected-file diff. A real deployment edits the SecretStore or an ExternalSecret and the expected file together, in one reviewed change.

Your pipeline's kustomize may differ from the guard's (`KUBECTL_IMAGE`); the guard parses what its version renders (R100). Apply the checked file, or run the same checks with your version.

## Template values to replace

Replace every value below in `deploy/k8s/overlays/cloud/`, then run `make k8s-cloud-guard`. Where a value sits in an expected file (the SecretStore, the ExternalSecret keys), run `make cloud-guard-expected-update` and review its diff. The RFC 5737 addresses are documentation ranges, so a copy that forgets one reaches nothing.

| Value | Template | Where |
|---|---|---|
| Shop host | `shop.example.com` | Gateway listener, both HTTPRoutes, Certificate, `SHOP_PUBLIC_ORIGIN` |
| Identity host | `id.example.com` | Gateway listener, Certificate, `SHOP_AUTH_ISSUER`, `KC_HOSTNAME` |
| Image repositories | `ghcr.io/alui07/shop/{api,web,keycloak}` | `images:` in the kustomization, and the guard's prefix |
| Pod range | `10.32.0.0/14` | `KC_PROXY_TRUSTED_ADDRESSES`, `SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES` (the same CIDR; Tomcat accepts CIDR, `RemoteIpValveTest`); the guard requires them equal and rejects overlapping `ipBlock`s |
| Shop Postgres | `shop-db.example.internal`, egress `192.0.2.10/32:5432` | JDBC URL, `api-egress` |
| Keycloak Postgres | `keycloak-db.example.internal`, egress `192.0.2.11/32:5432` | `KC_DB_URL`, `keycloak-egress` |
| Cache | `cache.example.internal`, egress `198.51.100.10/32:6379` | `SPRING_DATA_REDIS_HOST`, `api-egress` |
| SMTP | `smtp.example.com:587`, from `orders@example.com`, egress `203.0.113.10/32:587` | API mail env, Keycloak realm variables, both egress policies |
| Database CA | placeholder PEM in `db-ca.yaml` | ConfigMap `db-ca`, mounted at `/etc/shop/db-ca/` |
| Secret store | `SecretStore` `cloud` with your provider block | `secret-store.yaml` |
| Secret paths | `shop/<name>` | `remoteRef.key` in `external-secrets.yaml` |
| Certificate issuer | `ClusterIssuer` `cloud` | `certificate.yaml`, created by you |

## Postgres

Use a managed PostgreSQL with TLS, PITR backups and two instances: one for the shop, one for Keycloak (the template names both).

- **Roles.** The API connects as the application role. Create the audit table owner as a separate role that the application cannot become, so it cannot drop or disable the audit triggers (R21). Migrations (Flyway) need the owner role: run them from a job with that role, or give the API the owner role knowingly and accept R21.
- **TLS.** The URLs end `?sslmode=verify-full&sslrootcert=/etc/shop/db-ca/ca.crt`. Put the provider's CA bundle in `db-ca.yaml`. `verify-full` checks the host name against the certificate, so use the name the provider certificate carries.
- **Backups.** Turn on PITR and set retention to the longest period you can justify against erasure (see "Retention and erasure"). Backups hold personal data and the audit log.
- **Restore drill.** Before launch, restore to a new instance at a point in time, point a scratch copy of the overlay at it and sign in. Repeat after any major version upgrade. A backup never restored is not a backup.

## Cache

Use a managed Valkey-compatible service with TLS and AUTH, as a standalone endpoint (not cluster mode): the rate limiter's Lettuce client talks to one node (ADR 0013).

- The password must not be empty. A managed cache with an empty password has AUTH disabled, and `valkey-auth` would then hand the API an empty string without failing. Create the secret with a generated value and check that an unauthenticated `PING` is refused.
- `SPRING_DATA_REDIS_SSL_ENABLED=true` is set and checked by the guard. The JVM trusts its default CA store. A cache with a private CA needs a Spring SSL bundle (`spring.ssl.bundle.pem.<name>.truststore.certificate` and `spring.data.redis.ssl.bundle`) pointing at a mounted file. The template allows one extra volume only (`db-ca`), so a private cache CA means adding its PEM to `db-ca.yaml` and widening the guard's volume allow-list in the same change.
- A restart of the cache signs everyone out, as Valkey in kind does. The catalog keeps working while it is down (ADR 0012).

## Identity

Keycloak uses the managed database and runs behind the same Gateway on its own host.

- **Distinct hostnames (R4).** Shop and identity hosts differ, so `__Host-` cookies are never shared. The guard requires different hosts and `KC_HOSTNAME` equal to the issuer's host.
- **`sslRequired: all` (R7).** The realm placeholder `SHOP_SSL_REQUIRED` defaults to `all`; the cloud sets `all` and the guard requires it. Keycloak's own back channel (`SHOP_AUTH_INTERNAL_REALM_URL`, `http://keycloak:8080`) is plain http inside the cluster. First-run check: sign in and confirm that the API's token and key fetches still work with `all`; if Keycloak refuses the internal http, route the back channel through TLS instead of relaxing `sslRequired`. This is not provable locally (E19).
- **Proxy headers (R67).** `KC_PROXY_HEADERS=xforwarded` with `KC_PROXY_TRUSTED_ADDRESSES` set to the pod range, so Keycloak's events and lockout see the client address. The Keycloak ingress policy (equal to base's) is what stops another pod forging `X-Forwarded-For`. Alert per IP on failed logins: one address can still lock a victim's account.
- **Realm import (D96).** Base runs `import --override true`, which re-creates the realm at every start. That is right for kind and wrong here: it deletes registered customers and rotates the signing keys. The cloud `import` init container runs `--override false`, which imports only when the realm is absent, and the guard pins that command. The cloud import also reads one file (`import --file /opt/keycloak/data/import/shop-realm.json --override false --optimized`), not the folder: kind and compose keep `--dir` for the local test-users file, but `--dir` reads every `*-realm.json` and `*-users-*.json` in the folder. Consequence: **a change to `shop-realm.json` is not applied on a running cloud realm.** Apply realm changes through the admin API or `kcadm.sh` (or a one-off migration job), and keep `shop-realm.json` equal to the result so a fresh realm matches. Never switch the cloud to `--override true` to roll out a change. The `import` container also inherits `KC_SPI_CONNECTIONS_JPA__QUARKUS__MIGRATION_STRATEGY=update` from base, and the guard requires exactly that value. The variable lets `import` migrate the database after a Keycloak upgrade; by default `import` refuses an older schema, also when the realm exists, and the server would never start. Back up the database before an upgrade. The pod spec alone is not the realm input: the pod spec and the pinned recipe (the Dockerfile byte-equal to `make/keycloak-dockerfile.expected`, `deploy/keycloak/` holding only `Dockerfile`, `shop-realm.json` and `.trivyignore.yaml`, and the `quay.io/keycloak/keycloak` base repository) together are. Changing the Dockerfile needs `make cloud-guard-expected-update` and a reviewed diff of `make/keycloak-dockerfile.expected`. The upstream Keycloak image at the pinned digest is trusted. `KEYCLOAK_IMAGE` must appear on exactly one line of `deploy/versions.mk`, and the guard compares it with the value make itself resolves, so a second assignment, `override` or a command-line value fails (E40). Every line of `deploy/versions.mk` must be blank, a comment without a backslash, or `NAME := <pin>`, so no include, conditional, target-specific or `$(shell …)` line can give the build run another value (E41). Names must end in `_IMAGE`, `_VERSION`, `_REF` or `_SHA256` and appear once, so the file cannot set `MAKEFLAGS`, `SHELL` or a guard input (E42). The build pipeline (the Makefile `keycloak-build` target, `deploy/k8s-tools/publish-images.sh`, the workflows) can still swap the image; review changes there like a Dockerfile change.
- **Realm variables.** The `import` container takes `SHOP_SSL_REQUIRED`, `SHOP_SMTP_HOST`, `SHOP_SMTP_PORT`, `SHOP_SMTP_FROM`, `SHOP_SMTP_AUTH`, `SHOP_SMTP_STARTTLS`, `SHOP_SMTP_USER`, `SHOP_SMTP_PASSWORD`, `SHOP_ACCESS_TOKEN_LIFESPAN` (`300`, digits only) and `SHOP_REGISTRATION_ALLOWED` (self-registration; default `true`, set to `true` by the overlay and required by the guard). To close registration, change the overlay and the guard rule in `make/cloud-env-lib.jq` together; on a realm that was already imported, change it through the admin API too. The realm field must stay exactly `${SHOP_REGISTRATION_ALLOWED:true}`. Defaults are secure (`all`, auth and STARTTLS `true`, no host: an unset host fails the import). The guard reads the realm file the way Keycloak does: it rejects `\u` in the raw text, substitutes every `${NAME:default}` with the `import` container's value (else the default), fails on a duplicate key in the result and checks the resolved values (`sslRequired` `all`, SMTP host, port, from, auth `true`, starttls `true`, ssl `false`). Keycloak substitutes realm placeholders from the whole process environment, the image's `ENV` included, so the `import` container sets every `SHOP_` placeholder and runs `unset username email firstName lastName` before `exec`; Keycloak then leaves those message keys as written. The guard pins the whole command and requires every `SHOP_` placeholder name on the container. The guard fails on a duplicate key, including one repeated right after its first occurrence. The realm holds no `users` and no `credentials`; test users live only in the local overlay (ADR 0006). The SMTP credentials from the store are pasted unescaped into the JSON, so whoever can write that secret can break or alter the realm: treat write access to `shop-mail` as realm-admin.
- **The SMTP password lives in Keycloak's database.** The import writes it into the realm, so it is stored there, and a database backup holds it. It is not read again from the Secret after the first import (`--override false`): rotate it through the admin API as well as the store.
- **Initial admin.** Keycloak's bootstrap admin is a first-run credential. Remove or rotate it after creating named admins, and put the admin console behind your own access control, not the public route (the base route already hides `clients-registrations`).

## Secrets

`make secrets` and the `.cache/secrets/shop.env` file are for local use only. In the cloud every Secret comes from an `ExternalSecret` (External Secrets Operator v2.15.0, 2026-12-07), and the guard rejects any `Secret` object in the render.

- **Namespaced store (D97).** The template's `SecretStore` `cloud` lives in `shop`. A `ClusterSecretStore` is readable by `ExternalSecret`s in every namespace, so one compromised namespace could read the shop's keys. Configure the provider block with workload identity, not a static key. The template is AWS Secrets Manager with no `auth` block (the controller's own identity); with IRSA add `auth.jwt.serviceAccountRef` naming a service account annotated with the IAM role, or the GCP and Azure equivalents. The guard allows only the template's shape, so change the store, the expected file and the guard's store rule together.
- **IAM scoped to `shop/`.** Every `remoteRef.key` starts with `shop/` (the guard checks it). Scope the store's identity to that prefix, read-only, so a stolen store identity cannot read other secrets.
- **Alert on `Ready=False`.** An `ExternalSecret` that cannot refresh leaves the old value in place and sets `Ready=False`. Alert on it (the operator exposes `externalsecret_status_condition`) and on failed syncs. If the store is unreachable at first start, pods wait with `CreateContainerConfigError` rather than starting empty: `optional: true` is forbidden by the guard.
- **Keys.** `shop-db-app`, `keycloak-db-app` (`username`, `password`), `valkey-auth` (`VALKEY_PASSWORD`), `shop-auth` (`SHOP_AUTH_CLIENT_SECRET`), `shop-payment` (`SHOP_PAYMENT_WEBHOOK_SECRET`), `shop-mail` (`SMTP_USERNAME`, `SMTP_PASSWORD`). Each `ExternalSecret` lists its keys explicitly, with `refreshInterval: 1h`; `dataFrom`, `sourceRef` and `template` are rejected, and the expected file pins each `(Secret, key)` to its `remoteRef.key`. Review a `db-ca.yaml` diff like a key change: its content is a template value the guard does not pin, and a swapped CA changes whom the API trusts as its database.
- **Rotation.** Pods read Secrets at start, so a refreshed value reaches them at the next restart (a Reloader or a rollout after the refresh). The webhook secret signs and verifies with one value (R39): rotate it by agreeing a new value with the provider, storing it, restarting the API and updating the provider in one window; two-key support does not exist. `docs/release-and-rollback.md` has the kind procedure.

## TLS and HSTS

- **Listeners.** Two HTTPS listeners on 443, `https` (shop host) and `idp` (identity host), both `Terminate`, with `certificateRefs` to the Secret `shop-tls`. There is no port 80 listener (D88): clients that type `http://` get a connection failure until HSTS has been seen once.
- **Certificate.** `certificate.yaml` asks cert-manager (v1.21.3, 2026-12-07) for `shop-tls` covering both hosts from the `ClusterIssuer` `cloud`. With no port 80, HTTP-01 cannot work: use **ACME DNS-01** and give cert-manager a DNS credential scoped to the one zone (an Issuer credential is a secret of its own; store it through the same store).
- **HSTS.** Every route rule with a backend sets `Strict-Transport-Security: max-age=31536000; includeSubDomains` (ADR 0004). The guard requires it. Do not add `preload` before every subdomain of the zone is HTTPS-only for good.
- **Mixed traffic.** Between Envoy and the pods traffic is plain http inside the cluster, as in kind. If your threat model includes the node network, add mesh or CNI encryption.

## Load balancer and client address

`envoy-proxy.yaml` (`shop-proxy`) makes Envoy's Service a `LoadBalancer` with `externalTrafficPolicy: Local` and two replicas (A27). Use an L4 (TCP) balancer that preserves the client address: an L7 balancer in front would put its own address in every request and make every per-IP limit one bucket. `Local` keeps the source address and skips the second hop; it also means a node with no Envoy pod fails the balancer's health check, which is wanted.

Envoy removes inbound `X-Forwarded-For` and related headers (`numTrustedHops: 0`, the base policy, kept equal by the guard), Tomcat and Keycloak trust only the pod range. Verify after the first apply: `curl -H 'X-Forwarded-For: 203.0.113.9' https://shop.example.com/api/...` must log your address, not the forged one (`limits-access-log-test.sh` does this in kind).

## Demo sign-in

The cloud overlay does not turn demos on, and `k8s-loadtest-guard` refuses `SHOP_DEMO_ENABLED` in any overlay but `public`. Demos also need the fake payment provider, which the cloud overlay does not use (ADR 0017).

## Payment and mail

- **Payment (P19, R47).** The overlay sets `SHOP_PAYMENT_PROVIDER=real`. No real provider exists in the code, so the API fails at startup until you add one: that is the fail-closed state, and the guard rejects every other value and every way of spelling the variable. Implementing a provider is its own slice. It needs its own signing secret (R47), an allow-list of its address ranges at the Gateway (R73: its retries come in bursts from few addresses and the 20 a second webhook rule throttles them), and an egress rule for its API, which the template does not have (D87).
- **Mail (R54).** Mail goes to `smtp.example.com:587` with STARTTLS required (`…STARTTLS_ENABLE` and `…STARTTLS_REQUIRED` both set). Check the server identity: set `mail.smtp.ssl.checkserveridentity=true` for the API (`SPRING_MAIL_PROPERTIES_MAIL_SMTP_SSL_CHECKSERVERIDENTITY`, which the guard's env allow-list has to be taught) and confirm on first run that Keycloak validates the provider's certificate (its truststore and hostname verification policy), since the realm has no switch for it. A provider with SPF, DKIM and DMARC set up for the `From` domain keeps verification mail out of spam.

## Abuse, privacy and clocks

- **CAPTCHA (R36).** Free accounts make every cap per account. Add a CAPTCHA to registration (Keycloak's registration flow supports one) and to checkout if abuse shows. Neither exists in the code.
- **Retention and erasure (R27, R45).** `orders.email`, `order_email` and the actor names in the append-only audit log are personal data. Decide a retention period, delete or anonymise past it, and write the erasure procedure: the log blocks updates and deletes by trigger, so erasing an actor means the owner role disables the trigger, rewrites the rows and re-enables it, each step logged outside the database. Backups keep the old data until they expire.
- **NTP (R75).** Bucket4j refills by each API replica's wall clock. Keep node clocks synced (the provider's time service is enough) and alert on skew.
- **Keycloak memory (R129).** This template routes `/realms/shop`, where one address can exhaust Keycloak's memory without signing in. Before you apply it, limit rate, body size and URL length on all of `/protocol/openid-connect/`.
- **Global rate limits (R65).** Envoy's limits are per replica, so with two replicas the effective limit is double, and they reset when Envoy restarts. The upgrade is Envoy Gateway global rate limiting: a ratelimit Deployment with its own Redis, NetworkPolicies and memory (ADR 0013). Kind uses local limits, so no ratelimit Deployment exists in this repository and its image is not pinned: the chart's default is by tag. When you add it, pin it by digest and extend the guard's kind allow-list.

## Egress

The template allows only the four addresses above, with ports, and the guard rejects `0.0.0.0/0`, `::/0`, prefixes shorter than /16, `endPort` and empty peers (D87). IP addresses of managed services change: use fixed private endpoints (private link, a VPC endpoint) so the /32 holds.

For names instead of addresses use the CNI's FQDN policy (Cilium `toFQDNs`, Calico DNS policy) or an egress gateway; both are outside the guard and need their own review. If you run NodeLocal DNS Cache, pods query a link-local address, not kube-dns pods: base's DNS rule selects kube-dns, so add the NodeLocal address to it (and the same to the probes) or lookups time out.

## Observability

The `obs` NetworkPolicies (`deploy/observability/network-policies.yaml`) apply to any cluster where the chart labels match; reuse them if you run that stack, but know two things. Prometheus has egress on TCP 6443 and 10250 to any address, limited to its own pods: 6443 for service discovery (the service address is translated to the node address) and 10250 because the cAdvisor job scrapes each kubelet directly on its node IP, which differs between machines; narrow both to your node CIDR. And there is no ingress rule for the API-server proxy (`make obs-check` and `obs-alerts` go through it): kind does not filter host traffic, so none was testable. On a real CNI add one for your control-plane range and test it. Alertmanager needs a receiver (ADR 0010). Add alerts for `ExternalSecret` `Ready=False`, certificate expiry (cert-manager exports `certmanager_certificate_expiration_timestamp_seconds`) and per-IP failed logins.

## GitOps

Argo CD in kind watches `overlays/gitops` (ADR 0014). For a real cluster use the same pattern with its own Application path, but note what is different: the cloud overlay is not an Argo path today (the guard pins the Application path to `overlays/gitops`), so decide first whether Argo should render the overlay (then it needs the digest wrapper the guard builds) or apply the checked render from a pipeline. Protect the cluster the same way: Argo CD with SSO and no anonymous access, the AppProject whitelist, admission with the `policy.sigstore.dev/include` label (kept on the `shop` namespace by the cloud render) and the 7-day digest PR review. `make deploy` and `deploy-apply` refuse `OVERLAY=cloud`.

## Cost of each choice

Managed Postgres twice, a managed cache, a load balancer, two Envoy pods, a secret manager and DNS-01 credentials are the recurring costs. Global rate limiting adds a Redis. Egress by FQDN needs a CNI that supports it. Each is a bill and an operations duty: the template removes the in-cluster Postgres and Valkey (and CNPG) because running stateful services yourself in one cluster is the larger risk.

## First-run checks

1. `make k8s-cloud-guard` passes with your values.
2. Pods start: if one sits in `CreateContainerConfigError`, an `ExternalSecret` is not ready.
3. Sign in, register, verify the mail arrives, place an order up to the point the payment provider is needed (the API will not start without one, so use a staging provider first).
4. Forged `X-Forwarded-For` is not logged (above).
5. `sslRequired: all` does not break the back channel (Identity).
6. Restore drill, secret rotation drill, certificate renewal (`cmctl renew`), and a Keycloak restart that leaves registered users in place.

## What is not covered

Host-to-pod traffic that bypasses the CNI, ESO `sourceRef` behaviour beyond the CRD, drift between the render and a real cluster, and a payment provider are open. They are listed with owners in the threat model's residual risks.
