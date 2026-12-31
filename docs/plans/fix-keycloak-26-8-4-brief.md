# Fix: Keycloak 26.8.4 (branch `fix/keycloak-26-8-4` from `main` at `b2da735`)

Planned in `fix-keycloak-nss-brief.md` (A1 to A4) and `launch-plan.md`, "Before launch: Keycloak upgrade". Nothing goes public before it. One challenger, one reviewer.

**Not before 2026-12-30 12:04 UTC**, when the build is 7 days old. Until then nobody pulls or runs the image; only this brief and its challenge happen earlier.

## Evidence (2026-12-29)

- quay.io tag API: the newest 26.8 build is `26.8.4-2`, pushed 2026-12-23 12:03:49 UTC, index `sha256:d6fa62cdbf02f731d58ecc23d26dc90d3696a7bd839d6452189ad19b454bb165`. The tags `26.8.4` and `26.8` name the same digest. It holds `linux/amd64` and `linux/arm64`.
- Its scan on 2026-12-23 was clean without the ignore file. That must be repeated with a current database.
- Upgrading guide, 26.8.3 and 26.8.4 (`docs/documentation/upgrading/topics/changes/` at tag `26.8.4`). What touches this repo:

| Change | Effect here |
|---|---|
| Realm import validates protocol mappers and client URI fields | `shop-realm.json` has one mapper (`oidc-usermodel-realm-role-mapper`), no web origins and three URL fields. Expected to pass; a rejection would stop the `import` container, so every stack proves it |
| Requested authentication level enforced; `acr` is at least 1 | The API neither requests nor reads `acr` |
| Email addresses with a non-ASCII domain are rejected unless "Allow UTF-8" is on | Registration (kind and compose only; closed in `public`) refuses such an address instead of converting it. Accepted |
| Parameter length limits (`state`, `request_uri`, `login_hint`, logout parameters) | Spring's `state` and `nonce` are short. The ID token hint on logout keeps its limit |
| Event log values escape backslashes | Nothing parses Keycloak's event log |
| Loopback redirect rule, client policies, SCIM, SAML, LDAP, CIBA, organisations, admin permissions | Not used |
| Hibernate second-level cache off | Good for this laptop: the old setting could keep threads at 100% CPU after the clock moved backwards |

- Database: `jpa-changelog-26.8.0.xml` was edited between the tags, but only in preconditions and comments, plus one new changeset for MySQL and MariaDB. One new model migration, `MigrateTo26_8_3`, records AES key sizes. On an older server `DefaultMigrationManager` only logs a warning about a newer database, so a rollback to 26.8.2 should start.
- `RealmManager.java` is identical in both tags, so the brute-force defaults quoted in ADR 0013 still hold.

## Design

1. `KEYCLOAK_IMAGE` moves to `26.8.4@sha256:d6fa62cd…`. Its comment states the hand bump, the build (`26.8.4-2`) and the reason, without the name `KEYCLOAK_IMAGE` (the cloud guard allows it on one line only).
2. `deploy/keycloak/.trivyignore.yaml` keeps its header and becomes `vulnerabilities: []`. The file stays, because the cloud guard requires it (E39) and the scan names it.
3. Docs: the current state in README, ADR 0014, ADR 0013 (version checked), ADR 0017, the cloud guide and the threat model (A20, G10, R15). History stays as history, in the past tense and shorter: which findings were accepted, when, and that this upgrade removed them. The conditions for revisiting go, since no exception is left.

## Rejected

- **`26.8.3-0`:** older than 7 days, but it lacks the 26.8.4 security fixes and still has the sqlite and probably the nss findings.
- **Waiting for a newer rebuild:** it would restart the 7 days, and no finding needs it.

## Open question

- **O1. Turn off pushed authorization requests (PAR)?** CVE-2026-112206 is heap exhaustion through this endpoint without signing in. 26.8.3 limits each parameter, but its guide says that nothing limits the total size of a request by default, nor how many are stored. Here `/realms/shop` is routed, Envoy allows bodies of 64 KiB and 150 requests a second per address, and Keycloak has a 1 GiB limit. The shop does not use PAR. Options: `KC_FEATURES_DISABLED=par` in the Dockerfile's build stage (needs `make cloud-guard-expected-update` and a reviewed diff), or `--spi-login-protocol--openid-connect--add-req-params-max-overall-size`, or nothing. The challenger checks what an attacker can still store on 26.8.4 and whether turning it off breaks sign-in. The owner decides.

## Tasks

- **T1** (one implementer): `deploy/versions.mk`, `deploy/keycloak/.trivyignore.yaml`, `README.md`, `docs/adr/{0013,0014,0017}-*.md`, `docs/cloud-guide.md`, `docs/threat-model.md`; with O1 also `deploy/keycloak/Dockerfile` and `make/keycloak-dockerfile.expected`.
- Orchestrator: this brief, `STATUS.md`, `launch-plan.md`.

