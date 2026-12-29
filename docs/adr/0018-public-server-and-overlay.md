# ADR 0018: Public server and overlay

Status: accepted (slice 7a-2, 2026-12-27). The overlay, guard and server scripts run on a local k3s container. There is no real server or domain yet (7b). Design and amendments A1 to A37: `docs/plans/slice-7-brief.md`. Steps: `docs/server-runbook.md`. Threats: "Public server" in `docs/threat-model.md`.

## Context

The shop goes on one small public server: Oracle's free Arm shape, 2 OCPUs and 8 GB, with a small x86 server as the fallback. A `git push` plus the owner's merge of the Deploy pull request must be enough to release. Everything the owner needs for running it stays off the internet. Images for both platforms came first (ADR 0014, 7a-1).

## Decisions

**k3s, one node.** `deploy/server/k3s-config.yaml` is used unchanged by the server and the local proof. Traefik, ServiceLB and metrics-server are off. NetworkPolicy is k3s's embedded controller, which rejects where Calico drops. The pod and service ranges equal kind's, so the API's trusted proxy range needs no change. Secrets are encrypted at rest. The NodePort range is `80-443`, so Envoy takes 80 and 443 and the range holds neither 6443 nor 10250. There is no IPv6, because the per-IP limits match `0.0.0.0/0` only.

**Two Gateways.** `shop` is on the internet: port 80 only redirects, and 443 serves an allow-list of paths (`/api/{categories,products,status,me,cart,checkout,orders,fake-psp,demo}`, `/logout` and the web app; `demo` since slice 8). `/api`, `/admin`, `/oauth2`, `/login` and `/realms` otherwise answer 404. `shop-admin` is a ClusterIP Service with the whole site on 443 and Keycloak on 8089, same hostname and certificate. A new endpoint stays private until it is added to the list.

**No public Keycloak sign-in at launch, and no Keycloak admin console.** Registration is off (`SHOP_REGISTRATION_ALLOWED=false`, slice 8) and the only realm user is the owner, so nobody public needs Keycloak. Visitors use demo sign-in (`SHOP_DEMO_ENABLED=true`, ADR 0017). A console is not offered on the private side either: creating its temporary admin needs Keycloak stopped, which Argo CD undoes, and the realm is imported again at every start, so changes made there are lost.

**The owner's way in is an SSH tunnel.** `deploy/server/admin-tunnel.sh` prints an `ssh -L` command to the cluster addresses of the private Gateway, Argo CD and Mailpit. The node may always reach its own pods, so no policy opens anything for it. A separate Chrome profile maps the hostname to the tunnel. Nothing extra is installed on the server.

**Overlay.** `overlays/public` is base, component `mailpit` (moved out of `components/kind`, so both can use it) and component `public`. It runs one API replica with no autoscaler, the `seed` profile, the fake payment provider, and one realm user whose password is Secret `keycloak-owner`. It adds HSTS on the public rules and lets only the private Envoy and the API reach Keycloak. No base file changes for it.

**One Deploy pull request bumps both overlays** with the same digests. `publish-needed` treats both folders as "no new images".

**Guard.** `make k8s-public-guard` runs the gitops guard's checks on the public overlay, then `make/public-render.jq` compares the whole parsed render except the Deployment images (the shop's must equal `overlays/gitops`, Valkey's and Mailpit's must equal `deploy/versions.mk`), every `deploy/server` manifest, `k3s-config.yaml` and every other file `platform.sh` installs from (Helm values, GatewayClass, Argo CD policies) with `make/public-render.expected.json`. The first version compared only routes and policies; the security review then passed ten harmful edits, such as a pod label that opens the database policy. Some rules hold even after the file is regenerated: the public Gateway listens on 80 and 443 and reaches only `web` and `api`, the realm holds only the owner, demos are on and registration is off, only `keycloak-ingress` admits traffic to Keycloak, and the environment variable names of the api and Keycloak containers come from an exact list, the api's Spring and JVM settings with exact values, and no Keycloak value holds a quote or backslash. In `gitops-verify` main's guard reads the pull request's expected file, and the reviewed diff of that file is the control.

**Certificate by HTTP-01.** cert-manager issues into Secret `shop-tls` from Let's Encrypt, staging first. Port 80 is open for the redirect anyway, and the server holds no DNS credentials. The local proof uses a self-signed issuer.

**Server scripts.** `host.sh` sets up updates, SSH, the firewall, k3s and Helm. `platform.sh` installs everything Argo CD does not manage, creates Secrets only when missing, from `/dev/urandom` and on stdin, and points the Application at `overlays/public` as a separate last step. It refuses a dirty or unpublished checkout and an `example.com` name outside `--local`. `platform.sh --check` reports drift, because Argo CD updates none of the platform.

