# Launch plan: public demo (slices 7 and 8, then registration)

Agreed with the owner on 2026-12-23. This records decisions and scope; each slice still gets its own brief (`slice-7-brief.md`, `slice-8-brief.md`) and design challenge. Progress is in `STATUS.md`.

**Goal:** a public URL where a stranger can place a demo order in a minute or two, live by **2027-01-20**. If something slips, the walkthrough moves and the date stays. New ideas go to the backlog unless they block launch.

## Decisions

| # | Decision | Why |
|---|---|---|
| L1 | The repo stays public | GitHub artifact attestations need a public repo below Enterprise Cloud, and `ci.yaml` and `codeql.yaml` skip SARIF and CodeQL on private repos |
| L2 | Host on Oracle Cloud Always Free (Arm). No paid fallback set up now; a small x86 server is the alternative | Lowest cost. The free limit is 2 OCPUs and 12 GB; the server gets 2 OCPUs and 8 GB (owner, 2026-12-24), so that its memory use stays above Oracle's idle line |
| L3 | No artificial load to avoid Oracle's idle reclaim | Risks the account, and memory use should keep the server above the reported threshold |
| L4 | k3s with one API replica (confirmed by the owner 2026-12-24, after the rehearsal) | Kubernetes is worth showing live, and it fits |
| L5 | A new overlay for the public demo, not `overlays/cloud` | `cloud` requires managed services and rejects the fake payment provider, and no real one exists |
| L6 | Releases: the owner merges the "Deploy" pull request and Argo CD on the server pulls it (confirmed by the owner 2026-12-24, after the rehearsal) | GitHub never needs access to the server |
| L7 | "Try the demo" creates a new customer account per click, for a fixed 30 minutes | One click, no email address collected, no shared cart |
| L8 | Demo limits: 10 new demos an hour per IP; 100 active overall, then a friendly "busy" message; small per-demo limits on quantity and unpaid orders. All adjustable without a code change | A request must pass every limit, so they do not conflict. Sharding was considered: it solves data size, not request volume |
| L9 | A demo's cart and orders are deleted, and its stock returned, about one hour after its 30 minutes end | Unfinished payments and refunds can settle first. Each demo has its own account, so leftover carts and orders are never visible to others; only stock is shared |
| L10 | No nightly stock reset | It would undo real customers' purchases once registration exists |
| L11 | Demo accounts see a preview of the order email on the order page. No mock email verification | The mail goes to a private Mailpit, and a demo account has no address to verify |
| L12 | Public registration is off at launch and is the first release after it | It needs an email provider, a privacy notice, deletion and backups |
| L13 | Admin pages and the admin sign-in are reachable only by the owner over a private connection. Visitors see a video or screenshots | Smaller attack surface |
| L14 | The site lives on a subdomain of the owner's own domain (`pellandmarsh.<domain>`), with a footer line saying it is a portfolio demo and takes no real orders | One domain serves later projects, and an invented brand with login and payment pages can look like a scam. The footer is a deliberate exception to `PRODUCT.md` |
| L15 | An outside uptime check that emails the owner, and a script that rebuilds the server from nothing. No Grafana stack on the server and no backups before registration | Saves memory; all data is disposable until then |
| L16 | Slices 7 and 8 use the high-risk process: a second, security-focused challenger and reviewer | They face the public internet |

Out of scope: Kafka (three event types, one listener each, in one process; the Postgres outbox already survives a crash), sharding, a real payment provider, new shop features, a read-only admin demo.

## Rehearsal (before the Oracle sign-up)

Run on the local kind cluster with its node container limited to 2 CPUs and 12 GB, then 1 CPU and 6 GB, with one API replica (the base HPA minimum is 2). Measure with and without Argo CD:

- time until every pod is ready, and API and Keycloak restart time
- memory use of the node
- catalog and checkout latency for a few simultaneous visitors
- pod restarts, OOM kills and failed probes

Decide L4 and L6 from the results. Limits of the test: a laptop x86 core is not an Oracle Arm core, and kind is not k3s.

### Results (2026-12-24)

One API replica. The node ran in a separate, temporary kind cluster, so the normal one was not recreated. Raw figures, the script and the logs: `build/reports/rehearsal/` (not in Git).

