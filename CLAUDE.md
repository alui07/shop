# CLAUDE.md

Repo rules for Claude and every agent it starts. They add to the owner's global instructions; where the two differ, this file wins for this repo.

## Start here

1. Read `docs/plans/STATUS.md`. It is the resume point: find the slice in progress and continue from the first row of its table that is not done.
2. Read `docs/plans/master-plan.md` and the current `slice-N-brief.md`. A brief's "Amendments" section overrides its body.
3. `docs/plans/` is the source of truth for plans. Edit it there, never in `~/.claude/plans/`.

Update `STATUS.md` at every step change (brief written, challenge done, implementation finished, review round, owner commit). Do not batch updates to the end of a slice. A decision that changes during implementation goes in the brief's amendments and in the slice's "Changes to the brief" list in `STATUS.md`.

## Process per slice

Each slice runs through the global `agent-workflow` skill and ends with `git-handoff`. This repo sets these parameters:

- **Brief:** `docs/plans/slice-N-brief.md`.
- **Second challenger and reviewer:** only on the high-risk slices, 3 (auth, sessions, CSRF, roles), 4 (checkout, stock reservation, idempotency, payment webhooks), 6 (supply chain, signing, GitOps), 7 (public server and overlay) and 8 (demo sign-in).
  - The challenger's lens is threat model and trust boundaries, authorisation design, replay and concurrency, secrets handling, and what breaks or leaks when a dependency fails.
  - The reviewer's lens is security only: authentication and sessions, authorisation on every endpoint, input abuse, concurrency and replay, secrets, and what an attacker can reach.
- **Implementer split:** api, web, deploy, e2e, docs.
- **Integration:**
  - always `make ci`
  - `make cluster-up deploy cluster-e2e` whenever app, deploy or e2e code changes (CI runs it on every PR)
  - `make dev` where the slice changes the dev stack
- **Records:** each review round's findings and resolutions go in `STATUS.md`.

Why the second challenger and reviewer only on these slices (decided 2026-11-17; 7 and 8 added 2026-12-23 because they face the public internet): agents with the same brief and lens mostly duplicate each other, while in slices 0 and 1 two reviewers with different focus each found real defects the other missed. A second agent earns its cost only with a different angle, on slices where a missed flaw is expensive.

## Rules for every agent prompt

Copy these into every agent prompt, after the base rules in `agent-workflow`. Agents don't see this file otherwise.

- Run every tool through the `Makefile`.
- If Docker fails with a permission error, the shell lacks the `docker` group: prefix with `sg docker -c "..."`.
- Coverage gates are 100%: line and branch for the API; lines, branches, functions and statements for the web app. The only approved exclusions are `apps/web/src/routeTree.gen.ts` and `apps/web/src/components/ui/**`. Do not add an exclusion, ignore comment or lower threshold; stop and ask the owner.
- pnpm enforces a 7-day release-age gate (`minimumReleaseAge` in each `pnpm-workspace.yaml`); pick versions at least 7 days old rather than disabling it.
- Every image and tool version is pinned in `deploy/versions.mk` (mostly updated by Renovate). Add new pins there. Some pins are bumped by hand together, such as the `kindest/node` digest and the schema refs; read the comments in the file before changing one.
- Never hand-edit generated files: `services/api/openapi/openapi.json`, `apps/web/src/api/schema.d.ts`, `apps/web/src/routeTree.gen.ts`. Run `make generate` after changing the API contract or routes; `make lint` fails when the client or route tree is stale; `make test` fails when `openapi.json` is stale.
- Reports go under `build/`.
- The dev Postgres password in compose is local-only and the only secret that may be committed.

## Commands

