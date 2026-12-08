# Chore: deploy guards on parsed YAML (branch `chore-thermo-nuke`)

Owner request 2026-12-07, from a code-quality review of the whole codebase. The API and web app need no structural change. The deploy guard tooling does.

This is GitOps and supply-chain tooling: the guard runs in CI on an untrusted pull request head (`.github/workflows/ci.yaml:269`). It is treated as slice 6: two challengers and a security reviewer.

## Problem

1. **The GitOps guard reads YAML as text.** `make/gitops-guard.sh` and six awk files check the overlay file, every kustomization, and the kustomize render line by line, rebuilding structure from indentation:
   - `gitops-overlay-file.awk`, `gitops-kustomization-lists.awk`, `gitops-rendered-fields.awk`
   - `gitops-rendered-objects.awk`, `gitops-rendered-images.awk`, `gitops-namespace-label.awk`
   - on top of these, about 30 lines of `grep -E` and `sed -E` (`gitops-guard.sh:94-124`)

   The repo already has a parser path: `make/gitops-yaml-tools.sh` parses with Helm's parser, cross-checks the object count with kustomize (kyaml, which rejects duplicate keys), and hands JSON to jq programs. The AppProject, Application, route and Argo CD values use it. The overlay and the render, the two most important inputs, do not. CLAUDE.md records why that matters: text checks were bypassed with quoting, comments, escapes and extra documents.
2. **Fixture sprawl.** `deploy/k8s/testdata/gitops-guard/` holds 163 directories and 472 files (5 good, 158 bad). Most are full copies of the 64-line overlay, so about 10k lines that drift from the real overlay. Of them, 59 carry a `trust/` directory: they test the AppProject and Application jq checks, yet each runs a full staged kustomize render.
3. **The same text pattern in the loadtest and rate-limit guards.** `make/loadtest.mk:76-102` uses five more awk files on renders: `forbid-loadtest-env`, `require-notfound-rule`, `rate-limit-requests`, `rate-limit-policies` (a line-for-line text comparison) and `forbid-rate-limit-switch`. `docker run … $(KUBECTL_IMAGE) kustomize` is written out 8 times with different flags.
4. **Copied fixture runners.** The loop "good-* must pass, bad-* must fail with the expected text, run N in parallel" is written separately in `gitops-guard-test` (6 at a time) and `gitops-route-test` (8 at a time), both as about 40-line escaped shell inside Make recipes, and again in `argocd-config.mk:100-120` and `make/migration-lint.sh:140-160`.

## Goal

The same guarantees, or stronger, from much less code:
- every guard over Kubernetes YAML reads parsed JSON
- one jq program per input kind
- fixtures defined relative to the real overlay
- one fixture runner

### Out of scope

- API, web and e2e code
- the supply-chain scripts' attestation logic (`deploy/k8s-tools/check-*.sh`, `verify-images.sh`)
- `supply-chain-test.sh`: its inline `expect_ok` and `expect_fail` style is not a fixture directory and stays
- `make/migration-lint.sh` rules: they lint SQL, not YAML
- `memory-requests.awk`: it reads `kubectl` table output, not YAML
- `gitops-argocd-config.awk`: it extracts ConfigMap data for a reviewed diff, and its output format is pinned by `deploy/gitops/argocd-config.expected.yaml`
- any change to what the overlay, base or Argo CD config deploys

## Reconsidered review findings 5 and 6

- **Finding 5 (the api/web/keycloak list in three places): folded into task 1, not a separate change.** The three copies are three checks over one set: overlay entry names, workload-to-image binding, and every digest appearing in the render. Once all three live in jq they read one `$shop` constant. A separate refactor of the awk and shell would polish code this brief deletes.
- **Finding 6 (plan IDs such as A0, M56 and R1 in comments): rejected.** In this repo the IDs carry weight. Each guard rule traces to a brief amendment that records the threat it closes, and review rounds in `STATUS.md` and `slice-6b-brief.md` cite them. Stripping them would cut the link from a security check to its reason. New code keeps that habit: each jq rule opens with a one-line comment that says what it blocks, plus its ID.

## Design

### D1. One parse step, jq checks per input

