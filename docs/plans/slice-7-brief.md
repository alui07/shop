# Slice 7 brief: public server and overlay

Written 2026-12-26 from `main` at `3cf43d4`. High-risk slice: two challengers, two reviewers (L16). Read first: `CLAUDE.md`, `launch-plan.md` (L1 to L16, "Results"), ADR 0005, 0013, 0014, 0015, `slice-6b-brief.md`. Amendments, once added at the end, override the body.

## Goal

A `git push` plus the owner's merge of the "Deploy" pull request puts the shop on one small public server, with everything the owner needs for running it kept off the internet. The owner has neither server nor domain yet, so the slice is split:

- **7a, now:** Arm and x86 images, the public overlay, its guard, the server scripts, and a local and CI proof on k3s. Two pull requests: **7a-1** images, then **7a-2** overlay and server. They are separate because 7a-1 can only be proved by a real publish on `main`.
- **7b, later:** the real server, hostname, certificate, firewall and uptime check.

**Out:** demo sign-in, footer, hidden sign-in button (slice 8); registration, real email, backups; Grafana on the server; Terraform; changes to the local kind flow's behaviour.

**Must not break:** `overlays/gitops` and its guard, `gitops-up`, `deploy-gitops`, `verify-images`, the Deploy pull request, admission in kind.

## Versions (checked 2026-12-26; gate: published on or before 2026-12-19)

| New pin in `deploy/versions.mk` | Value | Published | Source |
|---|---|---|---|
| `K3S_IMAGE` | `rancher/k3s:v1.36.8-k3s1@sha256:be6b5f16c4979560eb7a6450470bff646e84e7c1f00d6cfc473c6c0894b2a834` | 2026-12-16 | Docker Hub; amd64 and arm64. Stays on 1.36 like kind, kubectl and the Pod Security labels |
| `K3S_SHA256_ARM64`, `K3S_SHA256_AMD64` | `dff6dde891bb7f08b23b78380e000514688c02253843a3790e3ea917ddb1c233`, `6f549a6b19f92a3626de9490ac63ae5286504e42de05aca58de85a7d95ac0ae8` | 2026-12-16 | `sha256sum-<arch>.txt` of GitHub release `v1.36.8+k3s1` |
| `K3S_INSTALL_SHA256` | `46177d4c99440b4c0311b67233823a8e8a2fc09693f6c89af1a7161e152fbfad` | same tag | `install.sh` at tag `v1.36.8+k3s1`; used only to write the systemd unit (`INSTALL_K3S_SKIP_DOWNLOAD=true`) |
| `HELM_SHA256_ARM64`, `HELM_SHA256_AMD64` | `8cf8f66ecbc252ac8f7f06cca68aba88508ddfde3a6a34feb1678ad1694b4f88`, `0403a88ae20913d11b10a2467b50087721fea7581736da6b9d3992f5357fe54b` | 2026-10-15 | get.helm.sh, `helm-v4.3.1-linux-<arch>.tar.gz`; equals today's `HELM_VERSION` |
| `CERT_MANAGER_CHART_VERSION`, `CERT_MANAGER_CHART_SHA256` | `v1.21.4`, `5c5c7bc9ef81192ea5b4e3f32cf5d1524557d39c26b86ef4f3ebd96429750ae2` | 2026-12-17 | charts.jetstack.io index `digest`, equal to the downloaded file. v1.22.0 came out the same day; not taken, first release of a minor |
| `CERT_MANAGER_CONTROLLER_IMAGE` | `quay.io/jetstack/cert-manager-controller:v1.21.4@sha256:797e6681925f16de9db1661c1aa59404ee47588e0a0a2ab2223a5747bc81a287` | with the release | quay.io; all five images have amd64 and arm64 |
| `CERT_MANAGER_WEBHOOK_IMAGE` | `…-webhook:v1.21.4@sha256:28d1af89de94754473c10924624a9089cf6eaaf5881e119ec2ea89a53ce71924` | " | " |
| `CERT_MANAGER_CAINJECTOR_IMAGE` | `…-cainjector:v1.21.4@sha256:453ca3e493397081a3331ae22109eda02c37cda0f6798d6117c2645f3127f520` | " | " |
| `CERT_MANAGER_ACMESOLVER_IMAGE` | `…-acmesolver:v1.21.4@sha256:f057492e8473fdb09018bd534fa293dfe554356a90a0e753b3bdd3b680a7c3fa` | " | " |
| `CERT_MANAGER_STARTUPAPICHECK_IMAGE` | `…-startupapicheck:v1.21.4@sha256:a8da9ba6a5c154c29c63d3724958ca59a08f450b04fbc6d6dbe770b451644e4b` | " | " |

The k3s hashes and cert-manager pins are bumped by hand with their release; Renovate stays off for cert-manager images (quay.io gives no timestamps) and keeps k3s below 1.37. **Every existing `*_IMAGE` pin, plus the CNPG Postgres and Envoy proxy digests, was checked with `docker buildx imagetools inspect` and has `linux/arm64`.** Calico's pins were not checked; the server does not use Calico.

Other facts used, all read 2026-12-26:

