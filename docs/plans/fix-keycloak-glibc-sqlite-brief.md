# Fix: glibc and sqlite-libs CVEs in the Keycloak base image (branch `fix-keycloak-glibc-sqlite` from `main`)

Found 2026-12-22: the `ci` job on `main` after PR #34 (run 50993163067) fails `scan-keycloak` on five fixable HIGH findings in the pinned `quay.io/keycloak/keycloak:26.8.2` (`26.8.2-5`, `sha256:8671e6d0…`):

- CVE-2026-146838 in `glibc`, `glibc-common`, `glibc-langpack-en` 2.34-290.el9_9.2, fixed in 2.34-290.el9_9.3 (published 2026-12-08).
- CVE-2026-154739 and CVE-2026-154740 in `sqlite-libs` 3.34.1-12.el9_9, fixed in 3.34.1-13.el9_9 (published 2026-12-17).

PR #34 (Vite) did not cause it; the advisories are new. `cluster-e2e` passed. Every PR's `ci` job fails on it.

## Evidence (2026-12-21/22)

- quay.io tags (API `/api/v1/repository/keycloak/keycloak/tag/`, read 2026-12-21): newest `26.8.2` rebuild is still `26.8.2-5` (2026-12-14). `26.8.3` (`d4b6ba7b…`, 2026-12-15) and `26.8.4` (`787cf57b…`, 2026-12-21) exist.
- Pinned Trivy, `--image-src remote --ignore-unfixed`, with the current ignore file:
  - `26.8.2-5` and `26.8.3`: glibc el9_9.2, sqlite-libs 12.el9_9; all five findings.
  - `26.8.4`: glibc el9_9.3, sqlite-libs 12.el9_9; the two sqlite findings remain.
  - So no published Keycloak image clears the gate.
- Exposure, checked in the `26.8.2-5` image:
  - sqlite: `libsqlite3.so.0` is linked only by NSS `libsoftokn3.so`. The JVM (java-21-openjdk 21.0.13) loads NSS only through the SunPKCS11-NSS provider, which Keycloak configures only in FIPS mode; we never enable FIPS (no `fips` feature or setting in `deploy/`). Keycloak's own database is Postgres over JDBC; the two jars that name sqlite (`hibernate-community-dialects`, `liquibase-core`) contain dialect classes, not a native driver. Both CVEs need an attacker who can run SQL against, or supply, an SQLite FTS5 database; nothing in the image opens one from untrusted input.
  - glibc: the bug needs the CP1255 charset. `LANG=en_US.UTF-8`, the installed locales are C and en_*, and `/usr/lib64/gconv` has no CP1255 module.

## Goal and scope

Make `scan-keycloak` pass on the current pin by accepting the three CVEs (owner decision 2026-12-22, option 1), each scoped to the affected package version and expiring soon, so the entries stop matching once a rebuild ships the fixed packages and force a revisit if none does.

Out of scope: moving `KEYCLOAK_IMAGE` (rejected below), the guava entry, Renovate configuration, the scheduled scan of `main` (open item A4 from the previous Keycloak fix).

## Design

Append three entries to `deploy/keycloak/.trivyignore.yaml`, keeping its header and the guava entry unchanged:

- `CVE-2026-146838`, `purls` listing the three glibc packages at `2.34-290.el9_9.2`.
- `CVE-2026-154739`, `purls` listing `sqlite-libs` at `3.34.1-12.el9_9`.
- `CVE-2026-154740`, same purl.

Purls take the form Trivy reports (`pkg:rpm/redhat/<name>@<version>-<release>`). The implementer verifies whether Trivy matches without the `?arch=…&distro=…` qualifiers; use the shortest form that matches, so the entry does not depend on the architecture of the build host. The verification is: `scan-keycloak` exits 0, and the JSON report lists the findings as suppressed (`ExperimentalModifiedFindings`), not absent.

`expired_at: 2027-01-21` (30 days) on all three, well inside the 90-day cap. The statement for each gives the exposure finding above in one or two sentences, the date checked, and when to remove it ("remove when KEYCLOAK_IMAGE ships glibc >= 2.34-290.el9_9.3" / "sqlite-libs >= 3.34.1-13.el9_9").