Extend `make/gitops-yaml-tools.sh` (still offline, repository read-only, in the k8s-tools image) with:
- `check overlay <file>`: parse with `parse_documents`, then run `make/gitops-overlay.jq`.
- `check kustomization <file>`: parse, then run `make/gitops-kustomization.jq`. Run once per kustomization in the staged tree.
- `check render <file>`: parse the kustomize render (written to the stage directory by `gitops-guard.sh`), then run `make/gitops-render.jq`.

The `--arg` and `--argjson` inputs are the Valkey and Mailpit images, the CNPG `imageName` set from the staged base, the overlay's shop images and the whitelist TSV, all as JSON.

`make/gitops-yaml.sh` gains the matching `check` kinds. `gitops-guard.sh` shrinks to: input path safety, staging, the extra-files and `.argocd-source*` checks, the versions.mk repository check, the render, and calls to `gitops-yaml.sh check …`. Its awk calls and grep tower go away.

Delete the six awk files listed above and `gitops-kind-whitelist.awk` (the whitelist join moves into `gitops-render.jq`).

### D2. What each jq program checks (same rules, parsed)

**`gitops-overlay.jq`:** allowed top-level keys; exactly 5 `images` entries in order; each entry's keys limited to `name`, `newName`, `newTag` and `digest`; the shop entries use `ghcr.io/alui07/shop/<suffix>` with a 64-hex `sha256` digest that is not all zeros and no `newTag`; Valkey and Mailpit equal versions.mk. It outputs the three shop `newName@digest` values.

**Comment markers stay text.** `# source-commit:` and `# rollback-to:` are comments and parsing drops them. `make gitops-bump` (`deploy/k8s-tools/bump-gitops-digests.sh`) and `overlay-lib.sh` write and read them as text. Keep their check as a short shell function in `gitops-guard.sh`: format, order, above `images:`, no `# bootstrap`, rollback-to equal to source-commit, not all zeros. It must read comment lines only. Moving the markers into an annotation was rejected: it changes the rendered objects, the bump script and the supply-chain tests, for no gain in safety.

**`gitops-kustomization.jq`:**
- every entry of `resources`, `components`, `bases`, `generators`, `transformers` and `validators` is a relative local path: no scheme, `//`, `git@`, `?`, `.git` segment, absolute path or host-like first segment
- no `secretGenerator`, `helmCharts`, `helmChartInflationGenerator` or `helmGlobals`
- the file name goes in the message

**`gitops-render.jq`:** all the rendered-stream rules, each over `.items[]`:
- argocd annotations: only `argocd.argoproj.io/sync-options: Prune=false,Delete=false` on CNPG Clusters `shop-db` and `keycloak-db`, and both carry it
- no `helm.sh/`
- ClientTrafficPolicy path normalisation (M45)
- Service type `ClusterIP` only, with no `externalIPs` or `externalName`
- CNPG Cluster: no `backup`, `externalClusters`, `managed` or `plugins`; bootstrap holds `initdb` only
- no Secret, `imagePullPolicy: Never`, `hostNetwork`, `hostPID`, `hostIPC`, `hostPath`, `hostPort`, `privileged: true` or placeholder
- the Namespace `shop` carries `policy.sigstore.dev/include: "true"`
- every kind is in the AppProject whitelist
- every image is pinned by digest and bound to its own workload (A34)
- no unbound image-like key (A43)
- each shop digest appears in the render

The shop suffixes and their workloads come from one constant (finding 5).

**Breadth must not shrink.** Today several checks match text anywhere in the stream: `argocd.argoproj.io`, `helm.sh/`, `placeholder`, the host* names, `privileged: true`, and keys like `image` or `reference`. In jq these scan every key and every string value at any depth (`[.. | objects | keys[]]` and `[.. | strings]`), including multi-line strings such as ConfigMap data and patch bodies. A check that narrows to a typed path counts as a behaviour change, so list it under risks for the reviewer.

### D3. Fixtures relative to the real overlay

