# Release and rollback

How a change reaches the cluster and how to take it back. Design reasons: `docs/adr/0014-supply-chain-and-gitops.md`. Threats: "Supply chain and delivery" in `docs/threat-model.md`. This page describes the kind setup (`make gitops-up`) and, in the section "The public server", what differs there; the cloud overlay is slice 6c.

## Release

A release is the merge of a digest pull request.

1. A merge to `main` that changes more than `deploy/k8s/overlays/gitops/` and `deploy/k8s/overlays/public/` publishes. `publish` runs once on an x86 runner and once on an Arm runner: each builds, scans and pushes the three images for its platform (tag `sha-<commit>-<arch>`) and makes their SBOMs. `index` joins each pair into one image index (tag `sha-<commit>`), attests provenance on the index and each SBOM on its platform manifest, signs the index and verifies the result. Then `bump-digests` and `open-digest-pr` open the pull request `gitops/bump-images` ("Deploy <source commit>") that changes the three `digest:` lines (index digests) and `# source-commit:` in `deploy/k8s/overlays/gitops/kustomization.yaml` and, the same way, in `deploy/k8s/overlays/public/kustomization.yaml`.
2. The pull request runs `ci`, `cluster-e2e`, `public-e2e` and `gitops-verify`. Because it changes only those two folders, `cluster-e2e` runs in `gitops` mode (`make cluster-up deploy-gitops cluster-e2e`): the overlay is applied as Argo CD would apply it, with the images pulled from GHCR by digest. Any other pull request runs `cluster-e2e` in `local` mode. A failure of the mode step fails the job.
3. After the code owner approves and merges, the Application `shop` (tracks `refs/heads/main`, path `deploy/k8s/overlays/gitops`) polls every 60 s, so it shows `Synced` to the new revision within about 60 s. The rollout is complete within about 5 min (CNPG, Keycloak and the API roll in order).
4. Check with `make gitops-status`. It prints the sync status, health and synced revision, then compares the images in Argo CD's render of that revision with each shop Deployment's pod template (compared per Deployment, by name and image), and requires every `rollout status` to be complete. It exits 1 on a mismatch or an unfinished rollout. When the local `origin/main` differs from the synced revision it prints a note instead of failing: run `git fetch` or wait for the next poll. `make gitops-sync` asks Argo CD to refresh now.

The UI is at http://argocd.localhost:8088 (anonymous, read-only).

## Roll back

Fast path: a pull request that restores the previous overlay.

1. `git revert` the digest pull request's merge commit on a new branch. Both overlay files now hold the old digests and the old `# source-commit`. `make k8s-public-guard` requires them equal. If the reverted pull request is older than the public overlay, it changed only `gitops`: edit `overlays/public` by hand to match.
2. Add a line `# rollback-to: <old commit>` to both overlay files, equal to their `# source-commit`. Without it `gitops-verify` fails: a head `source-commit` must descend from the base's (the descent check), and an older commit does not. The line makes the rollback visible in the diff.
3. Open the pull request. It is reviewed like any other: `gitops-verify` checks that the old digests are still signed and attested by `main`'s workflow for that one commit; `cluster-e2e` runs in `gitops` mode. Merge it; Argo CD syncs it as in a release.
4. Revert the bad code on `main` as well, in a normal pull request. The next push that changes code publishes `HEAD` and opens a digest pull request, which would redeploy the bad code otherwise (threat model R82). A revert of the overlay alone is not a rollback of the code.

A digest published before images were built for two platforms (slice 7a-1) is a single x86 manifest. A rollback to it is valid and passes `gitops-verify`, but it cannot run on Arm. Slice 7b removes that acceptance, once the overlay holds an index.

Never `kubectl set image` (or edit a Deployment) in gitops mode: `selfHeal` undoes it within seconds, and the change is invisible to review. Old signatures stay valid, so a rollback to an old digest is accepted by the checks; the reviewer is the control (R82).

Keycloak migrates its own database forward and never back. Its `import` init container does this at the first start after an upgrade (ADR 0006). Returning from 26.8.4 to 26.8.2 was tested and works; test each later pair before you rely on it. If the old version cannot use the newer schema, restore a backup in the cloud, or recreate `keycloak-db` in kind and on the public server.

Argo CD never deletes the CNPG `Cluster` objects `shop-db` and `keycloak-db`: both carry `argocd.argoproj.io/sync-options: Prune=false,Delete=false`, so neither a pruning sync nor deleting the Application (`make gitops-down`) removes the databases. An overlay that drops that annotation fails the gitops guard.

## The public server

