# Fix: glibc CVE-2026-136270 in the Keycloak base image (branch `fix-keycloak-glibc` from `main`)

Found 2026-12-19: `make -k ci` fails `scan-keycloak` with CVE-2026-136270 (HIGH, glibc privilege escalation in AT_SECURE programs through `OUTPUT_CHARSET`) in `glibc`, `glibc-common` and `glibc-langpack-en` 2.34-290.el9_9; fixed in 2.34-290.el9_9.2. Every PR's `ci` job fails on it, whatever the PR changes. No Renovate PR is open (`gh pr list`, 2026-12-19).

## Evidence

- Current pin: `quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43`, the `26.8.2-4` rebuild (quay.io, 2026-12-07; hand bump recorded in the `deploy/versions.mk` comment).
- quay.io tags (API `/api/v1/repository/keycloak/keycloak/tag/`, read 2026-12-19): `26.8.2` and `26.8.2-5` now point to `sha256:8671e6d0c04be1cbad611282a4f01180c548af08a2b028686b00245e90c24406` (2026-12-14); `26.8.3` and `26.8` to `sha256:d4b6ba7b…` (2026-12-15).
- Pinned Trivy, `--image-src remote --list-all-pkgs`, both digests (2026-12-19):
  - OS packages: 44 in each; the only difference is `glibc`, `glibc-common`, `glibc-langpack-en` 2.34-290.el9_9 → 2.34-290.el9_9.2.
  - Java packages: 515 in each, identical names and versions (same Keycloak 26.8.2 build).
  - Fixable HIGH/CRITICAL: `-4` has CVE-2026-136270 (three glibc packages) and CVE-2026-102554 (guava, accepted in `deploy/keycloak/.trivyignore.yaml` until 2027-02-20); `-5` has only CVE-2026-102554.
- `make keycloak-build scan-keycloak KEYCLOAK_IMAGE=<-5 digest>` (command-line override, no file change): exit 0.

## Goal and scope

Move `KEYCLOAK_IMAGE` to the `26.8.2-5` digest so `scan-keycloak` passes. Out of scope: a Keycloak release upgrade (26.8.3), the guava ignore entry, the realm, and Renovate configuration.

## Design

In `deploy/versions.mk`, replace the digest on the `KEYCLOAK_IMAGE` line (tag stays `26.8.2`) and rewrite the hand-bump comment above it to record this bump: date, the `26.8.2-5` rebuild date, the glibc version and the CVE. Keep the `# renovate:` line and the first comment line unchanged. The line keeps the shape `quay.io/keycloak/keycloak:<tag>@sha256:<digest>` that `make/cloud-guard.sh` (E39, E40) and `make versions-lint` check.

Nothing else names the digest. `docs/`, `README.md` and the `.trivyignore.yaml` statement name `26.8.2`, which stays true.

## Rejected alternatives

- **26.8.3** (`d4b6ba7b…`, 2026-12-15): a Keycloak release change (new jars, possible realm or theme behaviour changes) for a fix that needs only the base. It is 4 days old, so it also falls inside the age window the repo keeps for other images (Keycloak's age gate is optional only because quay.io gives no timestamps). Renovate can propose it later.
- **Trivy ignore entry**: a patched image exists, so accepting the risk is not warranted.
- **`dnf`/`microdnf upgrade` in `deploy/keycloak/Dockerfile`**: the runtime image is UBI micro without a package manager, and `make/keycloak-dockerfile.expected` pins the Dockerfile recipe (E39).

## Work split

- **T1 (deploy):** `deploy/versions.mk` only: the digest and the comment above it.
- Orchestrator: this brief, `docs/plans/STATUS.md`.

## Test plan

1. `make versions-lint` and `make lint` (covers `cloud-guard-test`, the gitops guards and `argocd-config-check`).
2. `make -k ci`: `scan-keycloak` must pass; e2e uses the rebuilt `shop/keycloak:dev`.
3. `make cluster-up deploy cluster-e2e` (deploy code changed; Keycloak runs in kind).
4. `make k8s-cloud-guard` (part of `make lint` through `k8s-lint`) must pass against the new line.

## Risks

- The `26.8.2` tag moves on every rebuild; only the digest pins the image, as before.
- A local scan can report old CVEs from cached layers (CLAUDE.md trap): rebuild with `--no-cache` before treating a scan failure as real.
- `docker pull` on this host fails on the Docker Desktop credential helper (`docker-credential-desktop.exe`); BuildKit and Trivy's remote mode are not affected.

## Amendments (challenge 2026-12-19, `build/reports/fix-keycloak-glibc/challenge.md`)

- **A1 (m1).** The new comment in `deploy/versions.mk` is printable ASCII without backslashes (`make/versions-lint.sh`, K20/E41) and must not contain the token `KEYCLOAK_IMAGE` (`make/cloud-guard.sh` counts every line naming it, E40). Write `->` and `...`, not the arrow or ellipsis characters used in this brief.
- **A2 (m2).** Test plan: `make -k ci` (its `lint` runs `versions-lint` and `k8s-cloud-guard` through `k8s-lint`), then `make cluster-up deploy cluster-e2e`, then check `build/reports/trivy/keycloak.json` has no glibc finding. Never run `make lint` or `make ci` with a command-line `KEYCLOAK_IMAGE=` override: E40 fails by design when make resolves a value other than the file's line.
- **A3 (m4).** The rewritten comment keeps a short clause on the earlier 26.8.2-4 sqlite-libs bump.
- **A4 (m3), follow-up, not in this change.** CI runs only on PRs and pushes to `main`, so a newly published CVE in a pinned image surfaces only on the next unrelated PR, and Renovate proposed no PR for the `-5` digest in 4 days. Recorded in `STATUS.md` for the owner: a scheduled scan of `main` and a look at why Renovate stayed quiet.