`deploy/k8s/testdata/gitops-guard/cases.json` holds an array of cases, each `{name, expect, overlay_jq?, overlay_text?, tree?, versions?, k8s_dir?}`:
- `expect`: `"pass"` or the expected message text.
- `overlay_jq`: a jq expression applied to the parsed real overlay. The result is written as JSON (kustomize reads JSON) with the real overlay's comment markers in front. Marker cases use `overlay_text` instead.
- `overlay_text`: the name of a full overlay file kept under `overlays/`. Only for cases about YAML syntax or comment markers, where a parsed edit cannot express the input: duplicate keys, extra documents, quoting, markers.
- `tree`, `versions`, `k8s_dir`: as today, kept as directories only where a base manifest, versions file or other tree is the subject.

A new `make/gitops-guard-test.sh` builds each case in the stage directory and runs the guard through the shared runner (D5).

**AppProject and Application cases leave the guard.** The 59 `trust/` fixtures move to flat file fixtures under `deploy/k8s/testdata/gitops-project/` and `gitops-application/`, run through `make gitops-project-check` and `gitops-application-check` by the shared runner, as the route fixtures are. They no longer stage and render the whole tree per case. Keep 2 guard-level cases: one bad project, so the whitelist join is skipped, and one bad application. These prove the guard fails when trust fails.

**Proof of no regression, done before deleting anything.** Run the new guard over every existing `bad-*` fixture directory unchanged. All 158 must still fail. Record each old name, its old expected text and its new message in `build/reports/chore-thermo-nuke/fixture-map.md`. Then convert each fixture to a case, or delete it with one of these reasons:
- **parsed**: the input is a text-encoding variant of a case that stays (quoting, flow style, escapes), and the parser now gives it the same JSON
- **duplicate**: another case already covers the same rule on the same JSON

Each deletion is a row in the map. Any old bad fixture the new guard accepts stops the work and goes to the owner.

### D4. Loadtest and rate-limit guards on parsed renders

Add `make/render-json.sh <deploy dir> <kustomize path> <out.json>`. It runs `docker run --network none --user … $(KUBECTL_IMAGE) kustomize` once, then `gitops-yaml.sh yaml-json`. It replaces the 8 hand-written renders where the output is checked. `gitops-guard.sh` keeps its own staged render (it renders a staged copy), but uses the same function for the docker call.

`k8s-loadtest-guard` and `k8s-rate-limit-guard` run `make/loadtest-guard.jq` and `make/rate-limit-guard.jq`. "Same BackendTrafficPolicies and ClientTrafficPolicy as base" becomes a JSON equality of those objects, sorted by name. The five awk files are deleted.

### D5. One fixture runner

`make/run-fixtures.sh <results dir> <parallelism> <case>…`. Each case line is `name<TAB>expect<TAB>command`. The runner runs the commands in parallel, then reports:
- a `good` case that failed
- a `bad` case that passed
- a `bad` case whose output lacks the expected text

It prints `<label> fixtures ok (N good, M bad)`, and exits non-zero on an empty good or bad set. Callers:
- `gitops-guard-test` (via `gitops-guard-test.sh`)
- `gitops-route-test`, plus the new project and application fixture targets
- `argocd-config-check-test`
- `migration-lint-test`, if its current runner fits this shape. If not, the implementer reports why and leaves it.

Recipes in `.mk` files shrink to one call. Keep the trust-check sub-test of `gitops-route-test` (the `extraObjects` case) as it is.

### Rejected alternatives

- **Add `yq` to the k8s-tools image:** a new tool and pin, while Helm and jq are already there and the kyaml cross-check is worth keeping.
- **Rewrite the guard in Go:** more code and a build step for checks that fit in jq.
- **Keep the awk and add fixtures:** the cost that brought us here.

## Work split

Wave 1 runs in parallel. Wave 2 starts after wave 1 integrates.

