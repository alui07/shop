# Status and resume notes

`docs/plans/` is the source of truth for plans: `master-plan.md` (build order, slices 0 to 6; supersedes `~/.claude/plans/splendid-noodling-dewdrop.md`), `slice-N-brief.md` and fix/chore briefs (with challenge amendments), and this file, updated at every step change.

**Archive.** Slices 0 to 5c and the fixes before slice 6 (all merged) are in `STATUS-archive.md`. This file holds slice 6 onward. The resume point is the last section whose table is not all done.

## Process per slice

All agents are Opus except the Sonnet implementers: (1) brief, with versions checked against registries and docs; (2) a fresh challenger, plus a security and failure-mode challenger on slices 3, 4 and 6, with accepted findings appended as amendments; (3) Sonnet implementers in parallel on non-overlapping files; (4) orchestrator runs `make ci` and `make dev`; (5) a fresh reviewer until it approves, plus a security-only reviewer on 3, 4 and 6, and both must approve; (6) findings and resolutions reported here. The owner runs all git commands.

Environment: Docker needs the `docker` group (else `sg docker -c "..."`). Nothing is installed on the host; every tool runs in a container through the Makefile.

Run results quoted below use these shorthands. **ci green** means API 703 tests, web 100% coverage (488 tests until the Oxlint fixes, 501 after), all scans passing and compose e2e 105 passed, 1 skipped. **cluster green** means `cluster-e2e` 105 passed, 1 skipped, with NetworkPolicy 27/27 and the PDB, metrics and limits checks ok. Guard fixture counts appear as `guard Ng/Mb` (good/bad).

## Slice 6: supply chain, signing, GitOps, cloud guide (brief `slice-6-brief.md`; branches `slice-6a-supply-chain`, `slice-6b-gitops`, `slice-6c-cloud` per D55)

Started 2026-11-27 after PR #14. High-risk: two challengers and two reviewers. The repo `alui07/shop` is public (checked 2026-11-27).