| | 2 CPU, 12 GB, Argo CD | 2 CPU, 12 GB | 1 CPU, 6 GB, Argo CD | 1 CPU, 6 GB |
|---|---|---|---|---|
| Every pod ready after a reboot | 159 s | 149 s | 263 s | 240 s |
| Catalog answers after a reboot | 79 s | 67 s | 149 s | 123 s |
| API replaced | 17 s | 14 s | 40 s | 39 s |
| Keycloak replaced | 101 s | 96 s | 152 s | 147 s |
| Idle memory (working set) | 3.06 GiB | 2.46 GiB | 2.89 GiB | 2.37 GiB |
| Peak memory, cache included | 3.65 GiB | 2.98 GiB | 3.47 GiB | 2.80 GiB |
| Idle CPU | 0.42 cores | 0.37 cores | 0.44 cores | 0.40 cores |
| Shop requests while browsing, p95 | 10 ms | 10 ms | 10 ms | 9 ms |
| Checkout request, p95 | not measured | 99 ms | not measured | 493 ms |
| Payment start to paid, p95 | not measured | 1.3 s | not measured | 2.0 s |

Browsing was one visit (four or five requests) a second for a minute; checkout was five shoppers buying without pause for a minute. No container restarted during the load, nothing was OOM-killed, and no request failed. Checkout was not measured with Argo CD, because its overlay has no test sessions.

- **L4 and L6 both fit.** Argo CD costs about 0.6 GiB and 0.05 cores at idle.
- **CPU requests are the tight part, not usage.** On kind the pods without Argo CD request 2.1 CPUs (Argo CD requests none), more than the server has. kind hides this because it sees the laptop's 12 CPUs. About 0.65 of it is control-plane pods, which k3s runs inside its own process, and a second CoreDNS is another 0.1. That leaves roughly 1.35, plus 0.25 while a new API pod replaces the old one. Slice 7 must check this on k3s.
- **The pods' 2-CPU limits had to be 1** for the one-CPU runs. cgroup v1 refuses a pod limit above the node's.
- **Keycloak has 240 s to start** before Kubernetes restarts it. Replacing it took about 150 s on one CPU, so slice 7 should raise the limit if Arm is much slower.
- **Memory may be low enough to look idle to Oracle.** 20% of 12 GB is 2.4 GB, and k3s should use less than kind. Creating the server with 8 GB instead moves the line to 1.6 GB and still leaves more than twice the measured peak. Decided by the owner 2026-12-24: 8 GB.

The owner approved deleting and recreating the local cluster for this on 2026-12-23.

## Before launch: scan gate and Spring Boot

Fixed 2026-12-26 on branch `fix/scan-gate-boot` (brief `fix-scan-gate-boot-brief.md`). The text below describes the state before.

Found 2026-12-23. Nothing goes public before both parts are merged, and they ship in one pull request, because the fixed gate fails on the current versions.

- **Scan gate:** the default severity in the Makefile's `trivy_report` is `$(or $(4),HIGH,CRITICAL)`. Make reads the commas as argument separators, so every scan gates on HIGH alone and CRITICAL findings pass (since `e85d6a3`, 2026-11-17). Fix the default and add a check that a CRITICAL finding fails the gate.
- **Spring Boot 4.1.2 to 4.1.4:** fixes CVE-2026-59414 (Spring Boot, fixed in 4.1.3) and CVE-2026-118028 (Tomcat 11.0.27, fixed in 11.0.29; Boot 4.1.3 still ships 11.0.27, 4.1.4 ships 11.0.30). From reading the code, neither looks reachable: `EndpointRequest` only permits health endpoints and links, with `denyAll()` as the fallback, and the API source has no `RewriteValve`. Not tested.

## Before launch: Keycloak upgrade

Upgraded to 26.8.4 on 2026-12-31 on branch `fix/keycloak-26-8-4`; state in `STATUS.md`, "Fix: Keycloak 26.8.4". 26.8.2 has known flaws, so nothing goes public before this is merged.

## Slice 7: server and public overlay