| Task | Wave | Owns |
|---|---|---|
| 1 guard core | 1 | `make/gitops-guard.sh`, `make/gitops-yaml.sh`, `make/gitops-yaml-tools.sh`, new `make/gitops-{overlay,kustomization,render}.jq`, deleting the 7 gitops awk files, new `make/render-json.sh`; writes `fixture-map.md` (old guard vs new, before any fixture changes) |
| 4 runner | 1 | new `make/run-fixtures.sh`; `gitops-route-test` in `make/gitops-guard.mk`; `make/argocd-config.mk` test target; `make/migration-lint.sh` / `.mk` runner part only |
| 2 fixtures | 2 | `deploy/k8s/testdata/gitops-guard/**`, new `testdata/gitops-project/**` and `gitops-application/**`, `deploy/k8s/testdata/gitops-guard-trust/**`, new `make/gitops-guard-test.sh`, the `gitops-guard-test` and new fixture targets in `make/gitops-guard.mk` |
| 3 loadtest guards | 2 | `make/loadtest.mk` guard targets, new `make/{loadtest,rate-limit}-guard.jq`, deleting the 5 awk files; the other renders in `Makefile`, `make/*.mk` and `deploy/k8s-tools/*.sh` that the brief lists as checked output |
| 5 docs | 2 | `README.md`, `tests/README.md`, `CLAUDE.md` (Known traps line on parsed YAML: now covers the overlay and render), `docs/adr/` (update the 6b guard ADR if it describes awk), `docs/threat-model.md` lines that name the awk checks |

## Test plan

- Before task 1 changes anything: `make gitops-guard-test gitops-route-test k8s-lint` green on `HEAD`, with the log in `build/reports/chore-thermo-nuke/baseline.log`.
- Task 1: every old fixture through the new guard, as in D3. `make k8s-gitops-guard` green on the real tree. `make gitops-route-test` green.
- Task 2: `make gitops-guard-test` and the project and application fixture targets green. Case count and deletion reasons match `fixture-map.md`.
- Task 3: `make k8s-loadtest-guard k8s-rate-limit-guard` green. One hand probe each: a copy of `deploy/` under `build/` with a raised base rule, and an overlay with loadtest env, both via `RATE_LIMIT_DEPLOY_DIR`. Both must fail. Record them in the report.
- Task 4: each converted target green, plus a deliberately broken case for each that the runner reports.
- Integration (orchestrator):
  - `make ci`
  - `make cluster-up deploy cluster-e2e`, since deploy tooling changes
  - the CI gitops-verify path: `make k8s-gitops-guard GITOPS_K8S_DIR=… GITOPS_VERSIONS_FILE=…` on an extracted copy of `HEAD`, as `ci.yaml:269` runs it
- Size: report the before and after line and file counts of `make/` and `deploy/k8s/testdata/`.

## Risks and open questions

- **Behaviour drift in the guard is a security regression.** The D3 proof is the main control. The security reviewer checks every "parsed" or "duplicate" deletion and every rule whose breadth changed (D2).
- **Helm's parser vs kustomize on the render:** the render comes from kustomize, so kyaml and Helm see the same output. The count cross-check stays.
- **jq version:** use only features of the jq version in the k8s-tools image (`JQ_APK_VERSION` in `deploy/versions.mk`). Check with `make kubectl`-style container runs, not host jq.
- **Message text changes:** `expected` strings and any docs that quote messages change with task 1. Keep the `gitops-guard: ` prefix everywhere.
- **Open:** whether `migration-lint-test` fits D5's shape. Task 4 decides and reports.

## Amendments

Amendments override the body. Sources: general challenge `build/reports/chore-thermo-nuke/challenge.md` (B, M, m) and security challenge `security-challenge.md` (SB, SM, Sm). Probes are in `build/reports/chore-thermo-nuke/probe/`. All findings were accepted; none were rejected.

### Owner decisions (2026-12-07)

- **T0. Scope of parse-then-check.** The overlay, the kustomizations and the render are parsed and then checked, as in the M56 decision, rather than kept in awk with more fixtures. The two comment markers stay a small text check (option b of D2).

### Parsing

- **T1. Kustomization files are parsed by Helm only** (B1, SM1). `parse_documents` feeds a file to kustomize as a resource, and a Kustomization has no `metadata.name`, so every kustomization file fails it. Add a parse mode that uses the Helm probe only and requires exactly one non-empty mapping document. The probes show kustomize resolves these files the same way as Helm: duplicate keys last-wins, merge keys and `!!binary` identical, YAML 1.1 booleans fail closed. The kyaml cross-check stays for the render and the trust files.
- **T2. One document only** (SM2). kustomize reads only the first document of a kustomization while Helm reads all of them, and the probe silently drops a `{}` document. The overlay and every kustomization must parse to exactly one item, and the overlay must hold no `---` line.