**Firewall.** Own chains, loaded with `--noflush` so a re-run keeps k3s's rules. Oracle's `INPUT` and `FORWARD` rejects are removed because they break pod traffic; its `OUTPUT` rules stay. Pods may not reach `169.254.0.0/16` except port 53 on `169.254.169.254`, which is Oracle's resolver. The drop sits in `raw` `PREROUTING`, ahead of the accepts that k3s adds. On the host itself pods reach only TCP 6443, the API server, and new inbound IPv6 is rejected.

**No admission on the server.** It fails closed: if its webhook, Rekor or GHCR is down, no shop pod can start on a one-node server. `gitops-verify` checks signatures before merge, so it must be a required check.

**Hostname in Git.** Argo CD reads the public repository, so the name is committed. Until it is bought the repository holds `pellandmarsh.example.com`, a reserved name.

**Local and CI proof.** `make public-up public-deploy public-e2e public-down` runs the pinned k3s image as a container with 2 CPUs and 8 GB, then the server's own scripts. It never touches the kind cluster. `PUBLIC_IMAGES=local` deploys the `:dev` images, `published` the committed digests. The private tests run in the node's network and use the addresses `admin-tunnel.sh` prints, as SSH does. CI runs it as job `public-e2e` on an Arm runner.

**Operations.** Security updates reboot at 11:00 UTC when needed. An external uptime check (UptimeRobot free plan) watches `/api/status`. Data is disposable: rebuild means new data and new secrets.

**Connection limit and request timeouts.** The per-IP limits count requests, not open connections. The owner approved one change to the protected `deploy/k8s/base/gateway.yaml` for this. It is not made yet.

## Rejected

- `kubectl port-forward` on the server's loopback, used first: one reset connection ends it, and Envoy resets one when a browser closes it. With a restart loop, 7 of 15 repeated sign-ins still failed.
- One Gateway with a firewalled admin port: a NodePort Service exposes every listener on the host.
- A second hostname for admin: the API has one public origin.
- A deny-list of admin paths: spellings such as `/api/%61dmin` reach the API.
- A public sign-in page only the owner can use: it invites password guessing.
- Tailscale instead of SSH: another company and another program on the server. Switching later changes no app config.
- A shared digests component: it moves the path that every script, guard and workflow reads.
- Building `public` on top of `gitops`: it would inherit localhost settings, test users and the mail listener.
- A list of compared kinds in the expected file, chosen first because every base change then needs no regeneration: it left traffic limits, pod labels and commands unchecked. The cost of the whole snapshot is `make public-guard-expected-update` after each change to `deploy/k8s/base`.
- DNS-01 (a DNS token on the server; kept as the fallback), a proxy such as Caddy in front (hides the client address), certbot on the host.
- Running `make` on the server: needs Docker beside k3s and builds the tools image on 2 cores.
- Driving the server from the laptop over a tunnel: secrets would leave the server.
- Terraform: one VM, and a state file to protect.
- k3d: a second tool around the same image.

## Proven and not proven

A local run on 2026-12-27 (laptop, x86, cgroup v1, `:dev` images; `build/reports/public-e2e/`) passed 38 Playwright tests and the shell checks: two client containers seen as two addresses with a sent `X-Forwarded-For` ignored, CPU requests 1,060m, only ports 80 and 443 exposed, images by digest, the metadata firewall rules, 74 NetworkPolicy checks, `platform.sh --check`, no restarts, Secrets encrypted and unchanged by a second run, and stock seeded. Those reports are local and not committed.

| Proven by the local proof | Not proven until CI or the real server |
|---|---|
| Overlay, `platform.sh` and the k3s config file on real k3s | Arm: the images are built and scanned there but have not been run |
| NetworkPolicies on k3s's controller | The published images, and Argo CD pulling `overlays/public` from `main` |
| Allow-list, redirect, HSTS, 429 and 413, with a self-signed certificate | Let's Encrypt, including cert-manager's self-check inside Oracle's network |
| Private sign-in, admin and a paid order through the tunnel's addresses | The SSH tunnel itself |
| `host-firewall.sh` against stand-in metadata addresses | `host.sh` (packages, SSH, reboot, systemd) and Oracle's own firewall rules |
| Client containers seen as distinct addresses | Real internet client addresses |
| CPU requests fit | Speed on Oracle's cores, and memory staying above the idle line |

The manual run with Argo CD on local k3s after 7a-2 merges is in `tests/manual/README.md`.

## Consequences

- The public site offers the demo instead of "Sign in". The `/admin` page keeps "Sign in" for the owner, who reaches it only through the tunnel.
- Every manifest change reaches the server at merge, before the new images, so it must work with the running ones.
- Platform parts are upgraded by hand on the server (`docs/server-runbook.md`).
- The host firewall, k3s and the SSH setup have no automated test on a real Ubuntu host.
- `public-e2e` lengthens pull requests and runs beside `cluster-e2e`.