- GitHub: `ubuntu-24.04-arm` runners have 4 CPUs, 16 GB and 14 GB of disk, and standard runners are free and unlimited for public repositories ([docs](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)). The Arm image lists Docker and Buildx (`actions/partner-runner-images`). Matrix legs may set differently named job outputs, which GitHub combines (workflow syntax, "Using Job Outputs in a Matrix Job").
- k3s: embedded kube-router policy controller, ServiceLB and Traefik can each be disabled; `--service-node-port-range` is supported; 2 cores and 2 GB minimum for a server ([networking](https://docs.k3s.io/networking/networking-services), [requirements](https://docs.k3s.io/installation/requirements), `cli/server.md`).
- Envoy Gateway v1.10.0: `externalTrafficPolicy` defaults to `Local` (`shared_types.go`).
- cert-manager: Gateway API HTTP-01 needs `config.gatewayAPI.enabled: true` (chart 1.21.4 `values.yaml`) and a port 80 listener.

## 7a-1: images for Arm and x86

**Design: build each platform on its own native runner, then publish one index.** `supply-chain.yaml` becomes:

1. `publish` turns into a matrix, `ubuntu-24.04` and `ubuntu-24.04-arm`. Each leg runs `make publish-needed`, `make build scan`, `make publish` (tag `sha-<commit>-<arch>`), `make sbom`. The Makefile's build, scan and SBOM targets do not change: they always handled the runner's own platform. Permissions: `contents: read`, `packages: write`. Outputs carry an `_amd64` or `_arm64` suffix; SBOMs go in an artifact whose SHA-256 is an output.
2. New job `index` creates one image index per image from the two **digests** (`docker buildx imagetools create`, tag `sha-<commit>`), checks it, attests provenance on the index, attests each SBOM on its platform manifest, signs the index, then runs `make verify-images`. Only this job has `id-token: write` and `attestations: write`, so the jobs that run Maven, pnpm and `apk upgrade` lose the signing token (narrows R80).
3. `bump-digests` and `open-digest-pr` are unchanged in 7a-1: `API_DIGEST` and the others are now index digests, in the same format.

Both jobs stay in `supply-chain.yaml` and call no nested reusable workflow: the signing identity is that file's path.

| Area | Effect |
|---|---|
| Signing, provenance | One signature and one provenance per image, on the index. The index names its children by digest, so both are covered |
| SBOM | One per platform, attached to that platform's manifest, because package lists differ |
| Scans | Both platforms are scanned before the push, each by its own leg |
| `verify-images` | Reads the raw index by digest, recomputes its SHA-256, requires exactly `linux/amd64` and `linux/arm64`, and checks each child's SBOM. New `check-index.sh` (jq on JSON) |
| Overlay, admission | The digest string's shape is the same. Admission checks signature and provenance on the referenced digest, which is the index |

**Transition.** The overlay on `main` holds single-platform digests until the first new Deploy pull request merges, and every pull request re-verifies them. So `verify-images` also accepts a single manifest, with the SBOM on that digest as today. 7b removes that branch once the overlay holds an index. Until then a rollback to an old digest is valid but cannot run on Arm; `release-and-rollback.md` says so.

**Dry run.** `publish-dry-run` has one platform locally. It builds the index from the local image and the arm64 child of `ALPINE_IMAGE` as a stand-in, so index creation, signing and verification run on every pull request. If `imagetools create` cannot copy across those registries, push the stand-in to the local registry first.

**Rejected.** QEMU on one runner: slow for `kc.sh build`, needs a privileged third-party helper in the signing job, and no Arm image would ever be run by a test. Arm only: kind on the laptop and the x86 fallback server (L2) need amd64. SBOMs on the index: nothing says which platform each describes.

## 7a-2: overlay, server and local proof

### How traffic is split

```
internet ── :80, :443 ── Gateway shop (NodePort) ─────── web, listed API paths
owner ── SSH tunnel ──── Gateway shop-admin (ClusterIP) ─ web, whole API, Keycloak
                    └─── port-forward ─────────────────── Argo CD, Mailpit
```

**At launch nobody public needs Keycloak.** Registration is off (L12), demo visitors get minted sessions (L7), and the only realm user is the owner. So Keycloak has no public route at all, which settles the shared realm and hostname:

- **`shop`** (public): listeners `http` (redirect to HTTPS only) and `https`. Its route is an **allow-list**: `/api/{categories,products,status,me,cart,checkout,orders,fake-psp}`, `/logout`, and `/` for the web app. `/api`, `/admin`, `/oauth2` and `/login` otherwise go to the existing `not-found` filter. This also takes the payment webhook off the internet (the fake provider calls it on localhost, `WebhookSender.java:79`) and stops anonymous visitors creating pre-login sessions (R2).
- **`shop-admin`** (private): listeners `https` 443 and `idp` 8089, same hostname and certificate. It carries the whole site, sign-in, the admin API, and Keycloak including `/admin` and `/realms/master`. Same origin, so sessions, redirects and CSRF work with no API change. Its Service is ClusterIP: not on any host port even if the firewall is wrong.
- The overlay patches `keycloak-ingress` so that only `shop-admin`'s Envoy may reach Keycloak, and adds policies letting `shop-admin` reach web and api. **No base file changes**, including the protected `network-policies*.yaml` and `gateway.yaml`.
- Keycloak is `https://<host>:8089`: one hostname, one certificate, as kind already does with ports. No Keycloak admin account exists by default; the runbook creates a temporary one with `kc.sh bootstrap-admin` when needed.
- Argo CD and Mailpit get no gateway route, only port-forwards. `argocd-route.yaml` is not applied on the server.

The owner opens the private side with one SSH command that starts `deploy/server/admin-forward.sh` (port-forwards bound to the server's loopback), and a separate Chrome profile with `--host-resolver-rules` mapping the hostname to the tunnel. The repo's Playwright setup already uses that flag, so the same path is tested.

**Rejected.** One Gateway with a firewalled admin port: a NodePort Service would expose every listener on the host. A second hostname for admin: the API has one public origin. A deny-list of admin paths: `/api/%61dmin` style variants reach the API. Turning registration off in `shop-realm.json` here: slice 8 already adds that switch, and until then nobody public can reach the page.

### Overlay files

- `components/mailpit` (new): Deployment, Service and mail policies, moved out of `components/kind`, because kustomize cannot load a file from a sibling folder. `components/kind` includes it and keeps the listener and route. **The `gitops` and `local` renders must contain the same objects before and after** (compare the parsed renders).
- `components/public`: both Gateways and routes, `shop-proxy` EnvoyProxy, public policies, owner user file, and patches:
  - API: `replicas: 1`, HPA deleted, `SPRING_PROFILES_ACTIVE=seed`, fake payments, Mailpit, origin `https://<host>`, issuer `https://<host>:8089/realms/shop`.
  - Keycloak: `KC_HOSTNAME`, `KC_PROXY_HEADERS=xforwarded` with trusted addresses `10.244.0.0/16`, startup `failureThreshold` 48 to 120 (240 s to 10 minutes; the rehearsal took up to 152 s), and one realm user from Secret `keycloak-owner`. No `customer@` or `admin@example.test`.
  - `mailpit-ingress`: SMTP only. HSTS on every public rule with a backend, `max-age=31536000`, without `includeSubDomains`.
- `overlays/public/kustomization.yaml`: base, the two components, the same five-entry `images:` block and `# source-commit` marker as `gitops`, the admission label, and `Prune=false,Delete=false` on the databases.
- `deploy/server/envoy-proxy-admin.yaml`: `shop-admin-proxy`, ClusterIP. Applied by the server script, like Namespace and `shop-proxy`, because Argo CD's project does not allow EnvoyProxy.

BackendTrafficPolicies and the ClientTrafficPolicy stay equal to base, which `k8s-rate-limit-guard` already enforces for any new overlay. The loadtest guard and kubeconform also pick the folder up by wildcard.

### Digests

Each Deploy pull request bumps **both** overlay files with the same script and the same digests. `bump-digests` and `open-digest-pr` loop over the two paths, each hash-checked as today. Two traps:

- `publish-needed.sh` must treat `overlays/public/` as "no new images", or every Deploy merge would publish again and open another pull request, forever.
- `cluster-e2e-mode.sh` must accept both paths, or digest pull requests stop testing the published images.

**Rejected.** A shared digests component: moves the path every script, guard and workflow reads. Building `public` on top of `gitops`: it would inherit localhost settings, test users and the mail listener and have to undo each. A `# rollback-to` marker goes in both files.

### Guard

`make/gitops-guard.sh` takes the overlay name (`gitops` by default, or `public`), so the existing overlay, kustomization and render checks run on the public overlay unchanged. This runs the existing text readings on a second file, because the bump script reads it as text too; **no new text check is added**. A new `make/public-render.jq` checks the parsed render:

- The image list and source commit equal those of `overlays/gitops`, so one `verify-images` run covers both.
- Exactly two Gateways. `shop` has only `http` and `https`. Routes on `shop` reach only `web` and `api`, API paths are a subset of the allow-list, and nothing on `http` has a backend.
- `shop-proxy` is NodePort with exactly 80 and 443 and `externalTrafficPolicy: Local`.
- One hostname everywhere: listeners, routes, `SHOP_PUBLIC_ORIGIN`, `SHOP_AUTH_ISSUER`, `KC_HOSTNAME`.
- API: one replica, no HPA, profile exactly `seed`, provider exactly `fake`. No `localhost`, test users or `keycloak-test-users`.
- `keycloak-ingress` admits `shop-admin` and `api` only.

`deploy/server/envoy-proxy-admin.yaml` is parsed and must be ClusterIP. Target `k8s-public-guard`, in `k8s-lint`, with fixtures in the existing case format. `gitops-verify` runs it with main's tooling on the pull request's files, and skips with a notice while the base has no `overlays/public` (only 7a-2 itself). A reviewed snapshot of the whole render, as for `cloud`, was rejected: this overlay is actually run and tested, and each base change would need a regenerated file.

### k3s settings and differences from kind

`deploy/server/k3s-config.yaml` is used unchanged by the server and the local proof.

| Topic | Choice | Reason |
|---|---|---|
| NetworkPolicy | k3s's embedded controller, not Calico | Real enforcement with no extra pods. It **rejects** where Calico drops, so `network-policy-test.sh` must accept "refused" there; every blocked check has a matching allowed probe on the same port |
| Load balancer | ServiceLB off; NodePort range `80-32767`, Envoy on 80 and 443 | Same NodePort plus `Local` path as kind, so Envoy sees the real peer address. ServiceLB adds a proxy hop. Fallback if k3s refuses the range: NodePorts 30080 and 30443 with a host redirect, which also keeps the source address |
| IPv6 | None: no AAAA record, no IPv6 in the network | The per-IP rules match `0.0.0.0/0` only, so IPv6 clients would have no per-IP limit |
| Storage | Built-in `local-path`, the default class | The CNPG Clusters name no class. Data is disposable (L15) |
| Address ranges | `10.244.0.0/16` and `10.96.0.0/16`, as kind | The API's trusted proxy range and Argo CD's egress policy then need no change |
| Off | Traefik, metrics-server | Envoy Gateway replaces the first; without an HPA nothing uses the second |
| Same as kind | Envoy Gateway and CNPG charts and their values files, GatewayClass | One source |

**CPU requests** on 2 CPUs, from the manifests: API 250m, Keycloak 250m, databases 200m, web 20m, Valkey 10m, Mailpit 10m, two Envoys 120m, Envoy Gateway 50m, CNPG 50m, CoreDNS 100m; Argo CD and cert-manager set none. Total **1,060m**, and **1,310m** while a new API pod replaces the old one. It fits with no change to requests. `public-e2e` fails if the node's requests exceed 1,700m, leaving room for the 250m surge.

### Certificate

cert-manager with an `Issuer` and `Certificate` in `shop` (`deploy/server/`), applied by the server script; the overlay only names Secret `shop-tls`. Let's Encrypt by **HTTP-01**: port 80 is open for the redirect anyway, and the server holds no DNS credentials. The overlay adds one policy letting Envoy reach solver pods (label `acme.cert-manager.io/http01-solver`, port 8089). Local proof uses a self-signed issuer with the same Secret name. Rejected: DNS-01 (needs a DNS token on the server; the fallback if HTTP-01 fails), a proxy such as Caddy in front (hides the client address), certbot on the host (custom glue into the cluster).

### Server scripts, `deploy/server/`

1. **`host.sh`** (root, Ubuntu 24.04, safe to re-run): `unattended-upgrades` with a nightly reboot window when needed; SSH keys only, no root login; firewall; the k3s and Helm binaries by SHA-256; k3s config and service. It replaces Oracle's default iptables rules, which reject forwarded traffic and break pods, with: loopback, established, ICMP, SSH, and the pod and service ranges in; everything else rejected; pods may not reach `169.254.0.0/16` (the cloud metadata service). NodePort traffic does not pass the host's INPUT chain, so Oracle's security list is the outer gate for it.
2. **`platform.sh`** (Helm and kubectl only; runs on the server and in the local proof): charts by pinned version and digest, namespaces with their labels, Secrets, both EnvoyProxies, certificate, then Argo CD with the existing values file, network policies, project and Application. It points the Application at `overlays/public` with `kubectl patch --local`, so there is still one guarded Application file. It refuses a hostname under `example.com` unless told it is the local proof.
3. **`admin-forward.sh`**: the port-forwards for the owner's tunnel.

**Secrets** are created in the cluster by `platform.sh` only if missing, from `/dev/urandom`, never printed or written to a file: `shop-auth`, `valkey-auth`, `shop-payment`, `keycloak-owner`. k3s encrypts Secrets at rest. The owner reads their own password with one documented command.

**Rebuild:** create the VM, clone the public repo at `main`, run the two scripts, move the DNS record. Data and secrets are new each time (L15).

**Admission is not installed on the server.** It fails closed: if its webhook, Rekor or GHCR is down, no shop pod can start on a one-node server. `gitops-verify` checks the same signatures before merge. Residual risk below; `admission-up` in kind is unchanged.

**Rejected.** Running `make` on the server: needs Docker beside k3s and builds the tools image on 2 cores. Driving the server from the laptop over a tunnel: secrets would leave the server. Terraform: one VM, and a state file to protect.

### Local and CI proof

`make/public.mk`: `public-up` starts `K3S_IMAGE` as a privileged container on its own Docker network, limited to 2 CPUs and 8 GB, and runs `platform.sh`; then `public-deploy`, `public-e2e`, `public-down`. It never touches the kind cluster or its files. On the laptop (cgroup v1) it adds `--kubelet-arg=fail-cgroupv1=false`. `public-deploy` has two modes, as `cluster-e2e` does: *local* applies the overlay through a wrapper under `build/` that swaps in the `:dev` images, and *published* applies the committed overlay with GHCR digests.

A new CI job **`public-e2e` on `ubuntu-24.04-arm`** builds the images natively and runs all of it on every pull request; `supply-chain` also waits for it. On Deploy pull requests it runs the published Arm images before the owner merges. Rejected: k3d, a second tool around the same image.

| Proved in 7a | Not proved until the server exists |
|---|---|
| Arm images build, scan and run, including Keycloak | Speed on Oracle's Arm cores; Keycloak start time there |
| Overlay, guard, `platform.sh` and the k3s config file on real k3s | `host.sh`: packages, firewall, SSH, reboot, systemd |
| NetworkPolicies on k3s's controller | Behaviour next to Oracle's network and firewall rules |
| Two client addresses are seen as two by Envoy | Real internet client addresses |
| TLS, redirect, HSTS with a self-signed certificate | Let's Encrypt, including cert-manager's self-check from inside Oracle's network |
| Private sign-in, admin and an order through the port-forwards | The SSH tunnel itself |
| CPU requests fit | Memory staying above Oracle's idle line (1.6 GB of 8 GB) |

After 7a-2 merges, one manual run on the laptop with Argo CD on local k3s proves the pull from `main`.

## 7b: with the server and the domain

**The owner supplies:** the Oracle account; a VM (`VM.Standard.A1.Flex`, 2 OCPUs, 8 GB, Ubuntu 24.04 Arm, legacy metadata endpoints off, their SSH public key); a reserved public IPv4 address; the domain; an uptime service account.

**How the hostname enters the config.** Argo CD reads this public repo, so the name must be committed. It becomes public anyway through DNS and certificate logs. Until it is bought the repo holds `pellandmarsh.example.com`, a reserved name that can never resolve to someone else's site. The change is one reviewed pull request replacing that string in `components/public` and `deploy/server/certificate.yaml`; the guard fails if any place is missed.

1. Oracle security list: TCP 80 and 443 from anywhere, 22 from the owner's address range if it is stable, nothing else. No IPv6.
2. DNS: A record for `pellandmarsh.<domain>`, no AAAA.
3. Hostname pull request; merge it.
4. On the server: clone, `host.sh`, `platform.sh` with the Let's Encrypt **staging** issuer. If the self-check fails because the server cannot reach its own public address, add the name to CoreDNS (`coredns-custom`), else use DNS-01.
5. Check from outside (below), then switch to the production issuer.
6. Reboot once and time it. Rebuild once from nothing and time it.
7. Uptime check on `https://<host>/api/status` every 5 minutes, alert by email, plus certificate expiry if the plan has it. Test it by stopping the API.
8. Remove the single-platform branch from `verify-images`.
9. Read memory after a day against the idle line.

**Do not link the site publicly until slice 8, the scan gate fix and the Keycloak upgrade are live.**

## Seams for slice 8

Checked against `slice-8-brief.md` as it stood on 2026-12-26 (its section "What the public overlay must set").

- `/api/demo` joins the public allow-list, in the overlay and in the guard; the `SHOP_DEMO_*` settings and `SHOP_REGISTRATION_ALLOWED=false` go in `components/public`. Whichever slice merges second makes these edits.
- **Conflict to settle:** slice 8 asks for an Envoy limit on `POST /api/demo` as an overlay policy. `k8s-rate-limit-guard` rejects any policy that differs from base. Put the rule in `base/limits.yaml` instead (not a protected file); it does nothing where demos are off.
- "Sign in" on the public site leads to a 404 until slice 8 shows "Try the demo" instead. Its `/admin` prompt keeps "Sign in", which is what the owner uses on the private side.
- Mailpit stays unrouted; the email preview comes from the API.
- Registration later: a public `/realms/shop` route, and a decision on separating the owner's sign-in from it.

## Work split

`api` and `web` have no work in this slice.

| PR | Task | Files |
|---|---|---|
| 7a-1 | deploy | `deploy/k8s-tools/{publish-images,publish-index,sign-images,verify-images,check-index,publish-dry-run,supply-chain-test}.sh`, `make/supply-chain.mk` |
| 7a-1 | deploy (CI) | `.github/workflows/supply-chain.yaml` |
| 7a-1 | docs | ADR 0014, `docs/release-and-rollback.md`, `docs/threat-model.md`, `README.md` |
| 7a-2 | deploy (overlay) | `deploy/k8s/components/{mailpit,kind,public}/**`, `deploy/k8s/overlays/public/**` |
| 7a-2 | deploy (guard) | `make/gitops-guard*`, `make/gitops-yaml*.sh`, `make/public-render.jq`, `deploy/k8s/testdata/public-guard/**`, `deploy/k8s-tools/{publish-needed,cluster-e2e-mode,supply-chain-test}.sh` |
| 7a-2 | deploy (server) | `deploy/server/**`, `make/public.mk`, `deploy/versions.mk`, `Makefile` (467 lines, so includes and lint wiring only) |
| 7a-2 | deploy (CI) | `.github/workflows/*.yaml`, `renovate.json` |
| 7a-2 | e2e | `tests/e2e/public/**`, `tests/e2e/cluster/network-policy-test.sh` and a public probes file |
| 7a-2 | docs | new ADR 0018 (slice 8 takes 0017), `docs/server-runbook.md`, ADR 0005, 0013 and 0014, threat model, `README.md`, `tests/README.md`, `tests/manual/README.md` |

Order in 7a-2: overlay first, then guard, server and e2e in parallel, then CI and docs.

## Test plan

**7a-1**
- `make supply-chain-test`: index with a missing, extra or duplicate platform fails; a child without an SBOM fails; an old single-platform digest passes.
- `make ci`, `make publish-dry-run`, `make cluster-up deploy cluster-e2e`.
- After merge: watch the `main` run; `docker buildx imagetools inspect` shows both platforms; `gitops-verify` and `cluster-e2e` pass on the Deploy pull request; `make gitops-status admission-check` in kind once it merges.

**7a-2**
- `make k8s-lint gitops-guard-test public-guard-test supply-chain-test`. Bad cases: Keycloak or admin route on `shop`, extra listener, extra or random NodePort, `Cluster` traffic policy, a second hostname, digests unequal to `gitops`, HPA present, `localhost`, test users, `/api` prefix sent to the API.
- Parsed `gitops` and `local` renders hold the same objects before and after the Mailpit move.
- `make ci`, then `make cluster-up deploy cluster-e2e`.
- `make public-up public-deploy public-e2e public-down`. `public-e2e` covers:
  - public: catalog works; HTTP redirects; HSTS; 404 for `/admin`, `/api/admin/products`, `/api/%61dmin/products`, `/api//admin/products`, `/api/payments/webhook`, `/oauth2/authorization/keycloak`, `/realms/shop`; port 8089 closed;
  - private: the owner signs in, opens `/admin`, places and pays for an order, and the email reaches Mailpit;
  - two client containers show as two addresses in Envoy's log, and a sent `X-Forwarded-For` is ignored;
  - NetworkPolicies, including public Envoy to Keycloak blocked; CPU requests; every repo-installed image by digest; no restarts; `platform.sh` run twice changes no Secret.

**7b**, from outside the network: only 80, 443 and perhaps 22 answer; the public checks above; valid certificate; two real addresses in Envoy's log; private sign-in through the tunnel; one Deploy pull request reaches the server by itself.

## Threats added or changed

| Threat | Control, residual |
|---|---|
| Admin or Keycloak reachable from the internet | No public route, ClusterIP Service, NetworkPolicy, guard and e2e. Four separate mistakes would be needed |
| Owner's SSH key stolen | Full control of the server. Keys only, optional source range. Accepted; nothing on it is worth keeping |
| Public Envoy compromised | It can still reach the Kubernetes API address and other platform pods, whose namespaces have no policies here. Metadata service blocked. Accepted for disposable data |
| Per-IP limits bypassed over IPv6, or all visitors counted as one | IPv4 only; `Local` policy; tested with two addresses |
| Wrong or unsigned image on the server | Checked before merge, not at pod start (no admission). Merge to `main` stays the trust root (R78) |
| Build dependency steals the signing token (R80) | Narrowed: build jobs no longer have it. They can still push unsigned images |
| Secrets | Made on the server, encrypted at rest, but the key is on the same disk |
| Anonymous Argo CD and Mailpit (R88) | Loopback on the server through the tunnel only |
| Flooding one small server | Existing per-IP limits; no CDN. The site may go down; the uptime check says so. Accepted |
| Automatic updates break the server | Security updates only; k3s changes only by a reviewed pin; rebuild script |

R2 and R40 narrow for the public site; R4 now also applies to the owner's private side (same host, two ports).

## Risks

- **Runner disk.** 14 GB on Arm may be tight with Maven, Playwright and k3s images. The job skips Trivy; prune the build cache if needed.
- **The laptop may not run the k3s proof.** WSL2 with cgroup v1 has needed exceptions before. CI on Arm is the proof of record; locally it is a convenience. It also needs about 3 GB beside kind.
- **`public-e2e` lengthens every pull request.** It runs in parallel with `cluster-e2e`.
- **Oracle may have no free Arm capacity.** The images also run on a small x86 server, and the scripts support both.
- **Clash with `fix/scan-gate-boot`** in the `Makefile` and `README.md`: start 7a after it merges.

## Owner decisions

1. **No public sign-in page at launch.** Visitors would only have "Try the demo"; you sign in through your private connection. The alternative is a public login page that only you could use, which invites password guessing. **Recommended: no public sign-in.** It returns with registration.
2. **How you reach the private side.** An SSH tunnel: nothing extra to install and no new account, but the SSH port is open and you start a command first. Or Tailscale: more convenient and no open SSH port, but another company and another program on the server. **Recommended: SSH tunnel**; switching later changes no app config.
3. **Automatic restarts.** Some security updates need a reboot, about 3 minutes offline (149 to 159 s in the rehearsal). **Recommended: allow it, at 11:00 UTC**, only when an update asks for it.
4. **Uptime service.** **Recommended: UptimeRobot's free plan**: 5-minute checks and email alerts. You create the account, and it learns only the public address.

When 7a-2 merges, please add `public-e2e` to the required checks on `main` (a repository setting).

## Not verified

- Policy-controller and `actions/attest` with our own multi-platform index: first real publish and Deploy pull request.
- k3s accepting a NodePort range from 80: first `public-up`; fallback above.
- That kustomize-patched Keycloak works behind the private Gateway with `xforwarded`: `public-e2e`. The cloud overlay uses the same settings but was never run.
- Reject behaviour was read in kube-router's current source, not in the copy inside k3s 1.36.8.
- Oracle: default iptables rules come from third-party copies (Oracle's own page refused the fetch); whether a VM can reach its own public address is unknown.
- UptimeRobot's limits come from a search summary of its site; check at sign-up.
- Let's Encrypt's rate limits were not looked up; step 4 uses staging so that repeated tries are safe.

## Amendments (challenges 2026-12-26, `build/reports/slice-7/challenge-1.md` and `challenge-2-security.md`)

Both challengers call the architecture sound. All findings are accepted; both reports gave evidence for each. These override the body.

**Images (7a-1)**

- **A1.** `index` repeats the repository, ref and event condition, builds nothing, and before signing checks: each digest's shape, that each child is a single manifest whose config reports the expected OS and architecture (`arm64` with variant `v8` is allowed), that both legs agree on `needed`, and the SBOM hashes.
- **A2.** R80 is narrowed only this far: a build dependency can no longer use the signing token, but `index` still signs whatever digests a compromised build reports. The threat model says so.
- **A3.** Cache keys of any Arm job include `runner.arch`. The dry run always pushes the stand-in image to the local registry first.

**Host (`host.sh`)**

- **A4 (blocker).** `169.254.169.254` is also Oracle's DNS resolver. Pod traffic to `169.254.0.0/16` is dropped in `raw` or `mangle` `PREROUTING` (k3s accepts forwarded pod traffic before an ordinary `FORWARD` rule), except UDP and TCP 53 to `169.254.169.254`. The rules live in a file that `public-e2e` loads in the k3s container to test the order.
- **A5.** Keep Oracle's `OUTPUT` rules, which limit the boot disk endpoints to root. Remove only its `INPUT` and `FORWARD` rejects; put ours in own chains loaded with `--noflush`, so a re-run does not flush k3s's rules. No UFW. 7b runs `host.sh` twice and checks, from a pod with and without a policy: a public name resolves, metadata port 80 and `169.254.0.2:3260` fail; again after a reboot.
- **A6.** `secrets-encryption: true` in `k3s-config.yaml` before the first start (k3s leaves it off); `public-e2e` asserts it. The key is on the same disk, so it does not protect against root.
- **A7.** NodePort range `80-443`, so it holds neither 6443 nor 10250. `80-32767` was tested and works on 1.36.8, `80-443` was not: test it first. The 30080/30443 fallback is dropped.

**Platform (`platform.sh`)**

- **A8.** Applying the Argo CD Application is a separate last step, used on the server and in the one manual run, never by `public-up`; otherwise Argo CD would overwrite the pull request under test with `main`. `public-e2e` still installs Argo CD without the Application, so its policies are tested.
- **A9.** Leave out Argo CD's `server-from-gateway` policy, and deny all ingress to the `shop-admin` Envoy pods (port-forward should not need any; `public-e2e` proves it). Denied probes from the public Envoy: `shop-admin`, `argocd-server`, repo-server, Redis, Mailpit 8025, Keycloak. `network-policy-test.sh` gets a variant, because it expects Envoy to reach `argocd-server`.
- **A10.** It refuses a dirty checkout or a commit not on `origin/main` (except in the local proof), and records the applied commit in the cluster. `platform.sh --check` lists drift between the pins and what runs, probes one allowed and one denied connection, and fails on any NodePort, LoadBalancer or `externalIPs` other than 80 and 443 of `shop-proxy`. The runbook runs it after a reboot, monthly, and after any merge that changes those pins, `deploy/server` or `deploy/gitops`, because Argo CD updates none of these parts.
- **A11.** Envoy Gateway before cert-manager. Do not wait for the certificate before Argo CD has created the Gateway. The HTTP-01 solver Service is `ClusterIP`. cert-manager's `startupapicheck` is off.
- **A12.** Secret values go to `kubectl create` on stdin, never as arguments. Only "already exists" may be ignored; any other error stops the script.

**Guard**

- **A13.** `public-render.jq` compares the parsed Gateways, HTTPRoutes, HTTPRouteFilters, NetworkPolicies and `shop-proxy` with a committed expected file, instead of the separate rules on routes and listeners in the body. This covers rewrites, mirrors, a missing `sectionName`, regular expressions, extra policies and removed header filters; each is a bad fixture. In addition: `shop` references `shop-proxy` and `shop-admin` references `shop-admin-proxy`, every listener has `allowedRoutes: Same`, and every route with a backend on `shop` is the one `BackendTrafficPolicy shop` targets.
- **A14.** `gitops-verify`'s extraction, symlink and submodule lists gain the `deploy/server` manifests and `k3s-config.yaml`, and the guard reads the pull request's copy. The Application is checked as `platform.sh` patches it, with the overlay path limited to two values.
- **A15.** `make deploy OVERLAY=public` is refused, as for `gitops` and `cloud`.

**Tests and documents**

- **A16.** `public-e2e` also proves a 429 and a 413 on the public listener, and 404 or 400 for `/api/products/..;/admin/products` and its `%2e%2e`, `%2f` and `%252e` forms. `/logout` stays an `Exact` match. Browser host mapping names `:443` explicitly.
- **A17.** k3s leaves a new pod without policies for about 0.2 s (seen on 6 of 6 pods), so denied probes retry until blocked within a few seconds. Recorded as an accepted residual.
- **A18.** Published ports of the k3s container bind to `127.0.0.1`.
- **A19.** The runbook says: manifest changes reach the server when the code merges, before the new images; remove the DNS record first when the server is torn down or reclaimed; Envoy's access log retention.
- **A20.** The private Gateway has no client policy or shop route limits; accepted for one user.
- **A21.** `gitops-verify` must be a required check on `main`, because there is no admission on the server. The owner confirms it.

**Seams with slice 8**

- **A22.** Slice 8 owns the `/api/demo` rule: `base/limits.yaml`, its raised copy in `components/loadtest/kustomization.yaml`, and `make/cloud-render.expected.json`. This brief's route allow-list replaces slice 8's `/api`. The overlay also sets slice 8's checkout limits, and slice 7 sets the higher stock slice 8 needs (its amendments give the number).

**Owner decisions added**

5. **No Keycloak admin console at launch.** `launch-plan.md` promised private access to it, but it does not work well here: creating its temporary admin needs Keycloak stopped, which Argo CD undoes, and the realm is imported again at every start, so changes made in the console are lost. Users and settings change through the repo's realm file instead. The admin pages of the shop itself are not affected. **Recommended: leave it out.** Then `/admin` and `/realms/master` are not routed on the private side either.
6. **Connection limits on the public gateway.** The per-IP limits count requests, not open connections, so one address could tie up the small server by holding many open. The fix belongs in `deploy/k8s/base/gateway.yaml`, which is protected and needs your explicit approval. **Recommended: allow one change there: a connection limit and request timeouts.**

**Decided by the owner 2026-12-26:** all six recommendations accepted: no public sign-in page at launch; SSH tunnel; automatic restarts at 11:00 UTC when an update needs one; UptimeRobot's free plan; no Keycloak admin console; connection limits and request timeouts in `deploy/k8s/base/gateway.yaml` (this approves that one change to the protected file, nothing else in it).

**Interface of 7a-1 (orchestrator, 2026-12-26)**

- **A23.** The scripts, the workflow and the docs meet at these names. `<arch>` is `amd64` or `arm64`; repository names and `PUBLISH_DIR` (`build/publish`) stay as they are.
  - `make publish PUBLISH_TAG=sha-<commit> PUBLISH_ARCH=<arch>` checks that each local image is `linux/<arch>`, pushes it as `sha-<commit>-<arch>` and writes `platform-digests-<arch>.env`, in the format of `digests.env` (three digests, `SOURCE_COMMIT`), with platform digests.
  - `make sbom` keeps writing `<name>.spdx.json`. New: it also writes `sbom.sha256`, the `sha256sum` lines of `api.spdx.json`, `web.spdx.json` and `keycloak.spdx.json`, in that order.
  - Each build leg uploads the three SBOMs and `sbom.sha256` as artifact `sbom-<arch>` and outputs `needed_<arch>`, `api_digest_<arch>`, `web_digest_<arch>`, `keycloak_digest_<arch>`, `source_commit_<arch>` and `sbom_sha256_<arch>` (the SHA-256 of `sbom.sha256`).
  - `index` runs when either leg reports `needed` true, and fails unless both do. It writes both `platform-digests-<arch>.env` files from the outputs, puts the artifacts in `sbom/<arch>/`, checks the hash of each `sbom.sha256` and then the files against it.
  - `make publish-index PUBLISH_TAG=sha-<commit>` reads the two `platform-digests-<arch>.env`, does A1's checks on the children, creates the three indexes as `sha-<commit>`, checks each with `check-index.sh`, and writes `digests.env` with the index digests.
  - `make verify-images` gets no new parameter. With `DIGESTS_ENV` (just published) every digest must be an index. With `OVERLAY_FILE` a single manifest is still accepted until 7b (Transition). The SBOM is checked on each child of an index.
  - `index` has the outputs `needed`, `api_digest`, `web_digest`, `keycloak_digest` and `source_commit` that `bump-digests` and `open-digest-pr` read from `publish` today.

**From review round 1 of 7a-1 (2026-12-26)**

- **A24.** `check-index.sh` accepts only known keys, exactly spelled and without duplicates, in an index and at the top level of a single manifest: jq and Go read other spellings and duplicates differently, so a signed index could list other children for a container runtime than for our checks. `publish-index.sh` takes the digest from the create call, never from the tag it just wrote.
- **A25.** A1's "builds nothing" means no shop image. `index` still builds the `k8s-tools` image, as every job that uses these make targets does; R80 says so.

**Interface of 7a-2 (orchestrator, 2026-12-27)**

- **A26.** A7 is settled: k3s 1.36.8 accepts `80-443`; NodePorts 80 and 443 work with `Local`.
- **A27.** Names. Hostname `pellandmarsh.example.com`. TLS Secret `shop-tls`. Issuer and Certificate `shop` in namespace `shop`. Owner: Secret `keycloak-owner`, key `SHOP_OWNER_PASSWORD`; realm user `owner@pellandmarsh.example.com`, email verified, roles `customer` and `admin`, in ConfigMap `keycloak-owner-user`. Gateways `shop` (listeners `http` 80, `https` 443) and `shop-admin` (`https` 443, `idp` 8089); EnvoyProxies `shop-proxy` and `shop-admin-proxy`. Routes `shop` (the only one on `shop` with backends), `shop-redirect`, `shop-admin` and `keycloak` (the last two on `shop-admin`).
- **A28.** `deploy/server/`: `k3s-config.yaml`, `host.sh`, `host-firewall.sh` (only the A4 and A5 rules, run by `host.sh` and by `public-e2e`), `platform.sh`, `admin-forward.sh`, `seed-stock.sh`, `envoy-proxy-admin.yaml`, `network-policies-admin.yaml` (deny ingress to the `shop-admin` Envoy, namespace `envoy-gateway-system`), `certificate.yaml`, `issuer-{selfsigned,staging,production}.yaml`. `platform.sh` uses `kubectl`, `helm` and `git` from `PATH` and `KUBECONFIG`: `platform.sh --local` (self-signed, any checkout), `platform.sh --issuer staging|production`, `platform.sh --application` (A8), `platform.sh --check` (A10).
- **A29.** `admin-forward.sh` binds to `127.0.0.1`: 8443 to `shop-admin` 443, 8089 to `shop-admin` 8089, 8080 to Argo CD, 8025 to Mailpit. It finds the Envoy Service by its `owning-gateway-name` label.
- **A30.** `make/public.mk`: container and Docker network `shop-public`, kubeconfig `.cache/public/kubeconfig`, reports `build/reports/public-e2e`. Targets `public-up`, `public-deploy` (`PUBLIC_IMAGES=local|published`), `public-e2e`, `public-down`, `public-diagnostics`. `public-e2e` runs `admin-forward.sh` in a container `shop-public-forward` on that network, and Playwright with `--network container:shop-public-forward`, so the tunnel path is tested through its loopback. Playwright config and specs are in `tests/e2e/public/`; it reads `E2E_PUBLIC_HOST`, `E2E_PUBLIC_NODE` (`shop-public`), `E2E_REPORT_DIR` and `SHOP_OWNER_PASSWORD`. Shell checks are `tests/e2e/public/*.sh`, each run on its own by `public-e2e`.
- **A31.** Stock (slice 8, B11): `seed-stock.sh` sets 5,000 units on products whose stock row was never changed (`version = 0`), through `psql` in the `shop-db` primary pod. It is safe to re-run, runs after the first deployment, and `public-e2e` checks the result. No API change. Settings that exist today are set now (`SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT=3`); slice 8 adds its own.
- **A32.** The connection limit and request timeouts (owner decision 6) are one separate edit of `deploy/k8s/base/gateway.yaml`, made by the orchestrator after the other tasks. No implementer touches that file or `network-policies*.yaml`.
- **A33.** A16's `%2f` form: Envoy Gateway redirects escaped slashes by default (307), and the ClientTrafficPolicy stays equal to base. The test follows that one same-host redirect and requires 404 or 400 at the target.
- **A34.** `public-e2e` also proves A4 from a pod, with and without a NetworkPolicy: `169.254.0.0/16` is blocked except port 53 on `169.254.169.254`, tested against stand-in listeners so that a missing address cannot pass as blocked. It also runs `platform.sh --check`.
- **A35.** Guard, beyond A13: the expected file `make/public-render.expected.json` also covers Services, every `deploy/server` manifest and `k3s-config.yaml` (an unlisted manifest there fails), and `components/public/envoy-proxy.yaml` must equal the rendered `shop-proxy`. Rules that survive regenerating the file: `shop` listens on 80 and 443 and reaches only `web` and `api`; the realm holds only the owner; no policy but `keycloak-ingress` admits traffic to Keycloak. `overlays/public` is accepted in the Application only as `platform.sh` patches it, never in the committed file.
- **A36.** `gitops-verify` runs main's guard with the pull request's own expected file, otherwise no legitimate change could pass; it writes the diff of that file to the job summary, and reviewing it is the control, as with the Argo CD expected file.
- **A37.** The tools image stamps Helm's version (`v4.3.1` instead of `v4.3`), which `platform.sh --check` compares.

**From review round 1 of 7a-2 (2026-12-27)**

- **A38.** The expected file covers the whole render except image references: traffic policies, workloads, the Namespace and the databases included, not only A13's kinds. It must be byte-equal to its own canonical form (sorted keys, no duplicates), and the guard also covers every Helm values file `platform.sh` installs from. Fixed rules read parsed realm users in every ConfigMap field and any setting that can carry Spring profiles or JVM options.
- **A39.** Server scripts: k3s restarts whenever the running version or config differs from the installed one, whatever happened to an earlier run; a release left `pending-*` is recovered on the next run; the hostname refusal fails closed; pods reach only the API server's port on the host; new inbound IPv6 is rejected. `public-up` checks the k3s and Helm hashes against upstream.
- **A40.** `main` must require branches to be up to date before merging, once 7a-2 is merged: a pull request checked against an older base skips the public guard.
- **A41.** The owner's tunnel is `ssh -L` straight to the cluster addresses of the private Gateway, Argo CD and Mailpit; `admin-tunnel.sh` prints the command. This replaces A29's `admin-forward.sh` and the restart loop of A39: Envoy resets a connection when a browser closes it, and each reset ends `kubectl port-forward`, so 7 of 15 repeated sign-ins failed. The local ports of A29 stay. The private Playwright project runs in the node's network on the printed addresses, the public one in its own container. No policy or firewall rule changes: a node always reaches its own pods.
- **A42.** Two fixes for the first CI run of PR #49. `tests/e2e/public/raw.ts` validates certificates again (CodeQL `js/disabling-certificate-validation`): `public-e2e` writes the public half of Secret `shop-tls` to its report folder and passes it to the Playwright containers as `NODE_EXTRA_CA_CERTS`. The browser keeps `ignoreHTTPSErrors`, and `client-addresses.sh` keeps its unvalidated client: it checks addresses, not TLS. `cluster-up` tries the Calico manifest up to five times, because one failed download from raw.githubusercontent.com ended `cluster-e2e`.