Argo CD there tracks `deploy/k8s/overlays/public` on `main` (`docs/server-runbook.md`). The same Deploy pull request releases to it. Differences from kind:

- **A manifest change reaches the server when the code merges, before the new images.** The digests change only with the Deploy pull request. Every manifest change must work with the images already running.
- The job `public-e2e` also runs on the Deploy pull request, with the published Arm images.
- There is no admission control. `gitops-verify` is the check of signatures, so it must be a required check.
- A digest from before slice 7a-1 is x86 only and cannot run on an Arm server. Do not roll back past it there.
- Argo CD does not update k3s, Envoy Gateway, CloudNativePG, cert-manager, Argo CD or `deploy/server`. Those are applied by hand on the server.
- Database migrations follow the same rules below. There are no backups, and a rebuild starts with empty data.

The server does not exist yet, so none of this has run for real.

## Database migrations

Flyway runs when an API pod starts, so a rollout can meet three schema states: old code on a new schema, new code on an old schema (the first pod after a deploy), and both at once during a rolling update. Every migration must therefore be compatible with the code of the release before it: expand, migrate the code, contract one release later.

- **Old code on a newer schema is allowed.** `spring.flyway.ignore-migration-patterns` is `*:future,repeatable:missing` (`services/api/src/main/resources/application.yaml`), so a rolled-back API starts against a database that holds migrations it does not know. That is the only reason a code rollback can leave the schema alone.
- **Applied migrations never change.** `make migration-lint` fails on an edited, deleted or renamed `V*` file, a new version not above the base's highest, a `V*`, `U*` or `B*` file outside `db/migration/`, a Java migration, and a change to a `spring.flyway.locations` line. It compares with `MIGRATION_BASE` (default `origin/main`, via `git merge-base`) and runs in `make lint`.
- **Contracting steps need a marker.** A new migration that drops a table, column, schema, index, constraint, view or type, renames anything, sets a column `NOT NULL`, changes a column type, or adds a `NOT NULL` column without a `DEFAULT` must carry the whole line `-- contract: expanded in V<m>`, where `V<m>` is a migration already at the base. The lint reads SQL with whole-line `--` comments and `/* */` blocks removed. It guards against mistakes, not malice: dynamic SQL (`DO $$ ... EXECUTE`) evades it.
- **Backfills run in batches.** The API pool sets `lock_timeout=3s` and `statement_timeout=5s`; a statement that needs longer starts with `SET LOCAL lock_timeout` and `SET LOCAL statement_timeout` inside its transaction, and touches a bounded number of rows per statement.
- **Two pull requests that add the same `V<n>` pass the lint separately** and break Flyway on `main`. The ruleset option "Require branches to be up to date before merging" prevents it (`tests/manual/README.md`).

Worked example on `orders`: replace the free-text `shipping_note` column with `delivery_note` (illustrative; not in the schema).

| Release | Migration | Code |
|---|---|---|
| 1 expand | `V12__orders_delivery_note.sql`: `ALTER TABLE orders ADD COLUMN delivery_note text;` (nullable, no default: no rewrite, no marker needed) | Writes both columns; reads `shipping_note` |
| 2 backfill | `V13__orders_delivery_note_backfill.sql`: batches of `UPDATE orders SET delivery_note = shipping_note WHERE id IN (SELECT id FROM orders WHERE delivery_note IS NULL AND shipping_note IS NOT NULL ORDER BY id LIMIT 1000)`, each preceded by `SET LOCAL statement_timeout = '30s'`; repeat until no row is left | Still writes both; reads `delivery_note`, falling back to `shipping_note` |
| 3 switch | none | Reads and writes only `delivery_note` |
| 4 contract | `V14__orders_drop_shipping_note.sql`, first line `-- contract: expanded in V12`, then `ALTER TABLE orders DROP COLUMN shipping_note;` | No reference to `shipping_note` |

Rolling back release 3 or 4 is safe for the data: release 3's code still works on the expanded schema, and the contract migration only runs once nothing reads the old column. Rolling back after release 4 needs a new expand migration that re-adds the column; do not edit `V12` to `V14`.

## Secret rotation in gitops mode

Secrets are never in Git and Argo CD never applies them (the AppProject does not whitelist Secret), so the gitops overlay has no secrets-hash annotations and a changed secret does not restart anything by itself.

1. `make secrets` adds missing keys to `.cache/secrets/shop.env`; to rotate a value, edit that file locally (never print or commit it).
2. Re-run `make gitops-up` (it applies the Secrets again and is idempotent), or `make deploy-gitops` on a cluster without Argo CD.
3. Restart the consumers: `make kubectl ARGS="-n shop rollout restart deploy/api"`, and the same for `deploy/keycloak` when its Secrets changed. Watch with `make gitops-status`.