### Overlay: the text reading and the parsed reading must agree

- **T3. Same digests from both readings** (B2, SB1). `verify-images` and `resolve-digests.sh` read the overlay as text through `deploy/k8s-tools/overlay-lib.sh`; that text reading is what gets signature- and rollback-checked. Both probes, `probe/dupimg` (a second flow-style `images:` key) and `probe/jsonflow3` (a decoy `images:` block inside a quoted patch string), make kustomize deploy a digest other than the one overlay-lib reads. The guard must:
  - source `overlay-lib.sh` and run `assert_shop_shape`
  - require each `shop_digest` to equal the digest the parsed overlay gives for that image
  - reject any top-level key that appears twice
  - require exactly one block-style `images:` line at column 0
  - check the comment markers with overlay-lib's `header_value` and `assert_no_placeholders`, not a new copy of that logic
  - fail on all of these fixtures: the dupimg and jsonflow3 probes, a JSON-form overlay, a flow-style `images` and a quoted `images` key

### Fixtures

- **T4. Fixtures keep the overlay's real text format** (M1, SM3). Writing jq-edited overlays as JSON breaks the `images:` text contract, the T3 equality check and the marker check. A small emitter writes a jq-edited overlay in the canonical block form of the real overlay (markers, key order, `images:` layout); edits that do not fit the emitter are text edits of the real overlay. A `good` case built with the emitter must pass.
- **T5. Three trust fixtures stay at guard level** (M2, SM8): `bad-kind-missing-from-whitelist`, `bad-project-flow-whitelist` and `good-project-flow-list`, since they need a render. The new flat project and application fixture sets each need at least one good case; there is no good application fixture today.
- **T6. A stronger proof that nothing was lost** (M3, SM9). This replaces the D3 proof.
  - `fixture-map.md` gives each old fixture its rule ID (an amendment ID or a D2 rule name), its old message and its new message.
  - Each fixture must fail for the same rule as before. A fixture that now fails earlier for an unrelated reason (for example `safe_name` on `bad-remote-in-spaced-dir`) is a lost check and must be rebuilt so it reaches its rule.
  - Every `good-*` fixture must pass the new guard.
  - "Parsed" deletions may drop only parser-encoding variants. Keep at least one `overlay_text` case per encoding class (quoted keys, flow style, JSON form, extra document, anchors and merge keys), because the text readers (overlay-lib, the marker check) still see the raw file.
  - Add the new attack fixtures from T2, T3, T8 and T10, plus multi-document and anchor/merge-key cases (m8).
- **T7. `cases.json` covers every input form** (m7): versions content, versions path, `k8s_dir`, the symlink setups and the trust override.

### Rules

- **T8. Scans of string contents stay** (M5, SM5).
  - The `\u`, `$(…)`, `${…}` and `spring.application.json` rules protect against later decoding by Spring and the kubelet, so they stay scans of string contents.
  - Env var names, header names and `image:` lines inside ConfigMap text are string values, so the "anywhere" rules scan keys and every string value.
  - Line-anchored rules split strings on newlines first.
  - D4 lists the loadtest and rate-limit rules one by one.
- **T9. jq hygiene** (M5, SM4, m2, m4).
  - Use `\A` and `\z` anchors (in jq 1.8.2, `$` matches before a final newline and `^` only at the string start).
  - Put attacker strings into messages with `tojson`.
  - Send data on a prefixed channel (for example `IMG `, `WL `) so attacker strings cannot inject output lines.
  - Never use `?`, `//` or `try` on head data without an explicit type check.
  - Require string types: Helm turns `newTag: 1.10` into the number 1.1.
  - Compare the Namespace label to the string `"true"`.
- **T10. Rules missing from D2** (SM6, m5, m6). `gitops-render.jq` must also enforce:
  - the CNPG image prefix `ghcr.io/cloudnative-pg/postgresql:`, because the base `imageName` set comes from the untrusted head
  - a failure when the render holds no image
  - the registry allow-list
  - a failure on any extra Namespace or EnvoyProxy, even when whitelisted
  - images collected at any depth in any kind
  - the whitelist exemptions
  - the Namespace `apiVersion: v1` condition
  - a missing Service `type` allowed
  - the CNPG group `postgresql.cnpg.io`

  The CNPG `imageName` set is the sorted set of `spec.imageName` values of the `postgresql.cnpg.io` Clusters in the parsed staged base, read in the same container.
