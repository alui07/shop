# Slice 6b implementation brief: Argo CD, admission, rollback, migration-lint

Branch: `slice-6b-gitops` from `main` at `6cb08ac` (6a PR #15, CI fix PR #17, first digest PR #16 merged; `main`'s overlay holds real digests with `# source-commit: d000ec4…` and no `# bootstrap`). Read first: `CLAUDE.md`, `STATUS.md` (Slice 6, "Fix: CI full history", "First real run, continued", Slice 6b), `slice-6-brief.md` (body sections 3 to 5, D62 to D64, D72; amendments A20 to A30, A38, A39, A43, A44, A46, A48, A51), ADR 0014, `docs/threat-model.md` (R78 to R92), `build/reports/slice-6a/contract.md`.

This brief does not repeat the slice 6 design. It reconciles it with the 6a code as merged and the first-run findings, and lists what 6b adds. Precedence: this file's amendments, then this file's body, then `slice-6-brief.md` amendments, then that brief's body.

Standing rules for every agent: every tool runs in a container through the `Makefile`; nothing is installed on the host, never install system packages. If Docker fails with a permission error, prefix with `sg docker -c "..."`. No git commands except read-only `git status`, `git diff`, `git log`, `git show`. Coverage gates are 100% (API line and branch; web lines, branches, functions, statements); the only exclusions are `apps/web/src/routeTree.gen.ts` and `apps/web/src/components/ui/**`; never add one, an ignore comment or a lower threshold: stop and ask. Never hand-edit `openapi.json`, `schema.d.ts`, `routeTree.gen.ts`. Every image and chart goes in `deploy/versions.mk` (tag plus digest, `# renovate:` line), at least 7 days old; read the file's comments first. Actions pinned by SHA with a `# vX.Y.Z` comment. Files under 500 lines; scratch output under `build/reports/slice-6b/`, nothing in the repo root. Never print or commit secrets. Argo CD 3.6, cosign 3, policy-controller 0.15 and Envoy Gateway 1.10 are newer than most training data: read the pinned chart's `values.yaml` and the official docs. High-risk slice: two challengers, two reviewers (second security-only).

## Goal

`make gitops-up` installs Argo CD in kind; Application `shop` tracks `refs/heads/main`, path `deploy/k8s/overlays/gitops`, and rolls out a merged digest PR within about a minute. `make deploy` and Argo CD exclude each other. Optionally `make admission-up` makes sigstore policy-controller refuse shop images without the expected provenance. Digest PRs run `cluster-e2e` against the published images (A28). `make migration-lint` guards Flyway expand-and-contract; `docs/release-and-rollback.md` documents release and rollback. The bootstrap path leaves the tooling (A46), digest commits stop being attributed to the owner, ADR 0014 and the threat model get their 6b parts.

## Versions (checked 2026-11-29; gate: published on or before 2026-11-22)

| Pin (`deploy/versions.mk`) | Value | Published | Source and note |
|---|---|---|---|
| `ARGOCD_CHART_VERSION` (argo-helm `argo-cd`) | `10.18.2` (app v3.6.2) | 2026-11-19 | `argoproj.github.io/argo-helm/index.yaml` `created`. 10.18.3 (11-23), 10.18.4, 10.19.0 (11-24), 10.19.1 (11-24, v3.6.3), 10.20.0 (11-25) are under the gate. Annotation `datasource=helm depName=argo-cd registryUrl=https://argoproj.github.io/argo-helm` |
| `ARGOCD_IMAGE` `quay.io/argoproj/argocd` | `v3.6.2@sha256:bbcc3b6e79c5963439bdc5170f6e20a52365b41878133fac5ce8d6810d2641dc` | 2026-11-18 (GitHub release) | digest from `docker buildx imagetools inspect` 2026-11-29 (manifest list). quay.io gives no timestamps (D74). v3.6.3 (2026-11-24) fixes seven advisories (D73) |
| `ARGOCD_REDIS_IMAGE` | `redis:8.6.4-alpine@sha256:2cc044fc5a07c9b701f8f1255a309ae9ad7856e694ac03513bf3648c01e40763` | tag last pushed 2026-06-23 (Docker Hub) | chart 10.18.2 default is `ecr-public.aws.com/docker/library/redis:8.6.4-alpine`, same digest (D75) |
| `POLICY_CONTROLLER_CHART_VERSION` (sigstore `policy-controller`) | `0.10.8` (app 0.13.1) | 2026-09-14 | `sigstore.github.io/helm-charts/index.yaml`; latest |
| `POLICY_CONTROLLER_IMAGE` | `ghcr.io/sigstore/policy-controller/policy-controller:v0.15.1@sha256:0492bb264fb1d9bdc8e3f343ef542cc85b7dd7c7fd8d9524b453c2bd31a1d128` | 2026-03-26 | GitHub releases; latest; v0.15.0 "Upgrade cosign v2 to v3". Overrides the chart's 0.13.1 (`@sha256:0bcd60be…`) |

All pins go in one block "GitOps platform (`make gitops-up`, `make admission-up`)" with a comment that chart and images are bumped together. `renovate.json` (CI agent): `packageRules` group "gitops platform" for `argo-cd`, `quay.io/argoproj/argocd`, the Redis image, `policy-controller` chart and image; `minimumReleaseAgeBehaviour: "timestamp-optional"` for `quay.io/argoproj/argocd` only if D74 is accepted (the `kubectl` rule's comment in `renovate.json` says "no timestamp-optional without the owner"). Chart-bundled images are passed by `--set` as `tag@digest` (A21) and recorded as `$(6)` of `helm_release` so a pin change reinstalls (`Makefile:72-80`). Prove with `helm template … | grep image:` that no image is left by tag (render saved under `build/reports/slice-6b/`).

## Reconciliation with the 6a code

Each item names the code as merged and what 6b does. Owners in brackets.

- **R1. Makefile size and includes [SUPPLY].** The `Makefile` is 438 lines (not 431). New targets go in `make/gitops.mk`, `make/admission.mk` and `make/migration-lint.mk`; the `Makefile` gets only include lines (after `Makefile:111`), the `lint` prerequisites (`Makefile:156`: `migration-lint migration-lint-test`) and the deploy check of R6.
- **R2. The Namespace is in the gitops render [GITOPS, DEPLOY].** `base/kustomization.yaml` lists `namespace.yaml`; the overlay adds the admission label by patch (`overlays/gitops/kustomization.yaml:30-41`); the guard requires that label in the rendered Namespace (`make/gitops-guard.sh:80`, `make/gitops-namespace-label.awk`). A24's `$patch: delete` in the overlay would make `main`'s 6a guard fail on the 6b PR, because `gitops-verify` runs the base commit's guard on the head tree (`ci.yaml:180-244`). Resolution D76: the overlay keeps the labelled Namespace (Git still states intent, and `deploy-gitops` in CI applies it); the Application, applied only by `make gitops-up`, removes Namespace and EnvoyProxy from Argo's render with `spec.source.kustomize.patches` (`$patch: delete`), and the AppProject does not whitelist either kind, so a missing patch fails the sync closed. `gitops-up` applies `base/namespace.yaml`, then `kubectl label namespace shop policy.sigstore.dev/include=true --overwrite`, and asserts both the label and `pod-security.kubernetes.io/enforce=restricted` by exact jsonpath (A48).
- **R3. EnvoyProxy comes from `components/kind` [GITOPS].** `components/kind/kustomization.yaml:7` adds `envoy-proxy.yaml`; `:29-42` set the Gateway `parametersRef`. `gitops-up` applies `deploy/k8s/components/kind/envoy-proxy.yaml` (it carries `namespace: shop`) before the Application (A24). The guard already fails EnvoyProxy image fields (`gitops-guard.sh:87`); Argo never applies EnvoyProxy, which satisfies A43's alternative ("Argo CD refuses EnvoyProxy changes").
- **R4. `argocd` listener entry [DEPLOY].** Base listener `http` admits namespaces `[shop, obs]` by a `matchExpressions` list (`base/gateway.yaml`). Per A17, `overlays/gitops` adds a JSON 6902 patch: `op: test` on `/spec/listeners/0/name` = `http`, then `op: add` to `/spec/listeners/0/allowedRoutes/namespaces/selector/matchExpressions/0/values/-` = `argocd`. The overlay file awk allows `patches` (`make/gitops-overlay-file.awk:32`). `deploy/gitops/argocd-route.yaml` is an HTTPRoute in `argocd` for `argocd.localhost`, parent `shop/shop` section `http`, as `deploy/observability/grafana-route.yaml`.
- **R5. Kind whitelist derivation (A23, A51) [DEPLOY].** The gitops render today holds: Deployment 5, Service 5, ConfigMap 1, NetworkPolicy 19, PodDisruptionBudget 2, HorizontalPodAutoscaler 1, Gateway 1, HTTPRoute 3, HTTPRouteFilter 1, BackendTrafficPolicy 2, ClientTrafficPolicy 1, CNPG `Cluster` 2, Namespace 1, EnvoyProxy 1 (rendered 2026-11-29, `build/reports/slice-6b/gitops-render.yaml`). The AppProject's `namespaceResourceWhitelist` is exactly the first twelve (group plus kind); `clusterResourceWhitelist: []`. New guard check: every rendered `apiVersion`/`kind` pair other than core `Namespace` and `gateway.envoyproxy.io` `EnvoyProxy` is in `deploy/gitops/project.yaml`'s whitelist, read from the checkout that runs the guard (not from `GITOPS_K8S_DIR`), and `project.yaml` never lists Secret, ServiceAccount, Role, RoleBinding, EnvoyProxy, EnvoyExtensionPolicy, Backend, SecurityPolicy or EnvoyPatchPolicy (fixtures for each). The guard also checks that `deploy/gitops/application.yaml` deletes exactly Namespace `shop` and EnvoyProxy `shop-proxy`.
- **R6. `make deploy` refusal today is by name only [SUPPLY].** `deploy-overlay-check` (`Makefile:341-343`) refuses `OVERLAY=gitops|cloud` before building. D63's Application check needs the cluster, so it goes at the top of `deploy-apply` (`Makefile:345`), which `deploy` and the loadtest targets reach: `kubectl get applications.argoproj.io -A -o name`; "no such resource type" counts as no Argo CD; any other error fails closed; a listed Application refuses with "run make gitops-down first".
- **R7. CNPG `Prune=false,Delete=false` (A25) [DEPLOY].** Not in the overlay yet. Add one patch in `overlays/gitops` annotating `shop-db` and `keycloak-db` with `argocd.argoproj.io/sync-options: Prune=false,Delete=false`; new guard check plus a bad fixture without it. This passes `main`'s 6a guard (annotations are not image fields).
- **R8. `cluster-e2e` is local-only and shallow [CI, GITOPS].** `ci.yaml:118-163` runs `make cluster-up deploy cluster-e2e` with a depth-1 checkout. A28 needs mode selection (D77) and a new target `deploy-gitops` [GITOPS]: namespace, `apply_secrets` (the `Makefile:325` macro), then `kubectl kustomize deploy/k8s/overlays/gitops | kubectl apply --server-side --field-manager=shop-deploy`, the same waits as `deploy-apply` (`Makefile:368-376`), no build, no `kind load`, no `sed`. It refuses when an Argo Application exists. Kind pulls the GHCR digests anonymously (packages are public, STATUS 2026-11-28).
- **R9. `migration-lint` history (A29) is already there.** PR #17 set `fetch-depth: 0` on the `ci` job (`ci.yaml:25-29`); `lint` runs inside `make ci` there, so no workflow change is needed for it.
- **R10. Bootstrap paths to remove (A46, D79) [SUPPLY, DEPLOY, CI].** `main` is past bootstrap (checked 2026-11-29). Paths: `deploy/k8s-tools/resolve-digests.sh:43-48` (marker branch, `SKIP_BOOTSTRAP`), `bump-gitops-digests.sh:30-34,44,53` (marker handling), `overlay-lib.sh:31-32` (`has_marker`), `verify-images.sh:10-23`, `host-lib.sh:36` (`SKIP_BOOTSTRAP` key), `make/supply-chain.mk:26` (`-u SKIP_BOOTSTRAP`), `make/gitops-overlay-file.awk:35-38,97-102` (any `# bootstrap` line or all-zero digest or commit now fails), `.github/workflows/ci.yaml:208-213` (missing base tooling now fails closed), `.github/workflows/supply-chain.yaml:286` (zero compare-link branch), `supply-chain-test.sh` cases at lines 70-78, 129-132, 155-164, 184, 257-261 (rewrite as "marker now rejected"), guard fixtures `good-bootstrap`, `bad-bootstrap-nonzero-commit`, `bad-zero-commit-without-bootstrap`, `bad-zeros-without-marker`, `bad-partial-zero-digests`, `bad-marker-with-real-digest`, `bad-rollback-while-bootstrapped`, `bad-markers-out-of-order` (keep one "bootstrap marker rejected" and one "zero digest rejected" fixture). `publish-needed.sh:10` keeps failing closed to `true` on a zero commit. Docs: R79 closed, G3 rewritten, ADR 0014 bootstrap sentences.
- **R11. Local `verify-images` and Docker Desktop credentials [DOCS].** `cosign_run` already honours `DOCKER_CONFIG` (`host-lib.sh:17-20`). The snag (host config with `credsStore: desktop.exe`, which the cosign container cannot run) is documentation only: in `tests/manual/README.md` first-run step 4, run `mkdir -p build/first-run/docker && echo '{}' > build/first-run/docker/config.json && DOCKER_CONFIG=$PWD/build/first-run/docker make verify-images OVERLAY_FILE=…` (packages are public; no credentials needed).
- **R12. Digest commits attributed to the owner [CI].** `supply-chain.yaml:312-322` sets no `author`, `committer` or `sign-commits`; v8.1.3 defaults `author` to `github.actor`. Add `sign-commits: true` (D80): the commit is created through the API, signed and authored by the App's bot, and the action ignores `author`/`committer` (create-pull-request `docs/concepts-guidelines.md`, "Commit signing", v8.1.3, read 2026-11-29). Check on the first 6b-era digest PR that the commit shows "Verified" and the App as author.
- **R13. Reconciliation jitter [GITOPS].** Chart 10.18.2 defaults `timeout.reconciliation: 120s` and `timeout.reconciliation.jitter: 60s` (`values.yaml` lines 217, 220). Set `60s` and `0s`, or the "about a minute" demo becomes up to three.
- **R14. policy-controller chart facts (S2 state) [ADMISSION].** Chart 0.10.8: `ClusterImagePolicy` keyless `identities` have only `issuer`, `issuerRegExp`, `subject`, `subjectRegExp` (CRD lines 175-195), so A39's repository and ref binding cannot be a certificate-extension match; it must be an attestation `policy` (`type: cue`) on the provenance predicate (repository, ref, and the source URI `git+https://github.com/alui07/shop@refs/heads/main`). The CRD has `signatureFormat` (A26). `webhook.failurePolicy: Fail` (default). The post-delete hook `leases-cleanup` runs `cgr.dev/chainguard/kubectl:latest-dev` (unpinned): uninstall with `--no-hooks` and delete the leases with our `KUBECTL_IMAGE`. Pods set no `seccompProfile`: `cosign-system` gets PSA `enforce: baseline`. Chart requests 128Mi (limit 512Mi).
- **R15. Memory gates [GITOPS].** `obs-memory` is inline awk (`make/obs.mk:163-171`). Move it to `make/memory-requests.awk` (namespace and limit as variables) and call it from `obs-memory` and new `gitops-memory` (`argocd`, 640 MiB) and `admission-memory` (`cosign-system`, 192 MiB). A30: `gitops-up` refuses when namespace `obs` exists unless `ALLOW_BOTH=1`; `obs-up` (`obs.mk:143-144`) gets the reverse check for `argocd`.
- **R16. Switching from `make deploy` to Argo CD leaves fields behind [GITOPS].** `deploy-apply` sets `imagePullPolicy: Never` and placeholder-replaced annotations under field manager `shop-deploy`. Argo's server-side apply does not remove fields another manager owns, so after `gitops-up` over a `make deploy` stack the GHCR pods would keep `Never` (`ErrImageNeverPull`). D83: `gitops-up` refuses when `deploy/api` in `shop` lists manager `shop-deploy` in `managedFields`, with "run make cluster-down cluster-up first". After `gitops-down`, `make deploy` works on the leftovers (same values, no conflict) and is tested once at integration.
- **R17. Schemas [GITOPS].** `argoproj.io/application_v1alpha1.json` and `appproject_v1alpha1.json` exist at `CRD_SCHEMAS_REF` `49729e49…` (HTTP 200, 2026-11-29; Application schema has `kustomize.patches`). `k8s-lint` (`Makefile:432-438`) adds `deploy/gitops/*.yaml` to its kubeconform list [SUPPLY edits the line]. `ClusterImagePolicy` is validated with `kubectl apply --dry-run=server` in `admission-up` (A26), not by kubeconform.
- **R18. Overlay and tooling transition [all].** `gitops-verify` runs `main`'s tooling, so the 6b PR's own overlay changes (R4, R7) are checked by the 6a guard and must pass it; 6b's new guard checks (R5, R7, R10) apply from the first PR after 6b merges. The `cluster-e2e` mode switch (D77) takes effect on the 6b PR itself, because `pull_request` runs the PR's workflow.
- **R19. Threat model size.** `docs/threat-model.md` is 380 lines; 6b adds about 30, under the A32 split threshold of 500.

## What 6b builds

### Argo CD profile (`make/gitops.mk`, `deploy/gitops/**`) [GITOPS]

`gitops-up` (needs the cluster; never in CI), in order: refuse per R15 (obs), R16 (deploy stack); namespace `argocd` with PSA `enforce: restricted` (fall back to `baseline` only if the chart's pods fail it; record which); `helm_release argocd` with `deploy/gitops/argocd-values.yaml` and the R13, A21 keys: `configs.params."server.insecure": true`, `dex.enabled: false`, `notifications.enabled: false`, `applicationSet.replicas: 0`, `commitServer.enabled: false` (default), `global.networkPolicy.create: false`, `configs.cm`: `admin.enabled: "false"`, `users.anonymous.enabled: "true"`, `timeout.reconciliation: 60s`, `timeout.reconciliation.jitter: 0s`, `kustomize.buildOptions` unset (no `--enable-helm`, A38); `configs.rbac`: `policy.default: role:anon`, `policy.csv` with `p, role:anon, applications, get, shop/*, allow` and `p, role:anon, projects, get, shop, allow` only (A20); requests controller 256Mi, repo-server 128Mi, server 64Mi, Redis 32Mi, redis-secret-init 32Mi; images per Versions. Then `deploy/gitops/network-policies.yaml` (A21: default deny; DNS; repo-server egress TCP 443 to `0.0.0.0/0` for github.com; controller and server egress to the API server 6443 as `db-egress`; Redis 6379 from controller, server, repo-server; repo-server 8081 from controller and server; redis-secret-init kube-API egress; server 8080 from the Envoy pods in `envoy-gateway-system`), the route (R4), the shop Namespace and label (R2), `apply_secrets`, EnvoyProxy (R3), then `project.yaml` and `application.yaml` with `kubectl apply --server-side`. Wait until the Application is `Synced` and `Healthy` (15 min), then `gitops-memory`. Print the UI URL `http://argocd.localhost:8088`.

`application.yaml`: project `shop`; source `repoURL: https://github.com/alui07/shop.git`, `targetRevision: refs/heads/main` (A44), `path: deploy/k8s/overlays/gitops`, `kustomize.patches` (R2); destination `https://kubernetes.default.svc`, namespace `shop`; `syncPolicy.automated {prune: true, selfHeal: true}`, `syncOptions: [ServerSideApply=true, CreateNamespace=false]`, `retry.limit: 5`; annotation `argocd.argoproj.io/compare-options: ServerSideDiff=true` (fewer CRD-default diffs); finalizer `resources-finalizer.argocd.argoproj.io` (cascade on delete). `ignoreDifferences` only for drift the first sync shows, each with a comment; the api Deployment sets no `replicas` (`base/hpa.yaml:1`), so HPA needs none. `project.yaml`: `sourceRepos` the one URL, one destination, whitelists per R5, no roles, no `sourceNamespaces`. Both are applied only by `make gitops-up`, never synced from Git (ADR 0014).

`gitops-down`: delete the Application (`--wait`, cascade; CNPG Clusters stay, A25), remove the namespace label, `helm uninstall argocd --wait`, delete namespace `argocd`, the Argo CRDs and the stamp. `gitops-status`: sync status, health, synced revision, and the running api, web, keycloak images against `git show origin/main:deploy/k8s/overlays/gitops/kustomization.yaml` (in `k8s-tools`); exit 1 on a mismatch. `gitops-sync`: annotate the Application `argocd.argoproj.io/refresh=normal`. `deploy-gitops`: R8.

### Deploy and Argo CD exclusivity (D63) [SUPPLY, GITOPS]

R6 in `deploy-apply`; `deploy-gitops` refuses the same way; `gitops-up` refuses over a `make deploy` stack (R16). README states the switch: `make gitops-down` then `make deploy`, or `make cluster-down cluster-up gitops-up`.

### Admission (D64, A26, A39, A43; D78) [ADMISSION]

Start with spike S2, time-boxed to half a day, on a cluster with `gitops-up`: install chart 0.10.8 with image v0.15.1 (`make/admission.mk`, values `deploy/admission/values.yaml`, `webhook.configData.no-match-policy: deny`), apply one `ClusterImagePolicy` `shop-images` (glob `ghcr.io/alui07/shop/**`; authority keyless `identities: [{issuer: https://token.actions.githubusercontent.com, subject: https://github.com/alui07/shop/.github/workflows/supply-chain.yaml@refs/heads/main}]`, `signatureFormat: bundle`; `attestations: [{name: provenance, predicateType: https://slsa.dev/provenance/v1, policy: {type: cue, data: …}}]` binding repository, ref and source URI, written from a real predicate saved by `make verify-images` under `build/publish/verify/`). Pass criteria: (a) a pod of the overlay's api digest is admitted; (b) a pod of an unsigned digest (the dry-run image pushed nowhere, or `ghcr.io/alui07/shop/api@` any old unsigned digest) is denied; (c) a CUE policy with a wrong repository denies the real digest; (d) static `pass` policies admit the Valkey, Mailpit, CNPG Postgres and CNPG `bootstrap-controller` init-container images (read the exact references from the running pods) and an unlisted image is denied. All four pass: build `admission-up` (above plus `kubectl apply --dry-run=server` of the policies, `admission-memory`), `admission-check` (b, c-like negative with a throwaway policy name, d's unlisted image), `admission-down` (break-glass: `helm uninstall --no-hooks`, delete leases, webhooks, namespace). Any fails: drop D64 in 6b, record the result in the amendments and residual R87, and do not ship `make/admission.mk`. Admission covers namespace `shop` only; Envoy proxy pods and image volumes are not covered (R3 and the guard's A43 check carry those).

### `cluster-e2e` on digest PRs (A28, D77) [CI]

`cluster-e2e` checkout gets `fetch-depth: 0`. A step computes the mode from `env:` values (`BASE_SHA`, `HEAD_SHA`, regex-checked): `gitops` when the event is `pull_request` and every path in `git diff --no-renames --name-only "$BASE_SHA...$HEAD_SHA"` is under `deploy/k8s/overlays/gitops/`; otherwise `local` (any error falls back to `local`). Then `make cluster-up deploy cluster-e2e` or `make cluster-up deploy-gitops cluster-e2e`. No re-verification in this job: `gitops-verify` is required and the PR already controls its own workflow (R89). Reports and uploads as today.

### Migration lint (D72, A29, D82) [MIGRATION]

`make/migration-lint.mk` plus `make/migration-lint.sh` (POSIX sh, runs in `k8s-tools` with `$(tools_pure)`, repository read-only). `MIGRATION_BASE ?= origin/main`; base = `git merge-base HEAD $(MIGRATION_BASE)`, missing ref fails with a clear message. Rules on `services/api/src/main/resources/db/migration/`: every `V*.sql` present at the base is byte-identical in the working tree (no edit, delete or rename; also compares the working tree, not only `HEAD`); new files match `V<n>__<name>.sql` with `n` above the base's highest; a new file whose SQL, comments stripped, contains `DROP`, `RENAME`, `SET NOT NULL` or `ALTER COLUMN … TYPE` (case-insensitive) needs a line `-- contract: expanded in V<m>` with `V<m>` an existing migration at the base. `migration-lint-test` builds temporary repositories under `build/` (`mktemp -d`, as A53) with cases: edited V1, deleted V2, renamed file, lower version, DROP without and with a valid line, line naming a missing version, missing base ref, clean tree. Both in `lint`. `db/seed/R__*` is out of scope.

### Rollback and release doc (section 5) [DOCS]

`docs/release-and-rollback.md`: release = digest PR merge; Argo CD syncs within about a minute (`make gitops-status`). Rollback, fast path: a PR that restores the previous overlay (a `git revert` of the digest PR) and adds `# rollback-to: <old commit>` (equal to its `source-commit`, or `gitops-verify` fails the descent check, A6); it is reviewed like any PR. Then revert the bad code on `main` too: the next push publishes `HEAD` and opens a digest PR that would redeploy the bad code otherwise (R82). Never `kubectl set image` in gitops mode (self-heal undoes it). Flyway: expand, migrate code, contract one release later; older code starts against a newer schema because `spring.flyway.ignore-migration-patterns` is `*:future,repeatable:missing` (`application.yaml:13-14`); backfills in batches with `SET LOCAL lock_timeout` and `statement_timeout` (the pool sets `lock_timeout=3s`, `statement_timeout=5s`); worked example on `orders` (add nullable column, dual write, backfill, read switch, then the contract migration with its `-- contract:` line). Secret rotation in gitops mode: `make secrets` then `make kubectl ARGS="-n shop rollout restart deploy/api …"` (no hash annotations in the gitops overlay).

### ADR 0014 and threat model [DOCS]

ADR 0014: replace the `TODO(6b)` paragraph (line 49) with the 6b decisions as built: D62 to D64 with R2 (Application-side patches), R5, A20, A21, A25, A30, A38, A44, the S2 result, A28 mode switch, D72, A46 done. Threat model: R79 closed (bootstrap removed), R86 closed for digest PRs (A28), R87 narrowed (admission result, `failurePolicy: Fail`, break-glass), R88 (A20 role), new STRIDE rows for Argo CD (anonymous UI, repo-server egress to the internet, controller cluster-admin, Application and AppProject outside Git), the admission webhook, and migration-lint; new residuals from R16 and the 6b challenges.

## First-run follow-ups

| Item | 6b? |
|---|---|
| (a) A46 bootstrap removal | in scope (R10, D79) |
| (b) digest commit identity | in scope (R12, D80) |
| (c) `credsStore: desktop.exe` snag | in scope, docs (R11) |
| (d1) Checklist step 6 (`main` run 46252505773 skips publish, no second PR) | orchestrator confirms before implementation; record in STATUS |
| (d2) "Require branches to be up to date" not set (R91) | owner setting, D81 |
| (d3) A9 `publish` timing margin | orchestrator reads the `publish` duration of runs 46205077734 and 46244181867 and records it; change `timeout-minutes` only if under 10 minutes of margin |
| (d4) Keycloak guava ignore expires 2027-02-20 | deferred; Renovate or a manual check before expiry |
| (d5) stacked PRs fail the dry run (fix-ci review nit) | deferred; accepted |

## Work split (parallel Sonnet implementers, non-overlapping files)

The orchestrator writes `build/reports/slice-6b/contract.md` first: target names and variables (`gitops-up`, `gitops-down`, `gitops-status`, `gitops-sync`, `gitops-memory`, `deploy-gitops`, `admission-up`, `admission-check`, `admission-down`, `admission-memory`, `migration-lint`, `migration-lint-test`), the R5 kind list and `project.yaml` format, the R2 patch text, and the Makefile lines SUPPLY adds.

| Agent | Files | Verify (reports under `build/reports/slice-6b/<agent>.md`) |
|---|---|---|
| GITOPS | `make/gitops.mk`, `deploy/gitops/**`, `make/memory-requests.awk`, `make/obs.mk` (R15 only), `deploy/versions.mk` (all 6b pins, incl. admission) | `make k8s-tools`, `helm template` image check, `make cluster-up gitops-up gitops-status gitops-memory`, UI reachable read-only, an anonymous write attempt refused, NetworkPolicy probes in `argocd` (as `network-policy-test.sh`), `make cluster-e2e` against the Argo-deployed stack, `make gitops-down deploy`, refusals (R6, R15, R16), `make deploy-gitops` on a fresh cluster |
| ADMISSION | `make/admission.mk`, `deploy/admission/**` | S2 spike report first (pass criteria a to d); then `make admission-up admission-check admission-down`, `make cluster-e2e` with admission up |
| DEPLOY | `deploy/k8s/overlays/gitops/kustomization.yaml` (R4, R7), `make/gitops-guard.mk`, `make/gitops-guard.sh`, `make/gitops-*.awk`, `deploy/k8s/testdata/gitops-guard/**` | `make gitops-guard-test`, `make k8s-lint`, `make scan-fs`; the 6a guard from `main` (`git show main:make/…` into `build/`) passes on the new overlay (R18) |
| SUPPLY | `Makefile`, `make/supply-chain.mk`, `deploy/k8s-tools/**` | `make supply-chain-test`, `make publish-dry-run`, `make lint`, `make verify-images OVERLAY_FILE=deploy/k8s/overlays/gitops/kustomization.yaml` (with R11's `DOCKER_CONFIG`) |
| MIGRATION | `make/migration-lint.mk`, `make/migration-lint.sh` | `make migration-lint migration-lint-test`; a scratch edit of `V1` in a temp copy fails |
| CI | `.github/workflows/ci.yaml`, `.github/workflows/supply-chain.yaml`, `renovate.json` | `make workflow-lint`, `make renovate-validate` |
| DOCS | `docs/adr/0014-…`, `docs/threat-model.md`, `docs/release-and-rollback.md`, `README.md`, `tests/README.md`, `tests/manual/README.md` | `make lint` |

DOCS adds to `tests/manual/README.md`: R11; "Argo CD loop (slice 6b)" (gitops-up, UI read-only, demo steps, gitops-down then deploy); "Admission" if kept; D81 ruleset option; the R12 "Verified" check on the next digest PR.

**Orchestrator integration.** `make generate` (no diff), `make ci`, `make publish-dry-run`, `make cluster-down cluster-up deploy cluster-e2e`, then `make cluster-down cluster-up gitops-up gitops-status cluster-e2e` (Argo syncs `main`'s overlay, which still lacks the 6b overlay changes: no `argocd` listener and no A25 annotations until 6b merges, so the UI route and CNPG `Delete=false` are checked after merge), `make gitops-down deploy` (round trip), and admission if kept. Memory: gitops or obs, not both; `docker stats shop-control-plane --no-stream` recorded. Evidence under `build/reports/slice-6b/integ/`.

**Gitops demo (after 6b merges; owner and orchestrator).** The 6b merge changes code paths, so `main` publishes and opens a digest PR (signed commit by the App, R12; its `cluster-e2e` runs in `gitops` mode, A28). With `make gitops-up` running on the merged `main`: owner merges the digest PR; `make gitops-status` shows the new digests within about a minute; UI at `http://argocd.localhost:8088` shows `Synced`/`Healthy`; `gitops-down` keeps both CNPG Clusters. Evidence in `build/reports/slice-6b/demo/`, result in STATUS. Failures are fixed forward on a new branch.

## Owner decisions needed

| # | Decision | Recommendation | Alternative |
|---|---|---|---|
| D73 | Argo CD version | **Build on chart 10.18.2 / v3.6.2 (gate); bump to 10.19.1 / v3.6.3 once it passes the gate on 2026-12-01, before the 6b PR opens.** v3.6.3's seven advisories mostly need Dex, repo credentials, ApplicationSet or Helm apps (all off here); the relevant one is a high-severity unauthenticated API-server crash (a loopback UI DoS) | Exception to the gate now for v3.6.3 |
| D74 | Renovate age gate for `quay.io/argoproj/argocd` (no timestamps) | **`timestamp-optional`, scoped to that image, grouped with the chart (which has dates), so the chart's age gates the pair** | Disable Renovate for it and bump by hand with the chart |
| D75 | Redis image source | **Docker Hub `redis:8.6.4-alpine` (same digest as the chart's ECR default; Renovate gets timestamps)** | Keep `ecr-public.aws.com/docker/library/redis` (chart default, no Docker Hub rate limit) |
| D76 | Namespace and EnvoyProxy outside Argo (A24) | **Application `kustomize.patches` delete them from Argo's render; whitelist excludes them; overlay unchanged (R2)** | `$patch: delete` in the overlay as A24 says: needs a guard change that `main`'s guard rejects on the 6b PR, so an admin bypass merge |
| D77 | A28 mode | **`gitops` mode when a PR changes only `deploy/k8s/overlays/gitops/` (digest PRs); otherwise `local`** | A separate required job `cluster-e2e-gitops` whenever the overlay changes (about +15 min on such PRs; also tests the 6b PR's overlay in CI) |
| D78 | Admission (D64) | **Keep, behind the half-day S2 spike with pass criteria a to d; drop if any fails.** Local demo value only; it adds a fail-closed webhook and a CUE policy to maintain | Drop now and record residual R87 |
| D79 | A46 bootstrap removal | **In 6b (R10)** | A separate small PR before 6b |
| D80 | Digest commit identity | **`sign-commits: true`** (App bot author, verified signature) | Set `author`/`committer` to `<app-slug>[bot]` from the token step (unsigned) |
| D81 | R91 "Require branches to be up to date" on `main` | **Turn it on** (digest PRs are force-updated anyway) | Leave off; R91 accepted |
| D82 | migration-lint scope | **DROP, RENAME, SET NOT NULL, ALTER COLUMN TYPE** | D72's DROP and RENAME only |
| D83 | `gitops-up` over a `make deploy` stack (R16) | **Refuse; owner recreates the cluster** | `gitops-up` deletes the shop Deployments first (keeps CNPG data, more code) |

## Risks and open questions

1. **S2** (admission) may fail on GHCR referrer discovery of `actions/attest` bundles, the CUE binding, or CNPG init-container matching; then D64 is dropped (D78).
2. **S3, Argo behaviour unproven:** `kustomize.patches` with `$patch: delete` (R2), `ServerSideDiff` on CNPG and Envoy Gateway objects, and whether Argo's bundled kustomize renders like `KUBECTL_IMAGE`'s. First sync at integration proves it; fallback for R2 is `configs.cm` `resource.exclusions` for Namespace and EnvoyProxy (record as an amendment).
3. **Demo only after merge:** Argo tracks `main`, so the 6b overlay changes and the real loop are proven after the 6b PR merges; expect a fix-forward PR.
4. **Digest PR `cluster-e2e` tests `main`'s tests against images of `source-commit`;** if `main` moved, a newer bump replaces the PR (force-updated branch).
5. **Memory:** Argo CD about 0.5 GiB of requests plus 0.13 GiB admission on a node at about 3.7 GiB; gitops and obs are exclusive (A30).
6. **Repo-server egress** to `0.0.0.0/0:443` is wider than github.com (NetworkPolicy has no DNS names); residual.
7. **Argo v3.6.2 vs v3.6.3** (D73) if the bump slips past the PR.

## Security and failure-mode checklist (both challengers)

- **Trust boundaries.** What Argo CD applies comes only from `refs/heads/main` of one repository; AppProject and Application are outside Git. Can a merged PR widen what Argo applies (new kinds, other namespaces, cluster-scoped objects, code-carrying kinds, A51)? Does the R5 guard read the whitelist from the trusted tree?
- **Namespace and admission label.** Can anything in Git remove the PSA or admission labels (R2)? Does `gitops-down` leave the label so `:dev` images are later denied?
- **Argo CD exposure.** Anonymous role limited to `get` on applications and projects (A20); no logs, exec or sync; admin off; loopback only; API-server crash advisory (D73). Repo-server: no Helm, no plugins, no remote bases (A18, A38); egress breadth.
- **Exclusivity and drift.** `make deploy` vs Argo (R6, R16): fail-closed errors; self-heal against manual changes; prune never deletes CNPG data (A25).
- **Admission.** `failurePolicy: Fail` with Sigstore, TUF or GHCR down: running pods stay, new ones are denied; break-glass works without the chart's unpinned hook; CUE policy binds repository and ref (A39); `no-match-policy: deny` with exact static digests; what it does not cover (Envoy pods, image volumes).
- **A28.** Mode selection cannot reduce testing of a code PR; images run in CI are untrusted until `gitops-verify` passes (both required).
- **Bootstrap removal.** After R10, can any input (environment, marker, zero digest, missing base tooling) skip verification?
- **migration-lint.** Bypass by renaming, case, comments, a second statement on one line, or editing the working tree vs `HEAD`.
- **Digest commits.** With `sign-commits`, does the App gain any permission, and does the last-push-approval rule still need the owner's approval?
- **Secrets.** No secret in Git, values, logs or the Argo UI (`apply_secrets` only; Argo whitelist has no Secret); Redis password generated in-cluster by the chart.

## Amendments

Folded in 2026-11-30 from `build/reports/slice-6b-challenge.md` (general: SF1 to SF10, N1 to N9) and `build/reports/slice-6b-security-challenge.md` (security: B1, S1 to S9, N1 to N7). Every finding was accepted except where an item says otherwise. These amendments override the body.

### Owner decisions (2026-11-30)

- **D73: hard gate.** Implement on chart 10.18.2 / v3.6.2. On or after 2026-12-01, and before integration starts (not just before the PR opens), bump to chart 10.19.1 / v3.6.3 with the 7-day gate checked, so that integration and S2 run on the version that ships. D73 also covers CVE-2026-15416 (repo-server RCE, no upstream fix; M3) and GHSA-w7rw-fg89-2cjf (M4).
- **D74: the alternative.** Disable Renovate for `quay.io/argoproj/argocd` and bump it by hand with the chart (M15). This replaces general SF10 and resolves security S9.
- **D75, D76, D77, D79, D80, D81, D83: as recommended.**
- **D78:** keep admission behind spike S2, with the criteria as amended in M7. If any criterion fails, drop admission.
- **D82: extended** (M10).

### Amendments

- **M1. No extra files in the gitops app path** (security B1) [DEPLOY]. Argo CD reads `.argocd-source.yaml` and `.argocd-source-<app>.yaml` from the source path. Those files can override `kustomize.images` and `patches`.
  - The guard fails on any file under `deploy/k8s/overlays/gitops/` other than `kustomization.yaml`, dotfiles included.
  - It also fails on any file named `.argocd-source*` anywhere under the k8s directory the guard is given.
  - Bad fixtures: `.argocd-source.yaml`, `.argocd-source-shop.yaml`, and a stray `extra.yaml`.
  - Evidence that Argo honours the file comes from the Argo CD docs (`user-guide/parameters`, cited in ADR 0014). There is no live test, because the Application tracks only `main`.
  - R18: `main`'s 6a guard lacks this check, so review is the only control until 6b merges. The threat model records the file as a Git-side input to Argo CD.
- **M2. Argo annotations allowlist** (security S1) [DEPLOY]. The render may carry exactly one `argocd.argoproj.io/*` annotation: `argocd.argoproj.io/sync-options: Prune=false,Delete=false`, on `Cluster/shop-db` and `Cluster/keycloak-db` only.
  - The guard fails on any other `argocd.argoproj.io/` key, value or object.
  - Bad fixtures: a `hook` annotation, `sync-options: Replace=true`, and `compare-options: IgnoreExtraneous`.
  - R7's "annotation missing" fixture still applies.
- **M3. The `argocd` NetworkPolicies are load-bearing** (security S2, N7) [GITOPS].
  - Ingress to repo-server 8081 is allowed only from the controller and server.
  - Ingress to Redis 6379 is allowed only from the controller, server and repo-server.
  - Repo-server egress on 443 goes to `0.0.0.0/0` `except` the pod and service CIDRs of the kind cluster. Read them from the kind config; do not guess.
  - `network-policy-test.sh` gets denied probes, run when namespace `argocd` exists: to `argocd-repo-server:8081` and `argocd-redis:6379`, each from a `shop` pod, from the `netpol-probe` namespace and from a pod labelled like the Envoy pods; and to Redis from `argocd-server`. Allowed probes cover the intended flows.
  - The probe output under `build/reports/slice-6b/` is a precondition for review approval.
  - The threat model names CVE-2026-15416 and records "AppProject check at sync is the effective boundary" as a residual.
- **M4. The UI route hides unauthenticated API surface** (security S3) [GITOPS]. `deploy/gitops/argocd-route.yaml` returns 404 for:
  - `/api/webhook`;
  - `/repository.RepositoryService/`;
  - `/application.ApplicationService/GetManifestsWithFiles`;
  - `/api/v1/applications/*/manifests`.

  Use an Envoy Gateway `HTTPRouteFilter` direct response in `argocd` (the shop overlay already uses `HTTPRouteFilter`), with more specific path matches routed to it. Check against v3.6.x RBAC whether `role:anon` with `applications, get` can call `GetManifests` with an arbitrary `revision`, and record the answer.
  - Probes: with the route, a 404 through the gateway for each blocked path (post-merge demo, see M11).
  - Before merge: the same requests through `port-forward` show what the server itself allows. Record the result.
- **M5. Admission binds issuer and SAN only** (security S4) [ADMISSION, DOCS]. The CUE policy on the provenance predicate is a consistency check. It is not A39's repository binding, because a foreign caller of `supply-chain.yaml@main` can sign any predicate. ADR 0014, R87 and R92 say this:
  - the repository binding is enforced by `gitops-verify` (`verify-images.sh` certificate-extension flags);
  - the `github.repository == 'alui07/shop'` conditions in `supply-chain.yaml` are the only guard against foreign callers.
- **M6. CNPG operator image pin** (general SF3, security S5) [GITOPS: `versions.mk`; SUPPLY: `cluster-up` line; ADMISSION: policy].
  - GITOPS adds `CNPG_OPERATOR_IMAGE := ghcr.io/cloudnative-pg/cloudnative-pg:<chart 0.29.1 appVersion>@sha256:…` with a `# renovate:` line, grouped with `CNPG_CHART_VERSION` and bumped together, with a comment saying so.
  - SUPPLY passes it to the CNPG `helm_release` in `cluster-up` as `--set image.repository=… --set image.tag=<tag>@<digest>` (check the chart's keys), and records it in `$(6)`.
  - ADMISSION generates the static pass list only from `versions.mk` plus the base `imageName` fields, never from live pods. `admission-check` fails when a running `shop` image is not in the generated list.
- **M7. S2 criteria revised** (general SF4, SF5, N8; security N5) [ADMISSION].
  - (b) A real, pullable image with no shop attestation is denied, and the denial message must say no matching attestation or identity mismatch, not "manifest unknown". Use a public image under a throwaway `ClusterImagePolicy` that globs it with the shop authority.
  - (c) as before (a wrong-repository CUE policy, or a wrong `subject`, denies the real api digest).
  - (d) static pass entries come from M6.
  - New (e): with admission up for 15 min, the Application stays `Synced`/`Healthy` with no `ComparisonError`, the CNPG instance pods do not restart, and no webhook timeouts appear in the controller or policy-controller logs.
  - Record what sync does while GHCR is unreachable (block egress or point DNS away), and record the chart 0.10.8 CRD (app 0.13.1) versus image v0.15.1 skew.
  - `admission-up` refuses when namespace `shop` lacks `policy.sigstore.dev/include=true`.
  - `admission-down` order: scale the webhook Deployment to 0, delete the Validating and Mutating webhook configurations, `helm uninstall --no-hooks`, delete the leases with `KUBECTL_IMAGE`, delete the namespace.
- **M8. Guard on fields that reach outside `shop`** (security S6) [DEPLOY]. The guard rejects:
  - a Service whose `type` is anything other than `ClusterIP` (or absent), or that sets `externalIPs` or `externalName`;
  - a CNPG `Cluster` with `backup`, `externalClusters`, `managed`, `plugins`, or a `bootstrap` other than `initdb`.

  One bad fixture each.
- **M9. Tighter R5 and project checks** (general SF8) [DEPLOY].
  - Exempt only Namespace `shop` and EnvoyProxy `shop-proxy`. Any other Namespace or EnvoyProxy in the render fails.
  - `project.yaml` fails on `*` in any `group` or `kind`. It must have `clusterResourceWhitelist: []`, exactly one destination (`https://kubernetes.default.svc`, namespace `shop`), and `sourceRepos` equal to `https://github.com/alui07/shop.git`.
  - The guard reads the project and application files from `GITOPS_TRUST_DIR` (default: `deploy/gitops` of the checkout that runs the guard). Fixtures override it. `gitops-verify` never sets it.
  - The YAML shape the awk parses is fixed in `contract.md`.
- **M10. migration-lint rules** (D82; general SF6; security S7) [MIGRATION].
  - **Scope.** Every file under `services/api/src/main/resources/db/`, recursively.
  - **Fail outright:**
    - a `V*`, `U*` or `B*` file outside `db/migration/` (including `db/seed/`);
    - a Java file under `services/api/src/main/java` that extends `BaseJavaMigration` or implements `JavaMigration`;
    - a diff from the base that changes a `spring.flyway.locations` line in `services/api/src/main/resources/application*.yaml`.
  - **Base files.** Base `V*` files must stay byte-identical, subdirectories included.
  - **New files.** Versions are compared as integers (V10 > V9).
  - **Contract rules.** Matched case-insensitively on each new file, with whitespace (newlines included) folded to one space, after removing only whole-line `--` comments and `/* */` blocks outside single quotes:
    - `\bDROP\s+(TABLE|COLUMN|SCHEMA|INDEX|CONSTRAINT|VIEW|TYPE)\b`;
    - `\bRENAME\b`;
    - `\bSET\s+NOT\s+NULL\b`;
    - `\bALTER\s+(COLUMN\s+)?\S+\s+(SET\s+DATA\s+)?TYPE\b`;
    - `\bADD\s+(COLUMN\s+)?` followed by a column definition containing `NOT NULL` and no `DEFAULT` before the next `,` or `;` at nesting depth 0.

    A match needs the `-- contract: expanded in V<m>` line. `DROP NOT NULL` and `DROP DEFAULT` do not match.
  - **Tests.** One case per rule and form, plus: a subdirectory file, V9 to V10 ordering, a `db/seed/V11__x.sql`, a Java migration class, a `locations` edit, a multi-line `ALTER`, and `SELECT '--'; DROP TABLE orders;`.
  - Residual: `DO $$ … EXECUTE` concatenation evades the lint. It guards against mistakes, not malice.
- **M11. UI and RBAC checks before merge go through port-forward** (general SF1; security N6) [GITOPS].
  - Before the merge, GITOPS verifies anonymous read, write refusal (sync, delete and logs each refused) and Secret redaction (anonymous `GET /api/v1/applications/shop/resource?kind=Secret…` on a CNPG child Secret returns redacted data) through `kubectl port-forward svc/argocd-server` in `k8s-tools`.
  - The NetworkPolicy check covers Envoy to `argocd-server:8080` from a pod labelled like the Envoy pods.
  - The route itself (M4 probes, `http://argocd.localhost:8088`) moves to the post-merge demo.
- **M12. Honest timings and `gitops-status`** (general SF2; security N3) [GITOPS, DOCS].
  - Goal and docs: "`Synced` to the new revision within about 60 s; rollout complete within about 5 min".
  - `gitops-status` prints the sync status, health and `status.sync.revision`. It compares `status.summary.images` with each shop Deployment's `spec.template` images and requires `rollout status` complete. When the local `origin/main` differs from the synced revision, it prints a note instead of failing.
  - The demo waits up to 5 min.
- **M13. kubeconform list** (general SF7) [SUPPLY]. `k8s-lint` names `deploy/gitops/{project,application,network-policies,argocd-route}.yaml` explicitly. It never globs over the Helm values files (`deploy/gitops/argocd-values.yaml`, `deploy/admission/values.yaml`).
- **M14. A zero base commit fails** (general SF9) [SUPPLY]. Remove the `resolve-digests.sh:63-64` skip: a zero or malformed base `source-commit` fails, with a `supply-chain-test` case.
- **M15. Argo CD image bumped by hand** (D74; general SF10; security S9) [CI, DOCS].
  - `renovate.json` disables `quay.io/argoproj/argocd`, all update types, with a comment pointing to `tests/manual/README.md`. The chart stays on Renovate, grouped with the Redis image as "gitops platform".
  - Manual step: on a chart bump, set `ARGOCD_IMAGE` to the chart's `appVersion` tag and digest, then run `make cluster-up gitops-up gitops-status`.
  - `deploy/versions.mk` gets a comment that chart and image are bumped together by hand.
- **M16. Exclusivity checks** (general N2; security S8) [GITOPS defines, SUPPLY wires].
  - One macro, `argo_refuse`, in `make/gitops.mk`. It detects Argo CD with `kubectl get crd applications.argoproj.io --ignore-not-found -o name`: empty means none, and any error fails closed. If the CRD exists, an Application in any namespace refuses with "run make gitops-down first". So does a `managedFields` manager `argocd-controller` on `deploy/api` in `shop`.
  - It runs from a prerequisite target, `argo-check`, that `deploy` reaches before `build`, and from `deploy-gitops`.
  - `gitops-down` deletes the Application with `--timeout=300s`. On timeout it prints the recovery path (`make cluster-down cluster-up`) and never strips finalizers.
- **M17. Mode selection fails closed** (general N3) [CI]. An error in the A28 mode step fails the job. It does not fall back to `local`.
- **M18. Pins and memory sums** (general N4; security N4) [GITOPS].
  - `helm_release`'s `$(6)` gets one argument holding all of a release's pins: `"$(ARGOCD_IMAGE) $(ARGOCD_REDIS_IMAGE)"` for Argo CD, and the image pin for policy-controller.
  - `make/memory-requests.awk` sums containers' requests of pods not in phase `Succeeded`, with init containers excluded.
- **M19. Retry and refresh** (general N5) [GITOPS]. `retry.limit: 10` with `backoff {duration: 10s, factor: 2, maxDuration: 3m}`. `gitops-sync` runs `kubectl annotate --overwrite application/shop argocd.argoproj.io/refresh=normal`.
- **M20. The trust configuration comes from a clean tree** (general N6; security N3) [GITOPS]. `gitops-up` refuses when `git status --porcelain` shows changes in `deploy/gitops/`, `deploy/k8s/base/namespace.yaml` or `deploy/k8s/components/kind/envoy-proxy.yaml`. It warns, without failing, when those paths differ from `origin/main`, which is expected before 6b merges. Docs: re-run `gitops-up` after these files change on `main`.
- **M21. Limits** (general N7) [GITOPS]. Memory limits: controller 512Mi, repo-server 256Mi, server 128Mi, Redis 64Mi. A30 exclusivity stays the main control.
- **M22. No submodules** (security N2) [GITOPS, CI]. `configs.params."reposerver.enable.git.submodule": "false"`. `gitops-verify` (`ci.yaml`, beside the symlink check) rejects git mode `160000` in the extracted tree.
- **M23. Risk 2 fallback removed** (general N9). The challenger proved `$patch: delete` with Argo's kustomize (`build/reports/slice-6b/challenge/`). Do not use the `resource.exclusions` fallback.
- **M24. Render parity at integration** (security N1). Diff Argo's `GET /api/v1/applications/shop/manifests` (via port-forward) against `kubectl kustomize deploy/k8s/overlays/gitops`, minus the Namespace and EnvoyProxy. Record both kustomize versions (v5.8.3 in Argo, v5.8.1 in `KUBECTL_IMAGE`) in ADR 0014.
- **M25. Line references** (general N1; security N7). `obs-memory` is at `make/obs.mk:50-58` and `obs-up` at `:30`.
- **M26. Integration note** (security N7). Before 6b merges, `make gitops-down` deletes both CNPG Clusters, because `main`'s overlay lacks A25. That is expected on a scratch cluster.
- **M27. First-run follow-ups.**
  - (d1) step 6 is done (commit `2c79ec9`).
  - (d3) `publish` took 5 min 59 s (run 46205077734) and 5 min 29 s (run 46244181867) against `timeout-minutes: 60`, so no change. `bump-digests` took 2 min 7 s and 2 min 26 s against 20.
  - D81 has another reason: without "up to date", two PRs that each add `V11__…` pass the lint and break Flyway on `main`.
- **M28. Residuals** [DOCS]. The threat model records security residuals 1 to 7 (rollback to an old signed digest, third-party bumps by review, admission outage denies new pods, controller cluster-admin, repo-server egress, migration-lint is self-run, anonymous read on loopback with WSL2 forwarding).
- **M29. Work split changes.**
  - DEPLOY owns M1, M2, M8 and M9.
  - GITOPS owns M3, M4, M6 (the pin), M11, M12 and M16 (the macro), plus M18 to M22 (the `params` key).
  - SUPPLY owns M6 (`cluster-up`), M13, M14 and M16 (wiring `argo-check`).
  - ADMISSION owns M5 (the policy) and M7.
  - MIGRATION owns M10.
  - CI owns M15 (`renovate.json`), M17 and M22 (`gitops-verify`).
  - DOCS owns M5, M12, M15, M24 and M28 in the docs.
  - `build/reports/slice-6b/contract.md` holds the interface details.

### Review round 1 amendments (2026-12-01)

From `build/reports/slice-6b/review-general-1.md` (G) and `review-security-1.md` (S). All findings accepted.

- **M30. AppProject check is strict** (G1, S3) [GUARD]. `gitops-project.awk` fails on any inline value on the `sourceRepos`, `destinations` or `namespaceResourceWhitelist` key line, fails in `END` when the whitelist is empty, and accepts only `group ~ /^[a-z0-9.-]*$/` and `kind ~ /^[A-Za-z0-9]+$/` after unquoting (no glob characters). `gitops-kind-whitelist.awk` detects the first file with `FILENAME == ARGV[1]`, not `NR == FNR`. Fixtures: flow-list project, `Envoy*`, `Rol?`, `Secre[t]`.
- **M31. Helm hooks banned** (S4) [GUARD]. The render fails on any `helm.sh/` key, as for `argocd.argoproj.io`. Fixtures: `helm.sh/hook` on `Deployment/api` and on `Cluster/shop-db`.
- **M32. Application `syncPolicy` and annotations pinned** (S6) [GUARD]. `gitops-application.awk` requires `spec.syncPolicy` to equal the block in `deploy/gitops/application.yaml` and allows only the `compare-options` annotation under `metadata.annotations`.
- **M33. Trust files checked where they are applied** (S2) [CI, GITOPS]. `gitops-verify` extracts the head's `deploy/gitops/project.yaml` and `application.yaml` as data and runs the base's two awk files on them. `gitops-up` runs the same awk files on the working-tree copies before applying, and checks that `argocd-values.yaml`'s `policy.csv` and `policy.default` equal the expected anonymous read-only policy.
- **M34. M10 extended: DROP without `COLUMN`** (G2) [MIGRATION]. `ALTER TABLE … DROP` counts as contract unless followed by `NOT NULL`, `DEFAULT`, `IDENTITY` or `EXPRESSION`; `DROP IF EXISTS`, `DROP MATERIALIZED VIEW`, `DROP SEQUENCE`, `DROP FUNCTION` also match.
- **M35. Flyway configuration guarded** (S8) [MIGRATION]. migration-lint compares every `flyway` line of `application*.y*ml` with the base, and fails on any `SPRING_FLYWAY_` in `deploy/k8s` or `FlywayConfigurationCustomizer` in Java sources that is not in the base.
- **M36. Route blocks repo-server fetches over gRPC-web** (S1, G5) [GITOPS]. The 404 rule adds `PathPrefix /application.ApplicationService/GetManifests`, `/application.ApplicationService/RevisionMetadata`, `/application.ApplicationService/RevisionChartDetails` and the REST `/api/v1/applications/[^/]+/revisions/`. The M4 pre-merge port-forward check (anonymous REST and gRPC-web `GetManifests` with an arbitrary `revision`) runs on v3.6.3 and is recorded in ADR 0014; the route probe stays post-merge.
- **M37. Fail closed on kubectl errors in `gitops-up`** (G7, S7) and **exactly two CIDRs** (G8) [GITOPS].
- **M38. `gitops-status` compares per Deployment** (G10) [GITOPS]: `name<TAB>image` pairs.
- **M39. M20 escape** (G13) [GITOPS]. `override GITOPS_TRUST_PATHS`; the pre-merge escape is `GITOPS_ALLOW_DIRTY=1`, which prints a warning. Supersedes the M20 note in STATUS.
- **M40. CNPG annotation patch** (G9) [GUARD]. Strategic-merge patch, so a future base annotation is kept.
- **M41. CI hygiene** (G3, G4, G11, G12, G14) [CI]. CNPG operator image in Renovate's cluster platform group, with a note that `ARGOCD_IMAGE` must move with the chart (Q2); no `| grep -q` under pipefail in `gitops-verify`; drop the dead `ready` output; the `cluster-e2e` mode step moves to `deploy/k8s-tools/cluster-e2e-mode.sh` with `supply-chain-test` cases. [GUARD] second-Namespace fixture; fixture runner variable `GITOPS_FIXTURE_TRUST`.
- **M42. D73 bump** (S5) [GITOPS]. Chart 10.19.1 / `ARGOCD_IMAGE` v3.6.3 (gate cleared 2026-12-01T12:26Z), then criterion (e) re-run.
- **M43. Argo CD route is an allow-list** (owner decision 2026-12-01, after the M4 result) [GITOPS]. The M4 check on v3.6.3 showed the server lets `role:anon` render any revision (REST and gRPC-web `GetManifests`, `RevisionMetadata`), including fork `refs/pull/N/head`. The route therefore forwards only the UI's static assets and the read-only endpoints the UI needs, with `GET` method matches, and returns 404 for everything else (including all gRPC-web `/<package>.<Service>/` paths). Each allowed endpoint is checked to not accept a revision that makes repo-server fetch or render. UI pages that need a blocked endpoint (manifest view, revision details, diff) may show errors; this is accepted. Supersedes M36's denylist.

### Review round 2 amendments (2026-12-01)

From `review-general-2.md` (general 1 to 3, N1, N2) and `review-security-2.md` (S9, S10, S2 remainder). All accepted.

- **M44. Argo CD settings checked by rendering** (S9, general 1) [GUARD writes, GITOPS and CI call]. New `make argocd-config-check ARGOCD_VALUES=<file> ARGOCD_CONFIG_EXPECTED=<file>`: renders the pinned chart (`ARGOCD_CHART_VERSION`, the same `--set` flags as `gitops-up`) with `helm template` in a pinned container, extracts the `data` of `argocd-rbac-cm`, `argocd-cm` and `argocd-cmd-params-cm`, and compares them exactly with the expected file `deploy/gitops/argocd-config.expected.yaml`. `gitops-up` runs it before any apply (replacing the M33 sed/awk policy check). `gitops-verify` runs the base's target and the base's expected file on the head's `argocd-values.yaml`. A values change that alters these ConfigMaps therefore needs the expected file changed in an earlier PR, as for the trust files.
- **M45. Route structure checked** (S10, S2 remainder) [GUARD writes, GITOPS and CI call]. Route name segments use DNS-label patterns (`[a-z0-9]([-a-z0-9]*[a-z0-9])?`), never `[^/]+`. New `make/gitops-route.awk`: every forwarding match has `method: GET`, regex values use only that name pattern and literal segments, no `%`, the last rule is `PathPrefix /` to the `not-found` filter, one backend `argocd-server:80`; `gitops-up` and `gitops-verify` (base awk on head file) run it. The guard fails a `ClientTrafficPolicy` in the render that sets `escapedSlashesAction` other than the default or `UnescapeAndRedirect`, or `disableMergeSlashes`/`disableNormalization`-style path settings. Post-merge checklist adds encoded-path probes (`%2F`, `%2e%2e`, `//`).
- **M46. NetworkPolicies of `deploy/gitops/`** (S2 remainder): not checked by CI; code-owner review is the control (residual, threat model). `gitops-up` keeps the M37 CIDR check.
- **M47. Application flow maps** (general 2) [GUARD]. `gitops-application.awk` fails on an inline value on the `metadata.annotations` and `metadata.labels` key lines (and any other mapping key it checks). Fixture with `annotations: {argocd.argoproj.io/skip-reconcile: "true"}`.
- **M48. Stream timeout** (general 3) [GITOPS]. The two stream matches move to their own GET rule with `timeouts.request: 0s` (Gateway API `HTTPRouteTimeouts`); verified on the scratch gateway; post-merge check.
- **M49. Nits** [GITOPS] comment placement in `make/gitops.mk` (N1); [MIGRATION] `DROP IDENTITY`/`DROP EXPRESSION` exempt only after `ALTER [COLUMN] <name>`, so `ALTER TABLE t DROP identity;` is contract (N2).

### Review round 3 amendments (2026-12-01)

From `review-general-3.md` (1, 2, N3, N4) and `review-security-3.md` (S11 to S13). All accepted.

- **M50. Settings check compares against the head's expected file** (general 1; owner decision 2026-12-01; supersedes the base-expected part of M44) [GUARD, CI]. `gitops-verify` runs the base's `argocd-config-check` on the head's values against the head's `argocd-config.expected.yaml`, proving the expected file is the true render, and writes the base-to-head diff of the expected file to the job summary. The reviewed diff of the expected file is the control (code-owner review, as for the trust files). One PR per change; `argocd-config-update` regenerates the file.
- **M51. No templates in the values** (S11) [GUARD]. `argocd-config-check` fails when `argocd-values.yaml` contains `{{` (so nothing in the render depends on cluster state through `tpl`/`lookup`). Fixture: the `lookup`-guarded `extraObjects` binding.
- **M52. Per-object hashes** (S13) [GUARD]. The expected file lists each rendered object as `kind/namespace/name sha256`, plus the three ConfigMaps' data, so the review diff shows which object changed. `argocd-config-update` also prints a full `diff -u` of the old and new render when an old render is available locally (best effort).
- **M53. Chart pinned by digest and installed from the checked file** (S13, general N4) [GUARD, GITOPS]. `ARGOCD_CHART_SHA256` in `deploy/versions.mk`; one target downloads `argo-cd-$(ARGOCD_CHART_VERSION).tgz` to the cache and verifies the digest; both `argocd-config-check` and `gitops-up`'s install use that file. Renovate chart PRs (and hand bumps) also update the digest.
- **M54. Route endpoints pinned in the base tooling** (S12, general 2) [GUARD]. `gitops-route.awk` holds the exact allowed list of (method, match type, path) and fails on anything else; adding an endpoint needs an earlier PR that changes the awk.
- **M55. Nits** (general N3, N4) [CI] Renovate notes: Redis image and the Helm version in `k8s-tools` also change the render hash. [GUARD] `safe_path` on `argocd-config-update`'s output; tests use `mktemp -d`.

### Review round 4 amendments (2026-12-01)

From `review-general-4.md` (1 to 3) and `review-security-4.md` (S14, S15, notes). Owner decision 2026-12-01: parse, then check. Supersedes the text-matching parts of M30, M32, M33, M45, M47, M51 and M54.

- **M56. One YAML parser for every `deploy/gitops` check** [GUARD]. A local probe chart under `make/` (no network) renders `{{ .Files.Get "in.yaml" | fromYaml | toJson }}` (per document for multi-document files; `fromYamlArray` or a split that fails closed) with `helm template` in `k8s-tools`, giving JSON that `jq` checks. A file that does not parse, has anchors/aliases or merge keys (`<<`), or duplicate keys (check whether Helm's parser rejects them; if not, detect them) fails. All checks below run on that JSON, never on the raw text.
- **M57. Values check on parsed values** (S15, general 3) [GUARD]. On the parsed `argocd-values.yaml`: fail if any string anywhere contains `{{` or `}}`; fail on top-level keys outside an allow-list (the keys used today; `extraObjects` is not allowed); keep the raw-text `{{` grep as an extra. Fixtures: `\x7b\x7b`, `{`, folded/literal block scalars, single-quoted, and the `lookup` binding in each form.
- **M58. Route, AppProject and Application checks on parsed JSON** (S14) [GUARD]. Re-implement `gitops-route.awk`, `gitops-project.awk` and `gitops-application.awk` as jq programs with the same rules. The route's forwarding matches must be a subset of the pinned set (any order, no duplicates), so removing an endpoint works and adding one needs an earlier PR that changes the pinned set (general 2). Add a good fixture with fewer matches. Keep the old fixtures and add the ` #`-in-quotes and escape forms. The render-level guard (`gitops-guard.sh` over kustomize output) is out of scope unless the challenger shows the same bypass there.
- **M59. Bumps pass `gitops-verify`** (general 1) [GUARD, CI]. `argocd-config-check` accepts `ARGOCD_CHART_VERSION`, `ARGOCD_CHART_SHA256`, `ARGOCD_IMAGE`, `ARGOCD_REDIS_IMAGE` from the caller, each regex-checked (version `^[0-9]+\.[0-9]+\.[0-9]+$`, sha256 hex, image `repo:tag@sha256:<64 hex>` with the repository fixed to today's), downloads only from the argo-helm release URL and verifies the digest. `gitops-verify` reads those four from the head's `deploy/versions.mk` as data (grep of exact `NAME := value` lines, no make include) and passes them to the base's target. A Helm-version bump that changes the render needs an owner override; documented residual.
- **M60. Re-hash before install** (security note) [GITOPS]. `gitops-up` verifies the tgz digest again immediately before `helm upgrade` in the same shell command.
- **M61. Docs** [DOCS] for M56 to M60, including the bump flow.
- **M62. Challenge of M56 to M61** (`build/reports/slice-6b/challenge-m56.md`, findings 1 to 12, all accepted; overrides M56 to M60 where they differ).
  - Values are parsed with Helm's own loader: a local probe chart renders `{{ toJson .Values }}` with `-f <values>` (all documents merged, as the install does). The `{{`/`}}` scan covers mapping keys and strings at every depth (jq `paths` and `.. | strings`). The top-level allow-list stays but is not relied on for `tpl`.
  - Kubernetes-style files (route, project, application): every file is split into documents by a probe chart; any line starting with `---`, `...` or `%` other than exactly `---` fails; `fromYaml`'s `Error` key fails; output is a `v1 List`; jq asserts the exact set of objects. `kubectl kustomize` (rejects duplicate keys) cross-checks the object count. No anchor or merge-key text heuristics.
  - `gitops-up` applies what was checked: `kubectl apply -f` the checked List JSON and `helm upgrade -f` the parsed values JSON; the tgz re-hash runs inside the same `docker run … sh -c` as `helm upgrade`. `helm template` and install pin `--kube-version` to the kind node's version; the chart's metrics/ServiceMonitor/PrometheusRule toggles are forbidden in the values.
  - Route subset rule pins rule kind, exact key sets, explicit `path` and `method` on every forwarding match (Gateway API defaults a missing `path` to `PathPrefix /` and a missing `method` to any); empty or missing `matches` fails. The project check keeps emitting `whitelist.tsv` in today's format for `gitops-guard.sh`; `k8s-gitops-guard` depends on `k8s-tools`.
  - Pins from the head (`gitops-verify`): exactly one `NAME := value` line per pin, checked with bash regexes before any `make` call (no make expansion of head data); tags match `[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}`; image tag-to-digest resolved against the registry (`docker buildx imagetools inspect`) and must equal the pinned digest; a chart or image version lower than the base's fails (rollback of Argo CD itself needs an owner override, documented); the base-to-head values of the four pins go to the job summary.
  - The render-level guard stays as is: it reads kyaml-normalised kustomize output, strips no comments, and remote or Helm entries fail its `--network none` render.
  - Docs: changing a checked file's allowed shape takes two PRs (tooling first, accepting both the current and the intended file); the raw `{{` grep also blocks literal `{{` in config such as notification templates.

### Review round 5 amendments (2026-12-01)

- **M63.** (general 5 finding 1) [CI] `gitops-verify` resolves an image tag to its digest only for pins whose head value differs from the base's, so an upstream re-push of an unchanged tag cannot fail every PR. (general N1) [DOCS] Helm bumps in `k8s-tools` that change the render need an owner override; remove Helm from the one-PR list. (security S16) [GUARD] jq string checks anchor with `\A…\z` (or reject `\n`), with a fixture for a whitelist kind ending in a newline.