## Switching between `make deploy` and Argo CD

They exclude each other. `make deploy` refuses when Argo CD manages the cluster, and `make gitops-up` refuses over a `make deploy` stack (that stack's `imagePullPolicy: Never` fields stay, because Argo CD's server-side apply does not remove fields another manager owns). Go back with `make gitops-down` then `make deploy`, or start clean with `make cluster-down cluster-up gitops-up`. `gitops-up` also refuses while the `obs` stack is installed (memory) unless `ALLOW_BOTH=1`. After `deploy/gitops/`, `deploy/k8s/base/namespace.yaml` or `deploy/k8s/components/kind/envoy-proxy.yaml` change on `main`, re-run `make gitops-up`: Argo CD never syncs those files.

## Changing what Argo CD may apply

The AppProject (`deploy/gitops/project.yaml`) lists the allowed kinds, and the gitops guard reads it from the checkout that runs the guard (`main`'s tooling and `main`'s files), not from the pull request. A pull request that renders a new kind therefore fails the guard until a separate, earlier pull request has added the kind to `project.yaml`, and the owner has re-run `make gitops-up` to apply it. Do the same for a new workload image (the guard binds each image to its workload). The Argo CD route, AppProject, Application and values files follow the same rule: they are parsed by Helm and checked by `make gitops-trust-check` with `main`'s tooling. Removing a route endpoint is one pull request; adding one needs an earlier pull request that changes the pinned set. Generally, changing the allowed shape of a checked file takes two pull requests: tooling first, accepting both the current and the intended file, then the file. The raw `{{` grep also blocks a literal `{{` in config such as notification templates.

## Changing a value the guards pin

`gitops-verify` checks a pull request's manifests with `main`'s guards, so a pull request that changes a manifest and the guard rule that pins it (for example a container command in `make/public-workload-lib.jq`) always fails that check. Use two pull requests: the first lets the guard accept exactly the old and the new value, with fixtures, and changes no manifest; the second changes the manifest and removes the old value and adds a fixture that refuses it. Do not use the owner override for this: `gitops-verify` is the only check of signatures on a pull request. Where an override is unavoidable (see below), first read in the job log that the step "Verify the proposed digests and check the overlay with the gitops guard" passed.

## Argo CD upgrades

`ARGOCD_CHART_VERSION`, `ARGOCD_CHART_SHA256` and `ARGOCD_IMAGE` in `deploy/versions.mk` are bumped together by hand, in one pull request (Renovate is disabled for the image because quay.io gives no release dates for the age gate, and it cannot update the chart digest: it is a separate variable). Set `ARGOCD_IMAGE` to the chart's `appVersion` tag and its digest. Set `ARGOCD_CHART_SHA256` to the `digest` the argo-helm `index.yaml` lists for the version (`make argocd-chart` downloads the chart from the index's release-asset URL into the cache and refuses it on a digest mismatch; `gitops-up` installs from that checked file). Keep the 7-day release-age gate, then run `make argocd-config-update` and review the printed render diff of `deploy/gitops/argocd-config.expected.yaml`. Commit the pins and the regenerated file together, in one pull request. `gitops-verify` validates the head's four pins (`ARGOCD_CHART_VERSION`, `ARGOCD_CHART_SHA256`, `ARGOCD_IMAGE`, `ARGOCD_REDIS_IMAGE`) with `deploy/k8s-tools/head-argocd-pins.sh`: exactly one `NAME := value` line each, bash-regex checks, image repositories as on `main`, and each tag resolved in the registry to the pinned digest. It then passes those pins to the base's `argocd-config-check`, which renders the head's values against the head's expected file, and writes a base-to-head pins table and the expected-file diff to the job summary, so the reviewed diff is the control (code-owner review). A downgrade fails: rolling Argo CD itself back needs an owner override. A Helm-version bump in `k8s-tools` that changes the render cannot pass the base's check either and needs an owner override (residual). The same one-pull-request rule applies to any change to `argocd-values.yaml` (which may not contain `{{` or `}}`, `extraObjects`, or metrics, ServiceMonitor or PrometheusRule settings; it is read with Helm's own loader), to Renovate chart pull requests (add the digest by hand), and to the Redis image, since each changes the render. Then run `make cluster-up gitops-up gitops-status` and check the Argo CD memory requests stay under 640 MiB (`make gitops-memory`).