- Publish images for Arm as well as x86. The workflows run on `ubuntu-24.04` and set no platform. Check the effect on signing, SBOMs, provenance, scans, `verify-images` and the digest pull request.
- New overlay: one API replica, seeded catalog, fake payments, private Mailpit, no `loadtest` profile, public origin, TLS.
- Its own guard, and digests that move with the "Deploy" pull request. `make/gitops-guard` pins the Argo CD Application to `overlays/gitops` today.
- k3s differences from kind: CNI and NetworkPolicy enforcement, load balancer, storage. The base expects Envoy Gateway and CloudNativePG.
- Real client IPs must reach Envoy, or per-IP limits treat all visitors as one.
- Private access to `/admin`, the admin API and Argo CD (no Keycloak admin console at launch, owner 2026-12-26). The admin sign-in shares a realm and hostname with the public site, so the brief must say how it is split.
- Server setup and rebuild script, secrets generated on the server, firewall, automatic OS updates, uptime check.

## Slice 8: demo sign-in

- `LoadtestSessionController` (ADR 0011) is the model, not the implementation: it stays localhost-only. The demo endpoint has its own setting, off by default, always grants only the customer role, and is limited as in L8.
- Minted sessions store no refresh token, so `RevalidationFilter` ends them after 5 minutes. Demo sessions need a safe way to last 30 without weakening real logins.
- The 30 minutes are fixed; the current session timeout is an idle one.
- Existing limits to reuse: `shop.checkout.max-pending-orders` 3, `max-reserved-per-product` 10, `CartRules` 10 per line and 20 lines.
- Clean-up (L9) removes the cart, orders and their payments, reservations, order emails, idempotency keys and fake-provider rows, and returns stock, in one transaction so it cannot run twice or stop halfway. It must cover each order state (unpaid releases the hold, paid returns the units, cancelled, expired and refunded return nothing twice) and run when the visitor never comes back.
- The hour covers the current timings: an order placed at minute 30 is held for 15 minutes and can be paid late for 30 more, so it settles by about minute 75, and deletion is at about minute 90. The brief must keep the delay longer than those two settings together, and make any event that still arrives for a deleted order harmless.
- Web: the "Try the demo" button, time remaining, the ended and busy messages, the email preview, the footer line, and registration hidden.

## After launch: registration

Real email provider, privacy notice, self-service account deletion, removal of accounts unused for 30 days, nightly encrypted backups of the shop and Keycloak databases stored off the server, a practised restore, and a rebuild script that restores the latest backup. Before Keycloak is reachable from the internet: stricter limits on its sign-in endpoints, and reconsider turning off pushed authorization requests (R129, `fix-keycloak-26-8-4-brief.md` K1).

## Schedule

| Dates | Launch work | Walkthrough |
|---|---|---|
| Dec 23 to 30 | Rehearsal; scan gate fix and Spring Boot 4.1.4; owner creates the Oracle account and buys the domain | Chapters 0 and 1 |
| Dec 30 to Jan 6 | Keycloak upgrade, slice 7 | Chapters 2 and 3 |
| Jan 7 to 13 | Slice 8 | Chapter 4 |
| Jan 14 to 20 | Go live, test from outside, README (link, screenshots, architecture diagram first), admin video | Chapter 5 |
| After | Registration, case study | Chapter 6, redesign, launch, feature stories |

## Walkthrough and write-ups

- **Part 1, the build story:** slices 0 to 6, the redesign, the launch. Per chapter: the problem then, the options and choice, how it connects to what existed, what went wrong and how it was fixed, likely interview questions. Source: ADRs, briefs and `STATUS*.md`. Chapter 6 explains Argo CD from first principles.
- **Part 2, feature stories:** loading the catalog, signing in, two people buying the last item, payment and the webhook, commit to running pod, finding a fault with traces and metrics.
- **System guide:** Claude drafts it as a private page, reviewed together one chapter per sitting.
- **Case study:** the owner writes it, Claude critiques. Three hard problems and their trade-offs, in this repo and linked from the README.

## To confirm

- Confirmed 2026-12-24 on [Oracle's Always Free page](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm): 2 OCPUs and 12 GB of Arm in total, split as we like, 200 GB of disk and 10 TB of outbound data a month. Oracle may reclaim a server when, over 7 days, the 95th percentile of CPU, the network use and the memory use are all under 20%.
- Domain availability and price at checkout.