- **T11. Kustomization list entries use a positive allow-list** (SM7). Each entry of the six list keys must be a string that is a relative local path. kustomize 5.8.1 accepts an inline `transformers:` config (`probe/inline`), and the old awk rejected that only by accident, so inline maps and any other non-string entry fail.

### Structure and cost

- **T12. One tools container for the whole check** (M4, Sm-m3). Add `gitops-yaml-tools.sh check-tree <stage>`. In one k8s-tools container (`--network none`, read-only repository, the stage directory writable), it parses the overlay and every kustomization, renders with the image's `kubectl kustomize` (copied from the pinned `KUBECTL_IMAGE`, so the same binary), parses the render with the kyaml cross-check, and runs all three jq programs. A guard case then costs about two container starts, not about fifteen.
- **T13. The guard keeps its CLI and environment** (m1), so the old fixture loop runs unchanged during wave 1. Wave 1 integrates with `gitops-guard-test` running the old fixtures through the new guard (the T6 proof). Some old fixtures fail with new message texts; that is expected until task 2 lands.
- **T14. The runner's scope and safety** (m2, m3, Sm1).
  - `run-fixtures.sh` serves `gitops-guard-test`, `gitops-route-test` and the project and application fixture sets only. `argocd-config-check-test` and `migration-lint-test` keep their own loops.
  - The runner takes argv arrays, never `eval`.
  - Case names must match `[a-z0-9-]+`.
  - The results directory must be under `build/` and is cleared before the run.
  - An empty expected text is an error.
  - Callers call `make/gitops-yaml.sh` directly, not `make gitops-*-check`, which rebuilds k8s-tools on every call.
- **T15. The stage directory is never under the case directory** (Sm1). `gitops-guard.sh` runs `rm -rf` on the stage before copying, so `gitops-guard-test.sh` builds each case's inputs under `build/gitops-guard-cases/<name>/` and passes them in.

### Task 3 scope

- **T16. Named files for task 3** (M6, Sm4). Task 3 owns only:
  - the `k8s-loadtest-guard` and `k8s-rate-limit-guard` recipes in `make/loadtest.mk`
  - the five awk files it deletes
  - the two new jq programs
  - `make/render-json.sh`

  `render-json.sh` uses `--network none` and a repo-relative output path under `build/`. The two guards gain a `k8s-tools` prerequisite (the tools run with `--pull=never`). The `make deploy` and `k8s-lint` renders and `deploy/k8s-tools/*.sh` stay untouched. Policies are compared by kind, namespace and name, plus the count (m9).

### Residual

- **T17. kustomize versions** (Sm5). The guard's kustomize (from `KUBECTL_IMAGE`) and Argo CD's bundled kustomize may differ in version. This is out of scope here and is recorded as a residual in the threat model by task 5.

### Wave 1 orchestrator decisions (2026-12-07)

- **T18. Strict digest length.** `digest_pinned` in `gitops-render.jq` currently accepts `@sha256:` plus lowercase hex of any length, because the fixture `good-third-party-bump` uses a 66-hex digest. Task 2 corrects that fixture to 64 hex and tightens the rule to exactly 64. Real pins are all 64, so the only effect is a stricter guard.
- **T19. The wider A43 key scan stays.** Any key containing `image` or `reference` (except `image`, `imageName`, `imagePullPolicy`, `imagePullSecrets`) fails. This catches keys such as `shop.dev/image-id`, which the old regex missed. Failing closed is the intent of A43. Task 5 documents it.
- **T20. Guard runs inside k8s-tools.** The guard now renders inside k8s-tools, whose `kubectl` is copied from `KUBECTL_IMAGE`, so the guard no longer needs `KUBECTL_IMAGE`. Task 2 removes it from `gitops_guard_run` in `make/gitops-guard.mk` and fixes the stale awk wording in that file's header comment.
- **T21. Task 5 runs after tasks 2 and 3.** The docs quote fixture counts and file names, so task 5 waits for both.

### Review round 1 amendments (2026-12-07)