Docs that say exactly one entry exists must stay true:
- `docs/adr/0014-supply-chain-and-gitops.md` ("One entry exists at 6a"): add a sentence recording the 2026-12-22 entries and their expiry.
- `docs/threat-model.md` G10 ("one exists (guava, see R15)") and R15 if needed: update the count and name the new entries.

`make/cloud-guard.sh` checks only that `deploy/keycloak/` holds the three files; no expected-file update is needed.

## Rejected alternatives

- **Move to `26.8.4`**: clears glibc only, still needs the sqlite entries, changes the Keycloak release, and is one day old (inside the 7-day age window the repo keeps for other images). Owner chose option 1.
- **Wait for a rebuild**: leaves every PR's `ci` red for an unknown time.
- **Package upgrade in the Dockerfile**: the runtime image is UBI micro with no package manager, and `make/keycloak-dockerfile.expected` pins the recipe (E39).
- **90-day expiry**: a Red Hat rebuild usually lands within weeks; a short expiry makes the revisit happen.

## Work split

- **T1 (deploy):** `deploy/keycloak/.trivyignore.yaml` only.
- **T2 (docs):** `docs/adr/0014-supply-chain-and-gitops.md`, `docs/threat-model.md`.
- Orchestrator: this brief, `docs/plans/STATUS.md`.

## Test plan

1. T1: `make scan-keycloak` exits 0; `build/reports/trivy/keycloak.json` shows the five findings under `ExperimentalModifiedFindings` and no other fixable HIGH/CRITICAL; the purl form check above.
2. `make -k ci`.
3. `make cluster-up deploy cluster-e2e` (deploy code changed).

## Risks

- A local scan can report CVEs from cached layers (CLAUDE.md trap); the Keycloak image is not built with `apk upgrade`, so it should not apply, but rebuild `--no-cache` before treating an unexpected finding as real.
- If a future change enables FIPS or adds a provider that opens SQLite files, the sqlite statement stops holding; the statement names that condition.

## Amendments (challenge 2026-12-22, `build/reports/fix-keycloak-glibc-sqlite/challenge.md`)

- **A1 (finding 1).** The suppression check in the Design and Test plan is replaced: `make scan-keycloak` exits 0, and `build/reports/trivy/keycloak.json` still lists glibc 2.34-290.el9_9.2 and sqlite-libs 3.34.1-12.el9_9 under `Packages` (if listed) but none of the three CVEs under `Vulnerabilities`. `trivy_report` has no `--show-suppressed`, so `ExperimentalModifiedFindings` never appears; do not change the macro. The challenger already showed with Trivy 0.76.2 that short purls (no qualifiers) match, a wrong release does not, and a past `expired_at` brings the findings back. Use the short purl form.
- **A2 (finding 2).** T2 also owns `README.md` (line ~292, "One exists until 2027-02-20 ...") and threat-model A20 (`docs/threat-model.md` ~line 55, "one at 6a"): keep both true.
- **A3 (finding 3, 4).** The sqlite statement and the Risks line name the real trigger: Red Hat OpenJDK switches to the NSS FIPS provider by itself on a FIPS-mode host (`security.useSystemPropertiesFile=true`), and even then NSS opens only the image's own `sql:/etc/pki/nssdb`. Revisit condition: "runs on a FIPS-mode node, the Keycloak fips feature is enabled, or a provider that opens SQLite files is added". Do not say libsoftokn3 is the only user: unused NSS test tools under `/usr/lib64/nss/unsupported-tools/` also link it.
- **A4 (finding 7).** Each removal sentence says to delete the entry as soon as `KEYCLOAK_IMAGE` ships the fixed package, not at expiry.
- **A5 (finding 6), follow-up, not in this change.** Nothing checks that every entry has `expired_at` within the cap; an entry without one suppresses forever. Review checks the field by hand; a parsed-YAML check is recorded in `STATUS.md` for the owner.