## Test plan

1. Before T1: ask quay.io again that `26.8.4` still names this digest and is 7 days old.
2. `make scan-keycloak` with a database from the same day passes with an empty ignore list, and the report names Keycloak 26.8.4.
3. Upgrade in place: a compose or kind stack with a database written by 26.8.2 starts on 26.8.4, and sign-in works. Then start 26.8.2 again on that database, to show that a rollback works.
4. `make ci`.
5. `make cluster-up deploy cluster-e2e`.
6. The public proof (`make public-up public-deploy public-e2e`), which also shows that registration is still closed. The proof container may need recreating for its `restarts` check; CI runs a fresh one.

## Risks

- Keycloak's login pages can change between patch releases; the browser tests cover sign-in, registration, email verification and logout.
- A new advisory can appear before the merge. Report it; do not add an ignore entry without the owner.
- Merging starts a publish and a Deploy pull request; no server runs it yet.

## Amendments (challenge 2026-12-29: sound, 1 major and 4 minor, all accepted)

Report: `build/reports/fix-keycloak-26-8-4/challenge.md`.

- **K1 (O1, major).** The premise was wrong. The public overlay answers 404 for `/realms`, moves the Keycloak route to the private Gateway and lets only that Envoy and the API reach Keycloak. `/realms/shop` is routed openly only in kind (localhost) and in the cloud template, which is never applied. Turning PAR off would not close the hole either: measured on 26.8.2 (1 GiB, 2 CPUs) without Envoy, 48 KB requests from one client ended Keycloak at 150 a second through PAR and at 60 a second through the normal sign-in endpoint. Envoy allows 150 a second per address and 64 KiB bodies. Owner decision 2026-12-29: leave PAR on. T1 adds a residual risk, R129: whoever can reach `/realms/shop` can exhaust Keycloak's memory from one address within today's limits; before Keycloak is made public (registration after launch), limit rate, body size and URL length on all of `/protocol/openid-connect/`, and reconsider turning PAR off then. The 26.8.4 figures come from its source, not from a run.
- **K2.** Test 3 uses compose with `keycloak-db` left running, because kind re-imports the realm at every start and compose keeps the database on tmpfs: `make dev KEYCLOAK_IMAGE=<26.8.2 pin>`, register a user and sign in; `make dev`, sign in as that user; `make dev KEYCLOAK_IMAGE=<26.8.2 pin>`, sign in again; then `make keycloak-build`, so that the dev tag holds the new version.
- **K3.** T1 also covers R128 in `docs/threat-model.md`: the registration placeholder was checked on 26.8.2 only. The orchestrator updates the version there after the public proof passes.
- **K4.** A rollback means deploying the previous image digests. Reverting the repository would also need the five ignore entries, which expire from 2027-01-21, and would bring back Keycloak's own CVEs.
- **K5.** Corrections to the table: a rejected realm stops the `import` container in kind and public, and the server itself in compose; the cloud template skips the import when the realm exists. Also without effect here: one selected user per authentication session, the wait between password reset emails (reset is off), and logout refusing disabled clients (seen in the source).

## Amendment from the implementation (2026-12-31)

- **K6. `import` migrates the database.** `make deploy` on the kind cluster, whose database 26.8.2 wrote, failed: the `import` init container ended with "Database not up-to-date, please enable database migration". Keycloak runs `import` with migration strategy `validate` (`application.properties`, profile `nonserver`, the same in both tags), and the new changeset is recorded on PostgreSQL too, so "should start" in Evidence held only for the server. K2 could not show it, because compose imports inside the server; CI and a new server start with an empty database, so they stay green. With `Recreate`, every later Keycloak release with a schema change would have taken the public demo down. All four `import` commands (base, kind, public, cloud) now pass `--spi-connections-jpa--quarkus--migration-strategy=update`, and the public and cloud guards pin it. Measured on throwaway databases (`integ/import-migration.sh`): 26.8.4 without the option fails on a 26.8.2 database; with it, it migrates, repeats without change and fills an empty database; 26.8.2 then imports again with a warning, with and without the option, so K4's rollback holds; the cloud command (`--file`, `--override false`, realm present) passes in both directions too. The option also lets `import` create missing indexes in the background, which matters only for tables above 300,000 rows. Not guarded: the kind command (local effect only) and an upgrade of an existing database in CI (README, known limits). Rejected: a manual start of the server before each upgrade (easy to forget, and `Recreate` has already stopped the old pod); an `ENV` in the Dockerfile (less visible than the pinned command, G26).