Sources: `build/reports/chore-thermo-nuke/review-r1.md` (general) and `security-review-r1.md` (S1 to S6). All findings accepted.

- **T22. The render sees only the staged tree** (blocker, both reviewers; S1). T12 mounted the whole repository at `/work`, so a path such as `../../../../tree/k8s/base` resolved to the staged base inside the guard, while in Argo CD it resolves to an unchecked top-level `tree/` in the pull request. Both reviewers reproduced it; the security reviewer rendered `privileged: true`, `hostNetwork: true` and an attacker image through it.
  - `check-tree` mounts the stage read-only at its own path, with the tooling (`make/`, `deploy/k8s-tools/overlay-lib.sh`) mounted read-only somewhere the stage cannot reach. Kustomize renders with only the staged `k8s/` tree visible, so a missed case fails closed, as the old `/deploy` mount did.
  - `gitops-kustomization.jq` (or the caller) resolves every list entry against its kustomization's directory and fails any entry that leaves the staged `k8s/` root.
  - Guard cases: an escaping entry in the overlay, an escaping entry in a nested base kustomization, and an entry escaping by exactly one level to the stage root.
- **T23. Plain top-level keys in the overlay** (S2). The duplicate-key text check missed `!!str images:`, `&a images:` and `? images`. Every non-comment, non-indented line of the overlay must start with a plain lower-camel key (`\A[a-z][A-Za-z]*:( |\z)`), with no tags, anchors, quotes, `?` keys or flow forms; then the duplicate check runs. Add guard cases for the three forms.
- **T24. Every head string in a message goes through `show`** (S3, general minor), including `kind` and `metadata.name` in `gitops-render.jq`, and the same in the other jq programs.
- **T25. Case variants of kustomization keys fail** (S4). Any top-level key that matches a known kustomize field case-insensitively but not exactly (`RESOURCES`, `SecretGenerator`) fails. Add cases.
- **T26. A failed `check-kustomization` fails the tree check** (S5), even when it prints no `ERR` line.
- **T27. The case name is checked before `rm -rf`** (S6), in `gitops-guard-test.sh`.
- **T28. Readable cases** (general minor). `cases.json` becomes several pretty-printed files, one per rule group (`deploy/k8s/testdata/gitops-guard/cases/*.json`), each under 500 lines. Long YAML bodies move to files under `overlays/` or `files/`.
- **T29. Small fixes** (general minors):
  - the stale `KUBECTL_IMAGE` comment in `gitops-guard.sh`
  - the unused `$overlay_label` in `rate-limit-guard.jq`
  - CLAUDE.md lists every remaining text check (comment markers, the overlay text-reading agreement, the versions.mk repository check, extra-file and `.argocd-source*` checks)
  - the deletion counts in `fixture-map-final.md` reconciled with the task 2 report
  - ADR 0014 names the T22 mount rule
- **Recorded, no change:** `make/` grew from 2098 to 2397 lines (35 → 32 files) for the stricter rules, while `deploy/k8s/testdata/` shrank by about 14k lines. The reviewer judged the jq rules clear and traceable.

### Review round 2 amendments (2026-12-07)

Both reviewers approved round 2 (`review-r2.md`, `security-review-r2.md`). The orchestrator fixed the remaining minors:
- **T30. Only exact kustomize field names pass** (R2-1). Go's `encoding/json` folds Unicode, so `reſources:` (U+017F) is read as `resources`, and an ASCII-only case check misses it. A key that matches a field only after ASCII case folding keeps the T25 message; any other key outside the field list fails as "is not a kustomize field". Added the case `bad-kustomization-key-unicode-fold`.
- **T31. Fixture names and paths are checked** (R2-2). `gitops-guard-test.sh` validates every fixture file name (`overlay_sed_file`, `overlay_text`, `files_from` values), every path it writes (no absolute path, no empty or `..` segment) and the `trust_sed` file names before building a case.
  - Residual: sed scripts in the case files are the repository's own reviewed fixtures, and they run in a container where only `build/gitops-guard-cases` is writable.
- **Residual** (general reviewer): no fixture exercises the T22 mount layer alone, because the containment rule always fires first. Only the reviewers' probes show it working (`fesc1`: `lstat /stage/tools`).