Carried in:
- R15/A20: gate HIGH on the Keycloak scan.
- R55 `obs` NetworkPolicies and R59 cloud-overlay lint guard (cloud overlay).
- Calico, Envoy Gateway and CNPG pinned by digest (slice 2 note).
- Playwright trace hygiene in CI artifacts (5b security round 2).
- Optional Envoy `--file-flush-interval-msec 1000` (PR #13).
- API shutdown budget vs `terminationGracePeriodSeconds` (A26).

| Step | State |
|---|---|
| Branch | 6a is `slice-6a-supply-chain` (if `slice-6-supply-chain-gitops` exists: `git branch -m slice-6a-supply-chain`) |
| Brief | done 2026-11-27 (182 lines). Contents: `publish` job on push to `main` (rebuild, rescan, push to GHCR `sha-<commit>`, digests only); actions/attest provenance and Syft SPDX SBOM; keyless `cosign sign`; digest PR by a GitHub App into a new `overlays/gitops`; `gitops-verify` on every PR; optional Argo CD (`make gitops-up`); optional sigstore policy-controller on `shop`; cloud overlay render-and-lint only; carry-ins. D55 to D72 proposed. Risks: spike S1 (cosign 3.1.4 reading actions/attest bundles), spike S2 (policy-controller v0.15.1 with cosign 3 signatures), publish path testable only on `main`, rebuilt images not byte-identical to the tested ones, Argo CD memory |
| Owner decisions | 2026-11-27: D55 to D72 as recommended. Q1: no Trivy attestation. Q2: `gitops-verify` stays required and passes while the one-time `# bootstrap` marker is present (7.2). Q3: `verify-images` checks that the provenance commit is on `main`'s history. Q4: anonymous read-only Argo CD UI (R56 precedent) |
| Design challenge | 2026-11-27. **Security** (`build/reports/slice-6-security-challenge.md`), 3 blockers: CS6-1 `gitops-verify` runs the PR's own tooling; CS6-2 re-adding `# bootstrap` skips verification; CS6-3 branch-protection gaps (bot merge after force-push, App approval counting, owner self-approval). 10 should-fix: CS6-4 App key exposed to `make` and third-party images; CS6-5 weak Q3 check (same-commit and descendant checks); CS6-6 AppProject escape via Namespace labels and EnvoyProxy; CS6-7 `no-match-policy: allow`; CS6-8 prune deletes CNPG clusters; CS6-9 test the published bytes; CS6-10 traces in HTML report data; CS6-11 publish job hygiene; CS6-12 incomplete obs flows; CS6-13 structural guards. Also 6 nits and 12 residuals. **General** (`slice-6-challenge.md`), 3 blockers: C6-1 `--type spdxjson` never matches `https://spdx.dev/Document/v2.3`; C6-2 dry-run registry unreachable from the host daemon; C6-3 policy-controller cannot verify cosign 3 bundle signatures, so verify the provenance attestation instead. 16 should-fix: C6-4 cancelled code push skipped behind a digest merge; C6-5 cosign uid vs Docker config; C6-7 Q3 via the provenance commit and `--certificate-github-workflow-sha`; C6-8 private packages on the first run; C6-9 `migration-lint` needs history; C6-10 ruleset with admin PR-only bypass; C6-11 Argo chart keys; C6-12 AppProject list, `Delete=false`, namespace order; C6-13 Renovate on new digest lines; C6-14 cloud LB vs client IP; C6-15 refuse `deploy OVERLAY=gitops/cloud`; C6-17 caches, CI timeout, dry run at integration; C6-18 work-split overlaps; C6-19 `supply-chain-test` in lint (C6-6 = CS6-2, C6-16 = CS6-10). Also 6 nits. Owner accepted all; C6-14 as an L4 pass-through load balancer |
| Amendments | 2026-11-27: A0 (overlay file contract) to A32, plus the amended 6a work split |
| 6a implementation | 2026-11-27, reports `build/reports/slice-6a/{ci,supply,deploy,docs}.md`, interface `contract.md`. Paused at the owner's request for the 3:50 usage reset and resumed the same day. **DOCS:** ADR 0014 (6b placeholders), ADR 0001 and 0005 notes, threat model G1 to G12 and R78 to R89, README, tests README, manual checklist (A14 rulesets, App, first run); every `TODO(verify)` reconciled after integration, leaving one intended TODO(6b); GitHub UI labels checked against docs.github.com (Settings, Rulesets). **CI:** `publish`, `bump-digests`, `open-digest-pr`, `gitops-verify`, `publish-dry-run` in `ci`; A16 uploads, traces off in CI, CODEOWNERS; Renovate off for shop images and Calico; action SHAs confirmed (A13); adds `actions/download-artifact` v8.0.2; `ci` timeout stays 45 min until measured. **SUPPLY:** pins `COSIGN_IMAGE`, `SYFT_IMAGE`, `REGISTRY_IMAGE`, `GIT_APK_VERSION`, `JQ_APK_VERSION`; `k8s-tools` gains git and jq; `make/supply-chain.mk` with 8 targets and scripts in `deploy/k8s-tools/`; `publish-dry-run` green twice (the second bump is a no-op); `supply-chain-test` 54. Finding: cosign 3.1.4 `verify --key` passes on an attestation-only image, so `check-signature-output.sh` requires a real signature. Deviations: bump runs in `k8s-tools` (needs git); the `sha-` tag is not compared with the certificate (`--certificate-github-workflow-sha` = `source-commit` is the binding); `OVERLAY_FILE` is repo-relative; overlay mode always checks `origin/main`, with descent only given a base overlay. Keycloak ignore: CVE-2026-102554 (guava 33.6.0-jre in Keycloak 26.8.2, expires 2027-02-20). **DEPLOY:** `components/kind` split (renders of `local`, `obs`, `loadtest*` byte-identical); `overlays/gitops` in A0 bootstrap state; `make/gitops-guard.mk` (+ `.sh`, two awk), guard 3g/38b; Keycloak users JSON moved to `components/kind/keycloak/` (compose mounts edited); the guard stages a copy under `build/gitops-guard/<dir>/k8s`; the guard image allow-list is fixed (new base images need a guard update); stale Mailpit comment in `deploy/kind/cluster.yaml` (6c) |
| 6a integration | `build/reports/slice-6a/integ/`. `make generate` no diff; ci green; `publish-dry-run` green; cluster green (the cluster was reused because the permission classifier refused a `cluster-down`); guard 3g/38b. Guava exposure check at the owner's request (`keycloak-guava-exposure.md`): not reachable (ProtoStream caches, `KC_CACHE=local`, default-deny policies, remaining `ObjectInputStream` sinks read server-written or DB data; keycloak#54855 `status/not-vulnerable`; the next 26.8.x Quarkus still pins guava 33.6.0). Entry statement, R15 (D66) and ADR 0014 updated |
| 6a review | six rounds, below. Both reviewers approved in round 6 |
| Owner commits, PR | PR #15 merged 2026-11-28 (`60487b3`) |
| First real publish run | below |

### 6a review rounds (reports `build/reports/slice-6a/{review,security-review}-rN.md`, fixes `fix-rN/`, integration `integ-rN/`)

- **Round 1:**
  - Reviewer, CHANGES REQUESTED. Blocker R1: `gitops-verify` checks only the `images:` digests, so an overlay patch, base or component edit can swap in an unverified shop digest. Should-fix: R2 the stale re-run check compares against the overlay at `GITHUB_SHA`, not `main`'s; R3 traces are off locally too, because `CI=true` is set in the e2e compose file and the Makefile. Nits: R4 the trace check cannot stop the upload; R5 scheme-less kustomize remotes; R6 `publish-needed` lacks `--no-renames`; R7 Calico Renovate rule (6c); R8 deploy refused only after build, `deploy-apply` unguarded; R9 any CNPG digest accepted, gawk-only `gensub`; R10 the dry run re-implements verify; R11 `ci.yaml` at 499 lines vs an identity pinned to `ci.yaml`; R12 trailing blank lines.
  - Security, CHANGES REQUESTED. S1 = R1 (inline patches or base edits; any shop or CNPG digest accepted). Should-fix: S2 `on: pull_request` runs the PR's own `ci.yaml`, so code-owner review is the real control and the App must never get Workflows permission; S3 the second ruleset needs Restrict creations and deletions; S4 = R5. Nits: S5 = R2; S6 head overlay vs merge result (fails safe); S7 guard `..` reaches `rm -rf`, missing mount creates a root-owned dir, `GHCR_REPO` override; S8 HTML report step titles may hold `fill()` values. Verified sound: token scopes, injection, App key isolation, artifact hash, caches, identity flags, attestation-only rejection, descent and bootstrap logic, A7, action SHAs.
  - All accepted except S1's head-equals-base rule, which would block legitimate overlay changes.
  - Fix round 1:
    - FIX-CI: reusable `supply-chain.yaml` (234 lines; `ci.yaml` 298), identity `…/supply-chain.yaml@refs/heads/main` (SAN = `job_workflow_ref` per the Fulcio `oidc.md`), environment on the called job, bump from `origin/main`, head tree extracted for `gitops-verify`, traces keyed on `GITHUB_ACTIONS`, the trace check gates uploads, Calico rule reverted, zizmor inline ignore on the local `uses:`, `open-digest-pr` checks out `main`, HTML report no longer uploaded (S8).
    - FIX-GUARD: `GITOPS_K8S_DIR` render with `--network none`; symlinks rejected; rendered shop images must equal the overlay's three digests; key allow-list; local relative paths only; POSIX awk; unsafe dirs rejected before `rm -rf`.
    - Orchestrator decision: third-party pins (Valkey, Mailpit, CNPG) are checked for consistency within the tree under review (`GITOPS_VERSIONS_FILE`, CNPG `imageName` from that tree's base), so Renovate bumps pass. Fixtures good-third-party-bump and bad-third-party-versions-disagree; `gitops-verify` passes `deploy/versions.mk`; guard 4g/48b.
    - FIX-SUPPLY: stale-bump and rename cases (`supply-chain-test` 58); `deploy-overlay-check` gates `deploy` and `deploy-apply`; key modes for verify and sign used by the dry run; `SIGNER_IDENTITY` → `supply-chain.yaml`; path checks; `GHCR_REPO` fixed.
    - FIX-DOCS: identity, first-run `cosign verify` step 4b, G1/G2/G7/R78/R81, new R90 (third-party images checked for consistency only), S3, R12.
  - Integration round 2 green.
- **Round 2:**
  - Reviewer, CHANGES REQUESTED. Blocker R2-1: images are checked against an allow-list, not per workload (Mailpit could run as the api, or a PR-chosen image could be named in its own `versions.mk`; reproduced). Should-fix N2: amendments for the fix-round decisions, and record that the repository claim check matters (a public reusable workflow can be called from another repo with the same SAN). Nits: N1 `VERIFY_KEY`/`SIGN_KEY` from the environment switch to key mode; N3 the guard keeps reading after a symlink.
  - Security, CHANGES REQUESTED. N1 symlinks in the head redirect `gitops-verify` to the base checkout (reproduced); N2 the `github.repository` condition and `--certificate-github-workflow-repository` are load-bearing, and 6b admission must bind repository and ref; nit N3 the remote check skips `generators`, `transformers`, `validators`, `helmCharts`.
  - Amendments A33 to A42.
  - Fix round 2:
    - GUARD (R2-1, A35 guard part, A38, N3): `make/gitops-rendered-images.awk` binds every image to its workload and container; every shop digest required; third-party repository names come from `GITOPS_BASE_VERSIONS_FILE`; symlinks rejected before staging; the remote rule covers all list keys; Helm chart inflation rejected; guard 4g/57b.
    - SUPPLY-CI (A35 CI part, A33 comments, N1): mode-120000 entries rejected before extraction; `require_repo_file` refuses symlinks; `env -u VERIFY_KEY -u SIGN_KEY`; load-bearing comments; `supply-chain-test` 63.
    - DOCS: new R91 (head vs merge) and R92 (public reusable workflow, shared SAN).
  - Integration round 3 green.
- **Round 3:**
  - Reviewer, CHANGES REQUESTED. S1 image volumes and CNPG `extensions[].image.reference` pass the binding; S2 no fixtures for the unexpected-workload and CNPG-not-in-base checks; nits N1 to N4 (ADR `..` wording, CNPG wording, a 404 compare link, bootstrap follow-up).
  - Security, CHANGES REQUESTED. Blocker B1: only scalar `image:`/`imageName:` are bound, so an image volume or EnvoyProxy `imageRepository` passes (reproduced; kind admits the pod under PSA restricted). S-1 the App can still create or move tags.
  - Amendments A43 to A46.
  - Fix round 3: any non-scalar `image:` and any other `image`/`reference` key fails; 11 fixtures; tag ruleset in the manual.
  - Integration round 4: `scan-fs` caught two new fixtures without a securityContext (fixed); guard 4g/68b. Paused at the owner's request, resumed 2026-11-28 (Docker Desktop had been down); ci green.
- **Round 4:**
  - Reviewer, CHANGES REQUESTED. S1 `SKIP_BOOTSTRAP` from the environment skips verification (reproduced; not reachable from a PR; breaks A42). Nits: N1 doc wording; N2 stale resume note; N3 `EnvoyExtensionPolicy` remote Wasm passes (the 6b whitelist must exclude it).
  - Security, APPROVED with findings. S-1 the Namespace label check matches text anywhere after the Namespace (decoy annotation; reproduced); nits: quoted kustomization keys and space-splitting skip the list awk (fail closed), `open-digest-pr` can revert an overlay change merged between bump and PR, App key `required: true` with an empty caller value.
  - Amendments A47 to A51.
  - Fix round 4 (GUARD A48; SUPPLY-CI A47, A49, A50; DOCS A47 to A51, R82, G3): `make/gitops-namespace-label.awk`, quoted keys, `find -exec` (guard 4g/72b); `unset SKIP_BOOTSTRAP`; `base_overlay_sha256` checked; App key `required: false` plus a non-empty check (`supply-chain-test` 65).
  - Integration round 5 green.
- **Round 5:**
  - Security, APPROVED. S-1 a custom-group `kind: Namespace` decoy still satisfies the label check (reproduced, no 6a impact); nit `"resources" :` skips the list awk (fails closed). Amendment A52.
  - Reviewer, APPROVED. N1 A50 names the environment `gitops`, not `gitops-bot` (fixed); N2 `supply-chain-test` uses a fixed directory (A53).
  - Fix round 5: label check bound to `v1`/`Namespace`/`shop`, key spacing, `mktemp -d`; guard 4g/74b; two parallel `supply-chain-test` runs green.
  - Integration round 6: ci green and dry run green (no cluster run: no app, deploy or e2e change).
- **Round 6:** both reviewers APPROVED with no findings. The security reviewer also tried quoted and flow keys, anchors, duplicate keys, `/v1`, a second Namespace, comments and multi-line labels.

### 6a brief changes

A0 to A32 came from the two challenges, A33 to A42 from review rounds 1 and 2, A43 to A46 from round 3, A47 to A51 from round 4, and A52 and A53 from round 5. Notable:
- A4: `gitops-verify` runs `main`'s tooling on the PR's overlay file only.
- A5: the bootstrap skip applies only when base is also bootstrapped and the digests are zeros.
- A6: Q3 as a one-commit binding from the certificates, plus descent or an explicit `rollback-to`.
- A7: publish is skipped based on the overlay's `source-commit`.
- A8: the App key lives only in a job that runs pinned actions.
- A14: CODEOWNERS ruleset.
- A24: Namespace and EnvoyProxy stay outside Argo.
- A26: policy-controller verifies the provenance attestation, with `no-match-policy: deny`.
- A27: the cloud overlay assumes an L4 load balancer.

The owner's handover checklist is in `tests/manual/README.md`: the tag ruleset (A44) and "Require branches to be up to date" for R91.

### First real publish run (from 2026-11-28)

- **CI run 46205077734 on `main`.** `ci`, `cluster-e2e`, `publish` and `bump-digests` were green. `make verify-images` ran keyless with the A33 identity flags and passed signature, provenance and SBOM for all three images. That resolves spike S1: cosign 3.1.4 reads the actions/attest bundles. cosign prints no `githubWorkflowSha`; `--certificate-github-workflow-sha` enforces the commit.
- **`open-digest-pr`.** It failed at first: the `gitops-bot` environment had no `GITOPS_APP_PRIVATE_KEY` and there was no `GITOPS_APP_CLIENT_ID`. The owner created the App and its secrets, and the re-run opened PR #16 (`gitops/bump-images`) with exactly the three digests, `# source-commit` and the removed `# bootstrap`. The packages already pull anonymously.
- **Rulesets** (checked through the API 2026-11-28):
  - `main`: PR with 1 approval, code owners, stale dismissal, last-push approval, checks `ci`/`cluster-e2e`/`gitops-verify`, no force push or deletion, admin bypass PR-only. Not set: "require branches to be up to date" (R91 wants it).
  - `other-branches`: all but `main` and `gitops/bump-images`, restrict create/update/delete.
  - `tags`: restrict create/update/delete.
- **PR #16 `ci` was red at `publish-dry-run`.** The shallow checkout cannot find the recorded source-commit. Fixed by "Fix: CI full history", below.
- **Checklist steps 3 to 5 (2026-11-29).** PR #16 green, with the diff as expected. A local `make verify-images` on the PR head overlay was green, with identity flags repository `alui07/shop`, ref `refs/heads/main`, trigger `push` (step 4b confirmed). The host Docker `credsStore: desktop.exe` does not run in the cosign container, so it ran with an empty `DOCKER_CONFIG` under `build/first-run/`; documented by 6b DOCS.
- **Step 6.** The owner merged PR #16 (`6cb08ac`; source-commit `d000ec4…`, no `# bootstrap`). The `main` run 46252505773 was green, with `publish` stopping at "Decide whether the images changed" and no new digest PR. The checklist is complete.
- **Deferred follow-up.** `peter-evans/create-pull-request` makes the owner (`github.actor`) the commit author, with an unsigned `github-actions[bot]` committer. Set author and committer to the App's bot identity, or use `sign-commits: true`.

## Fix: CI full history (branch `fix-ci-full-history`, done)

2026-11-28. The `ci` checkout gets `fetch-depth: 0`, so the overlay bump in `publish-dry-run` can check descent. This was a small fix: no brief and no challenge, one reviewer.
- `make workflow-lint` was clean and `make gitops-bump` passed on a copy of PR #16's overlay (`build/fix-ci-history/`). ci green.
- Review round 1 APPROVED: the root cause is confirmed (`--depth=1` on `pull/16/merge`); nothing else needs history; A29 `migration-lint` needs it anyway. Nits: the comment wording was applied; stacked PRs with an old base would fail the dry run, which the ruleset makes unlikely.
- PR #17 merged (`d000ec4`). The `main` run 46244181867 was green, and PR #16 was re-bumped (`a7c26ed`).

## Slice 6b: Argo CD, admission, rollback, migration-lint (brief `slice-6b-brief.md` over `slice-6-brief.md`, branch `slice-6b-gitops`, merged as PR #18)

Started 2026-11-29 at `6cb08ac`. Design from `slice-6-brief.md` (D62 to D64, D72, A20 to A30, A38, A39, A43, A44, A46, A48, A51), reconciled with the merged 6a code. High-risk: two challengers and two reviewers. Reports are under `build/reports/slice-6b/`.

| Step | State |
|---|---|
| Brief | 2026-11-29 (157 lines): reconciliation R1 to R19. Blocker R2/R18: `main`'s guard needs the labelled Namespace in the render, so A24's `$patch: delete` moves into the Application's `kustomize.patches`. R16: `gitops-up` over a `make deploy` stack keeps `imagePullPolicy: Never`. D73 to D83 proposed. Spikes S2 (admission, CUE policy for A39) and S3 (Argo patch, server-side diff, render parity) |
| Owner decisions | 2026-11-30. D73: hard gate (build on v3.6.2, bump to chart 10.19.1 / v3.6.3 on or after 2026-12-01 before integration); later relaxed, below. D74: Renovate off for the Argo CD image, bumped by hand with the chart. D78: keep, behind S2 with criteria a to e. D82: extended. D75 to D77, D79 to D81 and D83 as recommended |
| Design challenge | 2026-11-29 (`build/reports/slice-6b-challenge.md`, `slice-6b-security-challenge.md`). **Security:** blocker B1 Argo CD reads `.argocd-source*.yaml` in the app path, so the guard fails any file in `overlays/gitops/` other than `kustomization.yaml`. Should-fix: S1 only the `Prune=false,Delete=false` Argo annotation allowed; S2 CVE-2026-15416 (repo-server RCE) makes the `argocd` policies load-bearing, so add denied probes; S3 v3.6.3 as a hard gate, and the route 404s the webhook and repository/manifest APIs; S4 CUE on the signer-authored predicate cannot bind the repository (A39), only `gitops-verify` does; S5 pin the CNPG operator image; S6 guard Service `externalIPs`/types/`externalName` and CNPG `backup`/`externalClusters`/`managed`; S7 migration-lint bypasses (`db/seed` `V*`, Java migrations, comment stripping, `ALTER c TYPE`, multi-line); S8 `gitops-down` cascade timeout, deploy refusal on the Argo field manager; S9 `timestamp-optional` lets digest-only Argo bumps skip the age gate. Also 7 nits and 7 residuals. **General:** no blockers; R2 proven (v3.6.2's kustomize with the two `$patch: delete` patches renders 12 kinds, and without them is identical to `KUBECTL_IMAGE`'s); chart 10.18.2 keys proven. Should-fix: SF1 pre-merge UI checks via port-forward; SF2 `gitops-status` from Argo `status.summary.images` and the synced revision; SF3 = S5; SF4 the S2 denial must match the policy message; SF5 S2 criterion for admission with server-side diff and CNPG pods; SF6 migration-lint `SET DATA TYPE`, `ADD COLUMN … NOT NULL` without default, recurse, numeric versions; SF7 kubeconform skips the values file; SF8 forbid `*` and an empty `clusterResourceWhitelist`; SF9 `resolve-digests.sh:63-64` zero-base descent skip joins bootstrap removal; SF10 = S9. Also 9 nits and 5 interface gaps |
| Amendments | 2026-11-30: M1 to M29 (brief 281 lines); `contract.md` (guard failure texts, project/application shape, `GITOPS_TRUST_DIR`). First-run (d3): `publish` took 5m29s to 5m59s against a 60 min timeout, so no change |
| Implementation | 2026-11-30, phase 1 in parallel (GITOPS, DEPLOY, SUPPLY, MIGRATION, CI), phase 2 ADMISSION then DOCS. **CI:** Renovate depNames match the pins. **MIGRATION:** 63 cases. **DEPLOY:** guard 3g/128b (8 to 10 min, later 1m16s). **SUPPLY:** `supply-chain-test` 64, `argo-check`, CNPG operator pin. **GITOPS** (stopped at a wrap-up and restarted after Docker Desktop lost the cluster): `gitops-up` Synced/Healthy (480 of 640 MiB); render parity diff empty (M24); 47 argocd NetworkPolicy checks (M3); M11 anonymous reads 200, writes 403; refusals R16, A30, deploy and obs-up under Argo; `gitops-down` then `deploy`; fresh `cluster-up deploy-gitops` (4m50) then `cluster-e2e` passed. Not verifiable before merge: M4 route 404s (`main` lacks the argocd listener), real M20, A25 `Delete=false` from `main`, `ALLOW_BOTH=1`. **ADMISSION** (v3.6.2): S2 passed criteria a to e. Two fixes beyond the brief: `cosign.webhookTimeoutSeconds: 30` (the 10 s default gave Argo `ComparisonError`, because Keycloak verification takes about 11 s) with the webhook CPU limit at 1; and `admission-down` patches CRD conversion to `None` and strips policy finalizers (otherwise teardown hangs about 3 min). Residual: chart 0.10.8 CRD vs image v0.15.1 silently prunes newer fields. `include make/admission.mk`. **DOCS:** `docs/release-and-rollback.md`, ADR 0014, threat model G13 to G21 and R93 to R96, READMEs; all `TODO(S2):` filled. Pre-bump ci green in 12m52 (`integ/make-ci-pre-bump.log`) |
| Integration | ci green apart from the waits below; `cluster-down cluster-up deploy` cluster green (owner-approved, `fix-r1/integ/07-cluster.log`); the bump and criterion (e) re-run after the gate, below |
| Review | six rounds, below. Both approved in round 6 |
| Owner commits, PR | `b05b2fa`, PR #18, 2026-12-02. Run 46825790092: `gitops-verify`, `cluster-e2e`, CodeQL green (the trust/pins step skipped on a pre-6b base); `ci` red at `scan-web` only (`make ci` stops at the first failure; locally `make -k ci` also showed `scan-keycloak` red). Unblocked by PR #19 and PR #24. On 2026-12-07 the owner merged `main` into the branch (`1861729`, conflicts in `Makefile`, `README.md` and this file, both sides kept): ci green (supply-chain-test 83, guard 5g/158b, route 6g/55b, migration-lint-test 82; `merge-main/01-ci.log`), cluster green (`02-cluster.log`). Merged to `main` as `993236d` |

### 6b review rounds (`review-{general,security}-N.md`, fixes `fix-rN/`)

- **Round 1** (2026-11-30, started before the bump, at the owner's request).
  - General, CHANGES REQUESTED. G1 a flow-style AppProject whitelist passes; G2 migration-lint misses `DROP col` without `COLUMN`; G3 CNPG operator image missing from Renovate's platform group; G4 `git ls-tree | grep -q` under pipefail can pass on SIGPIPE; G5 the M4 `role:anon` `GetManifests` check was not done and gRPC-web is not blocked; G6 this file was over 500 lines, resolved by moving slices 0 to 5c to `STATUS-archive.md`. Nits G7 to G14.
  - Security (re-run 2026-12-01), CHANGES REQUESTED. S1 gRPC-web `GetManifests` not blocked; S2 trust files never validated; S3 glob characters pass the AppProject check; S4 `helm.sh/hook` passes the hook ban; S5 the D73 bump. Nits: S6 Application `syncPolicy`/annotations, S7 = G7, S8 Flyway config beyond `locations`.
  - Amendments M30 to M42.
  - Fix round 1:
    - MIGRATION (M10 gap, G2): any `DROP` not followed by `NOT NULL`/`DEFAULT`/`IDENTITY`/`EXPRESSION` is a contract change; Flyway config compared with base; 78 cases.
    - GUARD: M30 strict project awk, M31 `helm.sh/` banned, M32 `syncPolicy` pinned, M40 strategic-merge CNPG patch, M41 `bad-extra-namespace`, `GITOPS_FIXTURE_TRUST`; guard 3g/141b.
    - CI: M33 head trust files checked with the base's awk; G4; G11 typos; `cluster-e2e-mode.sh` (`supply-chain-test` 71).
    - GITOPS (M36 route entries, M37, M38, M39 `GITOPS_ALLOW_DIRTY=1`): D73 bump to chart 10.19.1 (created 2026-11-24T19:20Z) / v3.6.3 `sha256:f2e45010…`; criterion (e) on v3.6.3 passed (28 samples over 15 min, CNPG pod recreated in under a minute, `cluster-e2e` with admission). M4 result: anonymous REST and gRPC-web `GetManifests` with any revision returns 200, so the gateway is the only barrier. Owner decision: M43 GET-only allow-list route (22 allowed 200, everything else 404; live `/resource` excluded because of the Secret risk; the resource-tree stream sent no headers within 15 s, not investigated).
    - DOCS: ADR 0014, threat model G13 to G15, R88, R96; no TODOs left.
  - Integration: a stale `apk upgrade` layer gave a false `scan-api` OpenSSL CVE (fixed by a `--no-cache` rebuild); a one-off `RateLimitIT` failure; `scan-keycloak` sqlite CVEs (owner: no ignore).
- **Round 2.**
  - Security: S9 the anonymous-policy check is bypassed by a blank line plus an admin grant, deeper indentation, `policy.extra.csv` or `server.disable.auth: true` (reproduced); S10 `%` in route names (`shop%2Fmanifests`).
  - General: flow-style `metadata.annotations` in `application.yaml` passes (`skip-reconcile`); the default 15 s route timeout cuts UI streams; nit `DROP identity` without `COLUMN`.
  - Amendments M44 to M49.
  - Fix round 2:
    - MIGRATION: 82 cases.
    - CI: head values and route checked with the base tooling; pre-6b skip only when the base lacks all the 6b files.
    - GUARD: `gitops-route.awk`; M45 ClientTrafficPolicy path check; M47 inline maps; `argocd-config-check`/`-update`/`-test`, with an expected file holding `render-sha256`, ConfigMap data and the object list; guard 4g/147b.
    - GITOPS: DNS-label route patterns; streams with `timeouts.request: 0s`; scratch-gateway probes (encoded paths 307 then 404).
    - DOCS: R98; orchestrator fixed the R97/R98 order.
- **Round 3.**
  - Security: S11 a `lookup`-guarded `extraObjects` renders identically under `helm template` but applies at install; S12 the route awk checks structure, not endpoints; S13 chart pinned by version only.
  - General: values changes can never pass (base vs head expected file).
  - Owner decision M50: compare against the head's expected file and review its diff. Amendments M50 to M55.
  - Fix round 3 (DOCS: G15, R99): `make argocd-chart` (digest-checked tgz, `ARGOCD_CHART_SHA256`), `{{` ban, per-object hashes, `argocd-config-diff` in the job summary, 17 pinned route matches; `gitops-up` installs from the checked tgz; R99.
  - Integration: `scan-web` nginx CVEs (owner: no ignore).
- **Round 4.**
  - General: every Argo chart, image, Redis or Helm bump fails `gitops-verify`; endpoint changes cannot pass in any order; `\x7b\x7b` escapes bypass the `{{` ban.
  - Security: S14 ` #` inside a quoted route value hides `|.*` from the awk (all three trust awk files); S15 = the escape bypass.
  - Root cause: text checks on YAML that Helm or Kubernetes parse differently. Owner decision M56: parse, then check (M56 to M61).
  - A fresh challenger on M56 (`challenge-m56.md`) found 3 blockers: Helm's values loader merges every document while `fromYaml` keeps the first; `--- # comment` splits documents for kubectl but not for `fromYaml`; escaped templates in keys reach `tpl`. Amendment M62.
  - Fix round 4:
    - CI: `head-argocd-pins.sh` (`supply-chain-test` 83).
    - GUARD: `make/yaml-probe/`, `values-probe/`, jq programs for route, project, application and values; `gitops-trust-check` writes the checked JSON; guard 5g/156b; route 6g/55b; argocd-config 29 bad; `bad-project-flow-list` became good, since it is the same data once parsed.
    - GITOPS: applies only the checked JSON, and the `argocd_install` macro re-hashes the tgz in the same `docker run` as `helm upgrade`; the three trust awk files deleted.
    - DOCS: ADR 0014 "Parse, then check".
- **Round 5.**
  - Security, APPROVED. All of BOM, `...`, directives, anchors, duplicate keys, `kind: List`, `\x7B`, `!!binary`, `{` keys, escaped line breaks and second documents are refused. Nit S16: jq `$` matches before a final newline.
  - General: a Docker Hub re-push of `redis:8.6.4-alpine` would fail every PR. Amendment M63.
  - Fix round 5: tag-to-digest only for changed pins; `\A…\z` anchors; guard 5g/158b.
- **Round 6.** Both APPROVED, no findings. Final `make -k ci` was green except the owner-accepted `scan-web` and `scan-keycloak`.

### 6b owner decisions and brief changes

- **M43:** the Argo CD route is a GET-only allow-list. UI manifest, live-resource and diff pages may error.
- **M50:** the head's values are checked against the head's expected file; the base-to-head diff in the job summary is what gets reviewed (R99).
- **M56/M62:** every `deploy/gitops` file is parsed by Helm probe charts and checked as JSON with jq; `gitops-up` applies only the checked JSON.
- **CVEs:** no Trivy ignores for the Keycloak sqlite CVEs (CVE-2026-119373, -119379, -119586) or the nginx CVEs (CVE-2026-118899, -123634). Both resolved by PR #19 and the Keycloak 26.8.2-4 bump.
- **M11:** no Secret is in Argo's resource tree, since the AppProject does not whitelist Secret; anonymous `GET …/resource?kind=Secret` returns 400.
- **M20 before merge:** `GITOPS_TRUST_PATHS=deploy/kind`. A command-line variable can bypass the dirty-tree check (`make/gitops.mk:14`, `:=`).
- **M12 as built:** `gitops-status` compares the Deployments with Argo's manifests endpoint, not `status.summary.images`.
- **Secret rotation in gitops mode:** `make secrets`, then `make gitops-up` (documented).
- **D73 relaxed:** S2 and ADMISSION ran on v3.6.2, and only the Argo-dependent criteria (M7 (e)) were re-run after the bump.
- **M6:** CNPG chart 0.29.1 `appVersion` 1.30.1 matches `CNPG_OPERATOR_IMAGE`.

### Open after 6b

1. Post-merge items in `tests/manual/README.md`: the route curl list (encoded paths, streams with `curl -m 25`); a `gitops-down` then `deploy` round trip keeping the CNPG Clusters; the first PR exercising the `gitops-verify` pins/trust/settings step. `GITOPS_ALLOW_DIRTY` is no longer needed. Then slice 6c (`slice-6c-cloud`).
2. Intermittent tests, each failed once and in code 6b did not touch. `RateLimitIT.anotherAccountIsUnaffectedAndTheBucketRefillsWhenTheClockMoves`: the 11th checkout got 409, not 429; suspect the limiter's 5 s skip after a failed connect. `WebhookIT.aValidSuccessPaysTheOrderAndTakesTheHeldStock`: 30 s Awaitility timeout under Docker load. Also `PaymentRaceIT.theSameEventDeliveredManyTimesAtOnceHasOneEffect` timed out once (nginx fix).
3. The `create-pull-request` commit author (6a follow-up).

## Chore: ESLint to Oxlint (branch `chore-oxlint`, merged via PR #24)

Owner request 2026-12-07 via the `migrate-oxlint-config` skill: `apps/web` and `tests/e2e` move to `@cloudflare/oxlint-config` 0.2.0 (`oxlint` 1.95.0, `tsrs` 7.1.0-beta.tsrs6, all past the gate). One baseline commit, then one commit per rule; `tsc --noEmit` stays the type check. Logs are in `build/oxlint/`.

- **Baseline** (`597199f`). ESLint ignores, restricted imports and the k6 `__ENV` global carried over; newly failing rules off (web 18 plus a scoped `typescript/only-throw-error`, e2e 12); `eslint-plugin-react-hooks` dropped for the native `react/*` rules; e2e TypeScript 6 alias dropped. ci green except the `scan-web` nginx CVEs (also after `--no-cache`); no cluster run, since no runtime code changed.
- **Rules enabled.** Each was committed after `make web-lint e2e-lint` (plus `web-test`/`e2e` where code changed) went green; logs `20-` to `40-*.log`.
  - `curly` (`5c9279b`).
  - `typescript/no-unsafe-type-assertion` (`40d51f5`). The owner chose to fix all 67 findings (web 39, e2e 28). Web: `toProblemError`/`toAdminProblemError` narrow caught errors (non-matching values become status 0); `present()` for flow-guaranteed values; generic `LabeledSelect`; `errorMessage` checks the shape; a `HistoryState` intersection replaces `as never`; zod for the sign-out and test bodies. e2e: `zod` 4.6.7, schema-parsed JSON (`support/json.ts`), `node:assert`, and a `Window` augmentation for the CSP binding. ci and cluster green (`13-ci.log`, `14-cluster.log`).
  - `typescript/array-type` (62 autofixed to `Array<T>`, `a4ffedb`).
  - `import/consistent-type-specifier-style` (29 autofixed; every rewritten import keeps a value import, so no side-effect import is dropped under `verbatimModuleSyntax`; `64870ce`).
  - `no-promise-executor-return` (24 braced, one in `lib/placeOrder.ts`; `6c7d1ff`).
  - `quality/no-chained-type-assertions` (no findings left; `23c6f91`).
  - `unicorn/numeric-separators-style` (17 autofixed with the preset defaults: from 5 digits, `5_000` → `5000`, hex in pairs; `fe7dd02`).
  - `quality/no-unsafe-dictionary-type` (9: search parsers take `unknown`, flags read through zod, `stringifySearch` typed; `254115d`).
  - `typescript/no-unnecessary-type-assertion` (25: Testing Library casts become type arguments, a `CheckoutView.tsx` cast dropped; `ac5dd03`).
  - `unicorn/consistent-function-scoping` (15 test helpers moved to module scope, per-file `noop`; `137831a`).
  - `quality/no-known-value-widening` (6: duplicate status-message tables merged behind `statusMessage()`, `satisfies`, a `Headers` object in e2e `apiFetch`; `02ed34c`).
  - `typescript/no-misused-spread` (4: `for…of` in two validators, `new URL(href)` stubs; `c0e4d5a`).
  - `unicorn/prefer-top-level-await`: off for `catalogSearch.ts` and `admin.products.$id.tsx`, where all 5 findings are zod `.catch(value)` (`04fb36c`).
  - `import/no-namespace`: off for `components/ui/**`, the vendored shadcn output (`cf0d159`).
  - `unicorn/prefer-set-has` (`CART_CHANGED_TYPES`; `0821481`).
  - `unicorn/prefer-string-raw` (`45febc8`).
  - `quality/no-object-parameters` (the `Pagination.tsx` updater infers the route search type; `3e58306`).
  - `quality/no-unknown-returns` (`submitAndFocus` typed; the temporary `rules` block removed; `db718e2`).
  - `typescript/only-throw-error`: override removed; `throw notFound()` allowed by type (`NotFoundError` from `@tanstack/router-core`) (`c2686fb`).
  - `unicorn/prefer-string-replace-all` (`63be65e`).
  - `no-console` (e2e): off for `admin-writes`, `checkout`, `payment` specs (their cleanup logs never hide the test's own failure, and CI keeps no HTML report) and `cluster/limits-test.js` (`make cluster-e2e` reads its markers) (`59d708d`).
  - `react/rules-of-hooks` (e2e): off for `specs/support/test.ts`, where Playwright fixtures call `use`. No temporary disables remain.
- **Final.** ci green with web 501 (`41-final-ci.log`), cluster green (`42-final-cluster.log`). The nginx CVEs were fixed by PR #19, merged into the branch as `7471ad2`.

## Fix: nginx CVEs (branch `fix-nginx-cves`, PR #19, merged 2026-12-07)

The six `apps/web/.trivyignore.yaml` entries for nginx 1.30.6 expired on 2026-12-02, and no `1.30.7-alpine-slim` exists. Owner decision: mainline `1.31.7-alpine-slim` (published 2026-10-19; no nginx CVEs, and its Alpine CVEs are fixed by `apk upgrade`). This supersedes the slice 3b note about waiting for 1.30.7.
- `NGINX_IMAGE` bumped by digest; ignores emptied; README Known limits updated.
- ci run 1: `PaymentRaceIT` flaked (30 s settle wait, passed on rerun).
- ci run 2: `scan-keycloak` failed on the sqlite CVEs; `main` fails too. Owner decision: hand bump to Keycloak 26.8.2-4 (published 2026-12-07, sqlite fixed; the remaining HIGH CVE-2026-91403 is `will_not_fix` and skipped by `--ignore-unfixed`).
- ci run 3 green (`build/fix-nginx/ci.log`). The cluster run was first blocked by 6b's Argo CD on the old cluster; after the owner ran `make cluster-down`, the fresh cluster was green.

## Fix: Dependabot alerts from the Oxlint migration (brief `fix-lint-deps-cves-brief.md`, branch `fix-lint-deps-cves` from `6b27db5`, PR #24)

Alerts #5 to #10 (`cross-spawn` 7.0.6, `minimatch` 10.2.6 and 11.0.9): dev-only, coming through `@cloudflare/oxlint-config` → `@nkzw/oxlint-config` → ESLint plugins → the `eslint` peer. Alert #1 (`minimatch` 10.2.6 from `eslint` 10.14) is fixed by the same override (A1).
- **Brief:** pnpm `overrides` with version selectors in both `pnpm-workspace.yaml` files (`cross-spawn` 7.1.2, `minimatch` 11.0.10).
- **Challenge** (one Opus challenger): sound; a dry run in pnpm 12.21.0 changes only those two packages. Accepted: A1 (alert #1 in scope, no dismissal), A2 (lint does not exercise eslint's minimatch; static API check recorded), A3 (reject any Renovate `cross-spawn` 8 PR).
- **Implementation:** lockfiles regenerated with `pnpm install --no-frozen-lockfile` (plain install is frozen in the tools container); only those entries and `overrides:` change; `make generate` no diff. The peer warnings were already present on `HEAD` (`openapi-typescript` wants `typescript` ^5; `typescript-eslint` wants `typescript` <6.1). ci green; no cluster run, since only dev lockfile entries changed.
- **Review round 1:** APPROVE. Minors fixed: A4 (`--no-frozen-lockfile`), peer baseline covers both directories, brief body marked as superseded by A1. Not fixed: this file was over 500 lines, left to the owner (resolved 2026-12-07 by condensing it).
- **Follow-up:** confirm Dependabot closes #1 and #5 to #10, and reject any Renovate `cross-spawn` 8 PR (A3).

## Chore: deploy guards on parsed YAML (brief `chore-thermo-nuke-brief.md`, branch `chore-thermo-nuke` from `main` at `993236d`)

Owner request 2026-12-07, after a code-quality review of the whole codebase. The API and web app need no structural change. The deploy guard tooling moves from awk/grep text checks to parsed YAML and jq; fixtures become cases relative to the real overlay; one fixture runner replaces four. Treated as slice 6 (two challengers, security reviewer). Review findings 5 (folded into task 1) and 6 (plan IDs in comments kept) are reconsidered in the brief.

| Step | State |
|---|---|
| Brief written | done 2026-12-07 |
| Design challenge (general + security) | 2026-12-07. General done (`build/reports/chore-thermo-nuke/challenge.md`, probes in `probe/`): not ready. Blockers B1 `parse_documents` rejects every Kustomization (no `metadata.name`; kustomize also resolves duplicate keys last-wins there), B2 a second flow-style `images:` key passes a parsed overlay check while `verify-images` (`overlay-lib.sh`, text) reads the signed digest (reproduced; the current guard rejects it). Major M1 JSON overlay fixtures break the text contract, M2 three trust fixtures need a render, M3 "still fails" proof too weak (must match the old rule), M4 ~15 container starts per case, M5 decode-time scans (`\u`, `$(…)`, spring.application.json) stay string scans and jq `^` anchors only at string start, M6 task 3 scope undefined. Minors m1 to m9. Security done (`security-challenge.md`): blocker SB1 = B2 (decoy `images:` block in a quoted patch string, probe `jsonflow3`); major SM1 = B1, SM2 multi-document files read differently by kustomize and Helm, SM3 = M1, SM4 jq `$` before a final newline, `tojson`, prefixed data channel, SM5 string-value scans, SM6 rules missing from D2 (CNPG prefix, no-image, registry allow-list, extra Namespace/EnvoyProxy, any-depth images), SM7 inline `transformers:` config needs a positive allow-list, SM8 = M2, SM9 = M3 plus one text case per encoding class; minors Sm1 to Sm5 (rm -rf of the stage, runner safety, `--network none`, 6 render sites, kustomize version residual). All accepted, none rejected: amendments T0 to T17 |
| Wave 1 (tasks 1, 4) | started 2026-12-07 (Sonnet, parallel); reports `build/reports/chore-thermo-nuke/task1.md`, `task4.md`. Task 4 done: `make/run-fixtures.sh` (103 lines; flat-directory or TSV cases, argv only, names `[a-z0-9-]+`, results dir checked under `build/` before `rm -rf`, empty expected text an error); `gitops-route-test` converted, same 6 good 55 bad, 28 s before and after; negative runs under `build/` all reported (exit codes not all captured; integration rechecks). Task 1 done (`task1.md`, `fixture-map.md`): `gitops-guard.sh` 151 → 82 lines, `check-tree` (one container per case) in `gitops-yaml-tools.sh` (51 → 204), three jq programs (216 lines), 7 awk files deleted (261); guard core net +56 lines for the added rules. All 163 old fixtures keep their verdict and rule (39 reworded messages read by hand); the challengers' probes and new attack inputs all fail (`probe-new/results.log`). `gitops-guard-test` 1m23 → 1m30 (host CPU 30 s → 11 s). Integration: `make lint` green (`integ-w1/01-lint.log`: guard 5g/158b, route 6g/55b, supply-chain-test 83, argocd-config 29, migration-lint 82); runner exit codes checked (1 case failure, 2 bad input). Orchestrator: stale comment fixed in `make/gitops-project.jq`; decisions T18 to T21 |
| Wave 2 (tasks 2, 3, 5) | tasks 2 and 3 started 2026-12-07 (Sonnet, parallel); task 5 after them (T21). Task 3 done (`task3.md`): `make/render-json.sh` (29 lines, `--network none`), `loadtest-guard.jq` (67) and `rate-limit-guard.jq` (40) replace 5 awk files (79 lines); `LOADTEST_DEPLOY_DIR` added beside `RATE_LIMIT_DEPLOY_DIR`; both guards need `k8s-tools`. 26 probes run on old and new guards (`task3-old/`, `task3-new/`): every old rejection kept; one stricter (L12 `${` on a wrapped env line, old accepted); N05 second HTTPRoute cannot render, covered by JSON probes J1 to J8. Stricter on purpose: `/api/loadtest` and `Shop-Loadtest-Token` allowed only in their own place, exact not-found rule shape, policies JSON-equal by kind/namespace/name, per-policy rule counts, non-numeric `requests` rejected. `make k8s-loadtest-guard k8s-rate-limit-guard k8s-lint` green. Task 2 done (`task2.md`, `fixture-map-final.md`, `task2-proof.txt`): 163 old fixtures → 98 guard cases in `cases.json` (with `lib.jq`, one `overlay_text` file), 35 project and 21 application flat fixtures, 9 deleted (5 duplicate, 4 parsed per the rows of `fixture-map-final.md`; `task2.md` said 6 and 3; each with its covering case); new attack cases (overlay text readers, kustomizations, render, trust); guard 6g/117b, project 2g/35b, application 1g/21b; `make/gitops-guard-test.sh`, `make/gitops-overlay-emit.jq` (round trip equals the real overlay except comments); deviations: `overlay_sed` (sed over the real overlay) instead of full `overlay_text` files, inline `files`/`base_edit` instead of tree directories; T18 done. `deploy/k8s/testdata/` 605 files/23977 lines → 251/9994. `gitops-guard-test` about 1m18. Bite proof on 15 cases: 11 pass without their rule; 4 still fail through a second rule (`bad-shop-newtag`, `bad-remote-resource`, `bad-overlay-json-decoy-images`; `bad-placeholder-annotation` split, new `bad-image-like-annotation-key`). Orchestrator fix from its findings: `echo` of tree-derived text in `gitops-guard.sh`/`gitops-yaml.sh` replaced with `printf '%s\n'` (dash `echo` expanded `\n`, so an attacker string could print a fake `gitops-guard:` line). Task 5 done (`task5.md`): README, tests README, loadtest README, CLAUDE.md Known-traps bullet, ADR 0011, 0013, 0014 ("Render-level guard unchanged (M62)" replaced), threat model R100 (T17) and the L4 row; no deleted awk name left outside `docs/plans` and `build/`; `make lint` green |
| Integration (`make ci`, `make cluster-up deploy cluster-e2e`, CI gitops-verify path) | 2026-12-07 (`build/reports/chore-thermo-nuke/integ/`). `cluster-up deploy cluster-e2e` (`02-cluster.log`): deploy, NetworkPolicy 27/27, PDB, metrics, limits ok, but the first e2e test (admin-cleanup sign-in) hit Keycloak "Unexpected error when handling authentication request", so 105 did not run; the deploy had just recreated `keycloak-db-1` and `shop-db-1` under a 9 h old Keycloak pod; no deployed manifest, app or e2e code changed on this branch. `cluster-e2e` rerun on the same cluster green (`03-cluster-e2e-rerun.log`: 105 passed, 1 skipped, NetworkPolicy 27/27). `make -k ci` green 2026-12-07 in 12m28 (`04-ci.log`: API 703, web 100%, scans pass, compose e2e 105 passed 1 skipped; guard 6g/117b, project 2g/35b, application 1g/21b, route 6g/55b, supply-chain-test 83, argocd-config 29, migration-lint 82, loadtest and rate-limit guards ok); CI gitops-verify path green in task 1; no changed file over 500 lines |
| Review (general + security) | round 1 started 2026-12-07: `build/reports/chore-thermo-nuke/review-r1.md`, `security-review-r1.md`. General: CHANGES REQUESTED. Blocker: a kustomize path climbing out of `k8s/` (`../../../../tree/k8s/base`) resolves to the staged base inside the guard, because `check-tree` mounts the whole repo at `/work`, but to an unchecked top-level `tree/k8s/base` in Argo CD; reproduced (`gitops guard ok`); the old guard mounted only the stage and failed. Minors: `metadata.name` in messages without `show`; stale `KUBECTL_IMAGE` comment in `gitops-guard.sh:8` and unused `$overlay_label` in `rate-limit-guard.jq:2`; CLAUDE.md under-lists the remaining text checks; deletion counts differ (`fixture-map-final.md` 4 parsed/5 duplicate vs 3/6); `make/` grew 2098 → 2397 lines (35 → 32 files) while testdata shrank about 14k; `cases.json` lines over 400 characters hard to read. Security: CHANGES REQUESTED, S1 = the same blocker (reproduced: `privileged: true`, `hostNetwork`, attacker image rendered for Argo CD while the guard printed ok); minors S2 `!!str images:`, `&a images:`, `? images` slip past the duplicate-key text check (old awk rejected; digests still bound), S3 raw `kind`/`name` in messages, S4 case-variant kustomization keys (`RESOURCES:`) skip A18/A19 (also in the old guard), S5 a failing `check-kustomization` without `ERR` ignored, S6 `rm -rf` before name validation in `gitops-guard-test.sh`. Checked sound: T3 binding, render rules, ERR channel, loadtest/rate-limit jq, runner and render-json, container flags, the 9 deletions. All findings accepted: amendments T22 to T29. Fix round 1 done (`fix-r1.md`): escape reproduced first, then T22 both layers (`check-tree` mounts only the staged tree at `/stage`, trust at `/trust`, tooling at `/tools`, all read-only; every resolved list entry must stay inside `k8s/`), T23 to T27, T28 cases in 9 pretty-printed group files under `cases/` (largest 150 lines; long bodies in `files/*.txt` so Trivy does not scan them as manifests), T29; 12 new cases (guard 6g/129b); every reviewer probe fails for the right rule; CI path green; `make/` 2442 lines (32 files), `deploy/k8s/testdata/` 284 files/10824 lines. Integration round 2 green (`integ/05-ci-r2.log`: ci green, guard 6g/129b, project 2g/35b, application 1g/21b, route 6g/55b; `06-cluster-r2.log`: `deploy cluster-e2e` 105 passed 1 skipped, NetworkPolicy 27/27). Review round 2 (round-1 reviewers resumed): both APPROVE. General (`review-r2.md`): all round-1 findings fixed, escape probe fails on both layers; minors: stale `cases.json` wording in `lib.jq`, no fixture for the mount layer alone (residual). Security (`security-review-r2.md`): S1 to S6 fixed; R2-1 minor `reſources:` (Unicode folding in Go's `encoding/json`) passes the ASCII case check, contained by the mount layer; R2-2 nit unvalidated fixture names in `gitops-guard-test.sh`. Orchestrator fixed all three (T30, T31): `gitops-guard-test` 6g/130b, project, application, `k8s-gitops-guard`, `k8s-lint`, `scan-fs` green (`fix-r2/targets.log`); probes `fold1` and `fesc1` now fail with "is not a kustomize field" (`fix-r2/fold1.log`, `fesc1.log`). Final `make -k ci` green 2026-12-07 in 18m43 (`integ/07-ci-final.log`: API 703, web 100%, scans pass, compose e2e 105 passed 1 skipped; guard 6g/130b, project 2g/35b, application 1g/21b, route 6g/55b, supply-chain-test 83, argocd-config 29, migration-lint 82). No cluster rerun: only `gitops-kustomization.jq`, `gitops-guard-test.sh`, a case file and docs changed after `06-cluster-r2.log` |
| Owner commits, PR | handoff 2026-12-07 |

### Owner decisions

- 2026-12-07: go with the M56 decision for the overlay, kustomizations and render (parse, then check), not more awk and fixtures. Owner confirmed option b: the comment markers stay a small text check, as the brief says.

### Changes to the brief

- T0 to T17 (2026-12-07). Notable: T3 the guard proves overlay-lib's text digests equal the parsed digests; T1 Helm-only parse for kustomization files; T4 fixtures emitted in the overlay's real text form, not JSON; T6 each old fixture must fail for the same rule; T12 one tools container per guard case; T14 the runner covers the gitops fixture sets only. T18 to T21 from wave 1: strict 64-hex digests, wider A43 key scan kept, `KUBECTL_IMAGE` dropped from the guard, docs after tasks 2 and 3.