| Need | Command |
|---|---|
| Dev stack (http://localhost:5173) | `make dev`, `make logs`, `make down` |
| The PR workflow's main job | `make ci` (`lint test build scan e2e`); a second job runs `make cluster-up deploy cluster-e2e` |
| One part | `make lint`, `make test`, `make build`, `make scan`, `make e2e E2E_ARGS=specs/catalog.spec.ts` |
| Format | `make fmt` |
| Regenerate contract, client, route tree | `make generate` |
| kind cluster (http://localhost:8088) | `make cluster-up deploy`, `make cluster-e2e`, `make cluster-down` |
| kubectl | `make kubectl ARGS="-n shop get pods"` |

`make help` lists every target. `tests/README.md` maps the test kinds; `tests/manual/README.md` holds checks done by hand.

## Known traps

Check official docs rather than memory: Spring Boot 4, Java 25, Vite 8, pnpm 12, TypeScript 7, ESLint 10, Vitest 5 and kubelet 1.36 are newer than most training data.

- Jackson 3 packages are `tools.jackson.*`. Use `RestClient`, never `RestTemplate`.
- Testcontainers 2 renamed artifacts and packages (`org.testcontainers:testcontainers-postgresql`, `org.testcontainers.postgresql.PostgreSQLContainer`).
- No Bitnami images or charts.
- Vite 8: check each Vite plugin supports it before adding or bumping one.
- `typescript` is aliased to TypeScript 6 for `typescript-eslint`; `tsc` comes from the `typescript7` alias.
- pnpm 12 reads `pnpm_config_*` environment variables, not `npm_config_*`.
- The Vite dev server does not enforce the CSP; only the built web image does, so CSP issues surface in `make e2e`.
- The local kind node runs on cgroup v1 with `failCgroupV1: false`; CI is cgroup v2.
- The local Docker layer cache keeps old `RUN apk upgrade` layers, so a local image scan can report CVEs CI does not. Rebuild that image with `docker build --no-cache` (same build args as the Makefile) before treating a scan failure as real.
- Calico is pinned by hand in `deploy/kind/calico/kustomization.yaml` (manifest commit, `newTag` and `digest` of `node`, `cni` and `kube-controllers`); Renovate is off for it. To bump: pick a release at least 7 days old, take the tag's commit SHA and the three manifest-list digests from quay.io, change all of them together, run `make calico-pins-check`, then `make cluster-down cluster-up deploy cluster-e2e` (a fresh cluster, which the owner approves; `cluster-pins-check` proves every Calico container runs by digest).
- `make ci` stops at the first failing target; use `make -k ci` to see every failure (for example both image scans and e2e).
- Argo CD (slice 6b): `gitops-up` refuses over a `make deploy` stack, so it needs a fresh cluster (`make cluster-down cluster-up`, which the permission classifier asks the owner to approve). Before 6b merges it needs `GITOPS_ALLOW_DIRTY=1`. Any change to `deploy/gitops/argocd-values.yaml` or the Argo CD chart, image or Redis pins needs `make argocd-config-update` and a reviewed diff of `deploy/gitops/argocd-config.expected.yaml`; a chart bump also needs `ARGOCD_CHART_SHA256` by hand (Renovate cannot update it).
- Checks on `deploy/gitops` files, the gitops overlay, every kustomization in the staged tree, and the kustomize renders behind the gitops, loadtest and rate-limit guards must run on parsed YAML (the Helm probe charts under `make/` and jq), never on the raw text: reviewers bypassed every text check with quoting, comments, escapes or extra documents. The text checks left, all in `make/gitops-yaml-tools.sh`, `make/gitops-guard.sh` or the shared parse helpers in `make/yaml-lib.sh`, exist so the text readers of `deploy/k8s-tools/overlay-lib.sh` and the parsed reading agree: the overlay's `# source-commit` and `# rollback-to` comment markers and the `# bootstrap` marker, the `---` line check, the count of block-style `images:` lines, the rule that every top-level overlay line is a comment, indented, or a plain lower-camel key (then the duplicate-key scan), the text-versus-parsed digest comparison, the `{{` check on Argo CD values, the `---` line check on kustomizations, the Valkey and Mailpit repository check against the base `versions.mk`, and the extra-file and `.argocd-source*` checks in the overlay folder. Add no other text check.

## Where decisions live

- `docs/adr/`: why things are built this way. Add or update an ADR when a slice makes a major decision.
- `README.md`: targets, layout and known limits. Keep it in step with the code.
