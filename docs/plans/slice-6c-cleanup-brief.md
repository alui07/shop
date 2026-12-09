# Slice 6c clean-up brief: cloud guard restructuring

Branch `slice-6c-cloud` (PR #27 open). Source: the owner's code-quality review of 2026-12-08 (findings 1 to 5, in the conversation, summarised under Problem). Read first: `CLAUDE.md`, `slice-6c-brief.md` (amendments E1 to E42 are the security contract this clean-up must keep), `chore-thermo-nuke-brief.md` (T1 to T31: the parse-then-check model).

This is a refactor of the slice-6c guard tooling. **No security property of E1 to E42 may be lost.** Every rule that is deleted is either covered by the expected file (a reviewed, committed snapshot) or by a rule that stays; the disposition table below says which. High-risk slice: two challengers, two reviewers (second security-only).

Standing rules for every agent: as in `slice-6c-brief.md` (Makefile only, containers, `sg docker -c`, no git writes, 500-line files, scratch under `build/reports/slice-6c-cleanup/`, no secrets, parsed YAML only, never edit `deploy/k8s/base/gateway.yaml` or `deploy/k8s/base/network-policies*.yaml`).

## Problem

1. `make/cloud-render.jq` checks most objects four ways at once: the expected file `make/cloud-render.expected.json` (E33: every object except a value-checked list), comparisons with base (`object_set_problems:89-90`, `gateway_problems:221`, `route_problems:238`, `misc_problems:245`; ADR 0015 says comparing with base was rejected), constants written into the jq (`listener()`, `hsts_filter`, the Certificate object, the ExternalSecret `target` and `secretStoreRef`, the Keycloak commands), and property rules over objects the expected file already pins. The value-checked list is inconsistent (the Certificate is out "to check hosts by value", but the Gateway and HTTPRoutes with the same hosts are in; the EnvoyProxy is out only to be compared with a second expected file). A change to a host or route must be made in up to four places.
2. When kustomize fails, `check_cloud` writes a fake empty render and realm and runs the whole render program with `$only` just to reach `kustomization_problems`.
3. The `versions.mk` grammar (E41, E42) is a repo-wide make concern living in `make/cloud-guard.sh`. The cloud and Calico commands live in `make/gitops-yaml*.sh`, whose names no longer fit. `CLUSTER_PINS_FILTER` is jq inline in the Makefile.
4. Smaller: `cloud_wrapper` returns an error as a JSON string unquoted with `sed`; `isolated_tools` rotates positional parameters around a `--`; `read_realm` runs eight jq processes; `check_calico` sits under `check_cloud`'s comment.
5. `cloud-render.jq` has 63 lines over 200 characters (max 363).

## Goal

Same verdict on every real input and every attack the 6c fixtures and probes cover, with: one record of exact content (the expected file), property rules only where a property must hold even after a reviewer regenerates the expected file, no base render, no `$only`, tooling files named for what they do, and readable jq.

Out of scope: any change to `deploy/` manifests, the realm, the Dockerfile, app code, the gitops guard's rules, the obs policies; new rules.

## Design

### D1. The expected file is the only record of exact content

`make/cloud-render.expected.json` holds **every object of the cloud render**, with only each Deployment container's `image` and `env` removed (those have their own rules: digests bound to workloads, the env allow-list). The Certificate, ConfigMap `db-ca`, the EnvoyProxy and both egress policies join it. Deleted: `checked_by_value`, `make/cloud-envoyproxy.expected.json` and the `$envoy` argument.

Shape: generic, not hand-grouped: `{<kind>: [objects of that kind sorted by metadata.name]}` for every kind present, so a new kind or a duplicate object is simply a difference. The mismatch message names the kind (`"<kind> objects differ from make/cloud-render.expected.json …"`). Regenerated with `make cloud-guard-expected-update`; review the diff.

The `db-ca` residual of E38 (content is a free template value) closes: the PEM is now pinned like everything else.

### D2. No base comparison, no base render

Every comparison with base goes (ADR 0015: "Rejected: comparing with base"), and with it the `$base` argument and the base kustomize run and parse in `check_cloud`. The object set (E3's deleted/added/modified lists) is fixed by the expected file, so `deleted`, `added`, `modified` and the want/have logic go. "Object produced twice" stays implicit (two objects differ from one).

### D3. Rule disposition

Kept rules are **properties**: they hold for any expected file a reviewer might regenerate, and they relate parts the snapshot does not hold (env, digests, realm) to parts it does. Constants that only restate the snapshot go.

| Rule today | Disposition |
|---|---|
| `malformed` | keep |
| `kind_problems` (E3 pair allow-list) | keep: no `EnvoyPatchPolicy`, RBAC, `Job` even after regeneration |
| `namespace_problems` | keep |
| `object_set_problems` | delete (D2; set fixed by D1) |
| `expected_problems` | keep, generic (D1) |
| `workload_problems`: no `args` | keep |
| `workload_problems`: exact import and start commands (E5, E36) | delete: commands are in the snapshot. `start_command` and `import_command` constants go |
| `env_problems`, `entry_problem`, `env_rules`, `realm_rules` | keep (env is not in the snapshot) |
| `realm_problems`, `smtp_resolved_problems` | keep (realm is not in the snapshot) |
| `host_problems` (R4, R67, E26) | keep |
| `es_problems` | keep the properties: spec keys exactly `data, refreshInterval, secretStoreRef, target`; `secretStoreRef` kind `SecretStore` named `cloud` (D97); `target == {name: metadata.name, creationPolicy: Owner}`; data entries exactly `{secretKey, remoteRef: {key: shop/…}}` without `.`/`..` segments; secretKey unique. Delete: top-level and metadata key checks, `refreshInterval == "1h"` (snapshot) |
| `store_problems` | keep: exactly one `SecretStore` `cloud`; one provider of `aws, gcp, azurekv, vault`; no key matching `secret`. Delete the metadata key check |
| `secret_problems` (E8) | keep |
| `image_problems` | keep |
| `word_problems` | keep. The `${` exemption becomes positional: strings inside `command` of the `keycloak` Deployment's containers (pinned by the snapshot), instead of equality with the deleted constants |
| `privilege_problems` (E18) | keep |
| `gateway_problems` | replace by properties: every listener `HTTPS`, 443, `tls.mode: Terminate`, `certificateRefs` exactly one `kind: Secret` without `namespace` whose name is some Certificate's `secretName`, `allowedRoutes.namespaces.from: Same`, a hostname; the set of listener hostnames equals `{origin host, issuer host}`; every Certificate's `issuerRef.kind` is `ClusterIssuer` and its `dnsNames` cover every listener hostname. Delete `listener()`, the base comparison, the exact Certificate object, the `infrastructure` constant |
| `route_problems` | replace by properties: every HTTPRoute's `parentRefs` name the Gateway with a `sectionName` of an existing listener; its `hostnames` are exactly that listener's hostname; every rule with `backendRefs` has exactly one `ResponseHeaderModifier` filter whose `set` is exactly one `Strict-Transport-Security` with `max-age=N; includeSubDomains`, N ≥ 31536000. Delete `hsts_filter`, `rules_without_hsts`, the base comparison |
| `misc_problems`: EnvoyProxy | replace by: exactly one EnvoyProxy, `shop-proxy`, the Gateway's `infrastructure.parametersRef` names it, `envoyService.type: LoadBalancer` and `externalTrafficPolicy: Local` (A27); everything else via the snapshot |
| `misc_problems`: Services ClusterIP | keep |
| `misc_problems`: Namespace | keep the six PSA labels and `policy.sigstore.dev/include: "true"`; delete the base comparison |
| `misc_problems`: `db-ca` shape | delete (snapshot, D1) |
| `np_problems` and helpers (D87, E11, E25, E34) | keep as they are; tidy only |
| `kustomization_problems` (E6) | move to its own program (D4) |

### D4. Kustomization rules on their own

New `make/cloud-kustomization.jq` holds today's `kustomization_problems` unchanged in meaning, run on the parsed committed `overlays/cloud/kustomization.yaml` every time, before and independent of the render. `$only`, the fake `render.json`/`realm.json` on the kustomize-failure path and the optional third argument of `cloud_render_check` go. When kustomize fails, the guard prints the kustomize error and the kustomization rules' errors, nothing else.

### D5. Tooling layout

- **Shared container helpers.** Move `json_line`, `stage_input`, `helm_documents`, `parse_documents`, `parse_single_document`, `report_stderr`, `parse_into`, `run_jq` out of `make/gitops-yaml-tools.sh` into a sourced `make/yaml-lib.sh` (POSIX sh, no behaviour change). The text checks named in CLAUDE.md stay in `make/gitops-yaml-tools.sh`.
- **Cloud tooling.** New `make/cloud-yaml-tools.sh` (inside the container: `check-cloud`, `render-check`, the wrapper, `read_realm`, the expected-file writer) sources `yaml-lib.sh` and `deploy/k8s-tools/overlay-lib.sh`. `make/cloud-guard.sh` runs it directly (it already owns the host side: paths, stage, update). `check-cloud`, `cloud-render-check` and `check-calico` leave `gitops-yaml.sh` and `gitops-yaml-tools.sh`, which return to gitops-only (plus D5's shared pieces).
- **One generic single-document check.** `check-calico` is replaced by a generic command of `make/yaml-lib.sh`'s entry, for example `yaml-check-single <jq program> <file>` (parse_single_document, then run_jq), used by `calico-pins-check`. The implementer may reuse it for `check-kustomization` if that keeps the T22 mount model; otherwise leave that one alone.
- **Host-side runner.** `safe_name`/`safe_input`/`safe_output`, the `docker run` line and `print_errors` that both `gitops-yaml.sh` and the cloud guard need go into a sourced host file (for example `make/tools-run.sh`). `isolated_tools` becomes a plain function whose callers pass their own `-v` options, the image and the command in one list (`docker run` accepts `-v` before the image), so no `--` scan or parameter rotation. T22 is kept: each isolated run mounts only its stage, its inputs and the tooling, read-only (the cloud output directory writable as today).
- **`cloud_wrapper`** emits its result with `jq -r` (the wrapper as `tojson`, or the `ERR` line as plain text); no `sed` unquoting.
- **`read_realm`** computes `escape`, `placeholders`, `exact` and the resolved fields in at most two `jq -Rs`/`jq` passes besides the `--stream` duplicate scan; same output object, same E32/E37 behaviour.
- **`CLUSTER_PINS_FILTER`** moves to `make/cluster-pins.jq`, run with `jq -r -f`; the Makefile keeps only the call.

### D6. `versions.mk` grammar as its own target

New `make/versions-lint.sh <versions file>` with the E41/E42 checks (line grammar, pin suffixes, each name once, no `MAIN_REF`), unchanged in meaning; target `versions-lint` in a new `make/versions-lint.mk` (included by the Makefile), a prerequisite of `k8s-lint` so `k8s-lint` still covers it, plus fixtures under `deploy/testdata/versions-lint/` run by `make/run-fixtures.sh` (target `versions-lint-test` in `lint`). The cloud guard keeps the E39/E40 Keycloak recipe checks (folder, Dockerfile bytes, the one `KEYCLOAK_IMAGE` line, its repository and digest, equal to `MAKE_KEYCLOAK_IMAGE` for `deploy/`), and calls `make/versions-lint.sh` on `<deploy dir>/versions.mk` too, so a probe copy under `build/` is still checked (E40 depends on the grammar).

### D7. Readability

No line of a changed `.jq` or `.sh` file over 160 characters (generated files and fixture JSON excepted). Files under 500 lines; split `cloud-render.jq` by topic into included modules (for example `cloud-env-lib.jq`, `cloud-net-lib.jq`) if needed. Comments keep their amendment IDs.

### Rejected alternatives

- **Renaming `gitops-yaml*.sh` to `k8s-yaml*.sh`.** Fewer files, but every doc, CLAUDE.md's text-check paragraph and the 6b trust paths name them; the split keeps the gitops files and CLAUDE.md accurate.
- **Expected file only, no property rules.** Regeneration is reviewed, but the properties are the security policy a reviewer checks the diff against; keeping them in code means a bad regeneration still fails.
- **Keeping the base render for "object differs from base" messages.** Superseded by E22 and E33.

## Work split

- **Task 1 GUARD (Sonnet).** Owns `make/cloud-render.jq` (and any new `make/cloud-*-lib.jq`), `make/cloud-expected-lib.jq`, `make/cloud-expected.jq`, new `make/cloud-kustomization.jq`, `make/cloud-render.expected.json` (regenerated), deletes `make/cloud-envoyproxy.expected.json`; `make/cloud-guard.sh`, `make/cloud-guard.mk`, `make/cloud-guard-test.sh`, new `make/cloud-yaml-tools.sh`, `make/yaml-lib.sh`, `make/tools-run.sh`, `make/gitops-yaml.sh`, `make/gitops-yaml-tools.sh`, `make/calico-pins.jq`; `deploy/k8s/testdata/cloud-guard/**`. Removes the E41/E42 block from `cloud-guard.sh` and calls `make/versions-lint.sh` (Task 2's interface: `sh make/versions-lint.sh <file>`, exit 0 or messages prefixed `versions-lint:` on stderr and exit 1). Moves the versions-grammar tree cases out of `tree-cases.json` (Task 2 re-creates them). Updates the cases whose expected text changes; deletes cases of deleted rules only when D3 says the snapshot covers them, and turns each into a case proving the snapshot (or a kept rule) rejects the same edit.
- **Task 2 PLATFORM (Sonnet).** Owns `Makefile` (include, `calico-pins-check` call to Task 1's generic check, `cluster-pins-check` via `make/cluster-pins.jq`, `lint`/`k8s-lint` prerequisites), new `make/versions-lint.sh`, `make/versions-lint.mk`, `make/cluster-pins.jq`, `deploy/testdata/versions-lint/**`. Calico: Task 1 provides the generic single-document check and writes its exact command line in `build/reports/slice-6c-cleanup/contract.md`; Task 2 wires `calico-pins-check` to it last (it starts with versions-lint and cluster-pins).
- **Task 3 DOCS (orchestrator, after 1 and 2).** README, `tests/README.md`, ADR 0015, `docs/cloud-guide.md`, `docs/threat-model.md` (G24 names `cloud-envoyproxy.expected.json`; the `db-ca` residual), `slice-6c-brief.md` amendment pointer, STATUS.

## Test plan

- Before any edit: `make cloud-guard-test gitops-guard-test k8s-cloud-guard` and save the case list with verdicts (`build/reports/slice-6c-cleanup/before/`).
- `make cloud-guard-expected-update`, review the diff: the only additions are the five formerly value-checked objects and the regrouping.
- `make cloud-guard-test`: every good case passes; every bad case fails (new message text allowed only where D3 changes the rule); a table `before → after` per changed case.
- Bite: for each kept property in D3, edit the expected file and the render together (a reviewer-blessed bad regeneration) and show the property still fails: listener `HTTP`, HSTS max-age 300, EnvoyProxy `Cluster`, an `ipBlock` /8, a `Secret` object, `args`, `privileged`, a `SecurityPolicy` kind, `dataFrom`, store `ClusterSecretStore`.
- `make versions-lint versions-lint-test calico-pins-check envoy-gateway-pin-check gitops-guard-test k8s-gitops-guard k8s-lint` green; `gitops-guard-test` still 6g/131b with unchanged messages.
- Integration (orchestrator): `make -k ci`; `make cluster-up deploy cluster-e2e` (only `cluster-pins-check` changes on the cluster side; CI runs it anyway).

## Risks and open questions

1. **A deleted constant was load-bearing in a way the snapshot is not**, for example a rule that also reads env (hosts) or that a fixture proved against a base-only edit. The challengers check D3 row by row against E1 to E42 and the review-round probes.
2. **Snapshot strictness on template values.** The `db-ca` PEM, hosts and egress addresses are now pinned, so a real deployment regenerates the expected file (already true for routes and the Gateway since E33). The guide says so.
3. **Fixture churn.** About 430 bad cases; many expect messages of deleted rules. Each must keep failing, now through the snapshot or a kept property.
4. **T22 mount model** must survive the runner change; a probe that climbs out of the stage still fails.

## Amendments

Amendments override the body. G = general challenge (`build/reports/slice-6c-cleanup/challenge.md`), S = security challenge (`security-challenge.md`), both 2026-12-08. All findings accepted; G-M7 replaces S-m4's permanent bite cases (see K12).

### Rules kept that D3 deleted

- **K1. Keycloak commands (G-M1, S-M4; E5, E36).** Keep `start_command`, `import_command` and both equality checks. The `${`/`$(` exemption in `word_problems` stays equality with those two strings (no positional exemption).
- **K2. EnvoyProxy (G-M2, S-M2; E4).** Keep `make/cloud-envoyproxy.expected.json`, hand-maintained and never written by `--update`, and the equality check. The EnvoyProxy stays out of the regenerated snapshot; the comment on the exclusion says why (a regeneration must not be able to bless `bootstrap`, `patch`, `extraArgs`, `env`, `mergeGateways` or a query-string log format).
- **K3. Hosts bound to routes (S-M1, G-M3; R4).** The route whose backends are Service `keycloak` has `hostnames == [issuer host]`; every other route with backends has `[origin host]`. Every HTTPRoute has exactly one `parentRefs` entry with keys exactly `name` (`shop`) and `sectionName` (a listener whose hostname equals the route's). Exactly one Gateway, `shop`; its listeners are checked as D3 says, with `allowedRoutes` exactly `{namespaces: {from: Same}}` and `certificateRefs` entries with keys exactly `kind` and `name` (S-m2, G-m3).
- **K4. Certificate (S-M3, G-m3).** Every Certificate's spec keys are exactly `secretName, dnsNames, issuerRef`; `dnsNames` as a set equals the listener hostnames; `issuerRef.kind` `ClusterIssuer`.
- **K5. HSTS filter (S-m2, G-m3).** The filter has keys exactly `type, responseHeaderModifier`; `responseHeaderModifier` keys exactly `[set]`; `set` exactly one entry with keys `name, value`.
- **K6. Namespace (S-M5).** Exactly one Namespace, `shop`, with the six PSA labels and `policy.sigstore.dev/include: "true"`.
- **K7. No `envFrom` (G-m8, E1)** on any container, beside "no `args`".
- **K8. What replaces E3's "must be deleted" list (G-m7).** The snapshot: a base policy such as `api-to-db` coming back is an expected-file difference. Recorded in ADR 0015.

### Tooling

- **K9. One implementer (G-M6).** Tasks 1 and 2 merge into one GUARD task (Sonnet) owning every file of both; docs stay with the orchestrator. Order inside the task: (a) `make/yaml-lib.sh` and `make/tools-run.sh` extracted with gitops behaviour unchanged (`gitops-guard-test` 6g/131b, same messages); (b) `make/cloud-yaml-tools.sh` and the cloud guard moved onto them, `make/versions-lint.sh` created and called; (c) the expected-file shape, then `make cloud-guard-expected-update`; (d) rules per D3 and K1 to K7; (e) fixtures; (f) `calico-pins-check` rewired to the generic check, then `check-calico` deleted; `cluster-pins.jq`.
- **K10. Generic check contract (G-M4, G-m6).** `make/yaml-lib.sh` is sourced only. A message prefix variable set by the caller keeps every gitops message byte-identical (`gitops-yaml:`). Helpers use the caller's `$scratch`; `stage_input` must not replace a caller's `trap` (one cleanup per process). The generic single-document check is a command of a small host script (for example `make/yaml-check.sh <label> <jq program> <file>`, running `make/yaml-check-tools.sh` in the container with the repo read-only and `--network none`); `calico-pins-check` calls it with label `calico-pins-check`.
- **K11. CLAUDE.md (G-M5).** Owner approved 2026-12-08: the `---` check moves with `parse_single_document` into `make/yaml-lib.sh`; the orchestrator changes CLAUDE.md's Known-traps sentence to name `make/yaml-lib.sh` too, and ADR 0014 where it names the file. No text check is added or changed.
- **K12. Proof of properties (G-M7 over S-m4).** The render program prints every problem and `run-fixtures.sh` matches the expected text anywhere, so a render case expecting a property's own message proves it fires even when the snapshot also differs. Each kept property in D3 and K1 to K7 has such a case, including S-M1 (hosts swapped through env only: a render case editing env alone, which leaves the snapshot equal) and S-m2 (`remove` sibling).
- **K13. versions-lint wiring (S-M6, G-m1, G-m2).** Keep `bad-versions-makeflags` and `bad-versions-target-specific` as cloud-guard tree cases; the guard fails when `versions-lint.sh` fails. `versions-lint-test` cases are a TSV list of sed edits of the real `versions.mk` (no `*.yaml` fixtures). The symlink check covers `<deploy dir>/versions.mk` (S, older gap).
- **K14. kustomize-failure path (S-m1).** Always print a fixed `ERR kustomize failed on the cloud overlay` line plus stderr; keep `rm -f render.yaml` and the host-side render-exists check; run `cloud-kustomization.jq` on the staged copy.
- **K15. T22 (S-m3).** The shared runner sets `--network none`, read-only mounts and the tooling mounts itself; callers pass only their extra mounts. Add a tree case where the staged base climbs to `/work` and fails.
- **K16. Messages (S-m5).** The generic expected-file message passes the kind through `show`.
- **K17. Line length (G-m5).** D7's 160-character limit applies to new and touched lines only.
- **K18. Realm passes (G-m9).** If `read_realm` uses `fromjson`, a realm holding two JSON values now fails (stricter); add a fixture and record it.
- **K19. Wording (G-m10).** The `db-ca` residual moves to the expected-file review (not "closes"). `make/render-json.sh` keeps using `gitops-yaml.sh` (it stays the k8s YAML runner for gitops and render-json). `bad-base-remote-resource` may get new expected text.

### Review round 1 (2026-12-08; R = `review-r1.md`, SR = `security-review-r1.md`, both CHANGES REQUESTED; all findings accepted)

- **K20. Binary bytes in `versions.mk` (SR-M1).** GNU grep treats a file with a NUL as binary and prints no lines, so the grammar check passed while make still read `MAKEFLAGS := -i` after the NUL (reproduced; older than the clean-up). `versions-lint.sh` first rejects any byte outside printable ASCII, tab and newline (`LC_ALL=C`), and runs every grep with `LC_ALL=C grep -a`. Cases with a NUL and a `\377` byte, written without sed (for example a `printf` in the case builder, keyed by a case column).
- **K21. jq failures always visible (SR-m1).** `run_jq`, `read_realm` and `cloud_wrapper` print a fixed `ERR <label> failed` line whenever jq exits non-zero, besides its stderr, so a killed jq with empty stderr can never end in `cloud guard ok`.
- **K22. Backend-level filters (SR-m2).** An HTTPRoute `backendRefs[]` entry with `filters` fails (HSTS and header rules live at rule level only).
- **K23. K15 case that can fail (R-M1).** `bad-base-climbs-to-work` climbs to a directory that exists only in the repository (not in the stage) and would render different objects, so it fails with kustomize's missing-path error under isolation and would render (and fail differently) without it; the expected text names the missing path.
- **K24. Readability (R-M2, R-m5).** Re-wrap by hand every comment that breaks mid-sentence and every jq expression split mid-call (`cloud-env-lib.jq` env rules one per line), remove the `# #` lines, and bring new or touched shell, make and Makefile lines to 160 characters or fewer (long `docker run` lines through variables or line continuations).
- **K25. Small fixes (R-m1, m3, m4, m7, nits).** `cloud-guard.mk` comments name the current files and the full snapshot; Namespace messages name the offending Namespace through `show`; `bad-realm-two-json-values` expects the specific message; `cloud-kustomization.jq` reuses `obj`/`arr` from a shared module; rules walking containers use `containers`; SMTP regexes reuse the env-lib value regexes; calico messages show the label once and the repo path; `cloud-guard.sh:2` names E1 to E42; `--update` refuses a stray file in the overlay folder before writing.
- **K26. Recorded deviations (R-m6).** The generic check mounts only the input file and the tooling; `isolated_tools` checks each `-v` option before the image (it no longer rotates parameters); update mode renders without the realm read. `slice-6c-brief.md` points to this brief; STATUS gets a "Changes to the brief" list.
