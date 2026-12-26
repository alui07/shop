# Fix: scan gate misses CRITICAL, and Spring Boot 4.1.4 (branch `fix/scan-gate-boot` from `origin/main`, which contains `docs-launch-plan`)

Scope from `launch-plan.md`, "Before launch: scan gate and Spring Boot". One pull request, because the fixed gate fails on the current versions. One challenger, one reviewer (not a high-risk slice).

## Evidence (2026-12-26)

- `trivy_report` in the `Makefile` ends with `--severity $(or $(4),HIGH,CRITICAL)`. Make splits function arguments at commas, so it expands to `HIGH`: `make -n scan-fs` prints `--severity HIGH --exit-code 1`. No caller passes `$(4)`, and one that passed `HIGH,CRITICAL` through `$(call)` would be split the same way.
- The gate command run by hand with `--severity HIGH,CRITICAL` on the reports of 2026-12-24: `fs` and `api` fail on CVE-2026-118028 (tomcat-embed-core 11.0.27, fixed in 11.0.29) and CVE-2026-59414 (spring-boot-security 4.1.2, fixed in 4.1.3); `web` and `keycloak` pass.
- Maven Central: Spring Boot 4.1.4 was published 2026-12-17 14:37 UTC, so it is over 7 days old. Its BOM has Tomcat 11.0.30, Spring Framework 7.0.12, Spring Security 7.1.4, Spring Session 4.1.2, Spring Data 2026.0.4, Hibernate 7.4.18, Jackson 3.1.9, Micrometer 1.17.4. The OpenTelemetry version does not change, so the logback appender pin stays.

## Design

1. **Gate.** Drop the unused `$(4)` parameter and move the last command of `trivy_report` into a variable, `TRIVY_GATE`, that holds `--severity HIGH,CRITICAL` as plain text. Outside a function call a comma is literal.
2. **Check.** A target `scan-gate-test`, part of `lint`, runs `$(TRIVY_GATE)`, the same variable the scans use, on small hand-written Trivy JSON reports through `make/run-fixtures.sh`: `bad-critical` and `bad-high` must fail with their CVE id in the output, `good-medium` must pass. Fixtures and `cases.tsv` go in `deploy/testdata/scan-gate/`. The target goes in a new `make/scan-gate.mk`, because the `Makefile` is near the 500-line limit.
3. **Spring Boot.** Parent POM 4.1.2 to 4.1.4, nothing else. Regenerate the OpenAPI document and client only if `make test` reports drift.

## Rejected

- **`HIGH$(comma)CRITICAL` inside `$(or)`:** keeps a parameter nobody uses.
- **Checking the text of `make -n`:** shows the flag, not that Trivy fails on a CRITICAL finding.
- **Spring Boot 4.2:** a minor upgrade, not needed for either fix.

## Tasks

- **T1** (one implementer): `Makefile`, `make/scan-gate.mk`, `deploy/testdata/scan-gate/**`, `services/api/pom.xml`, the `README.md` targets table, and generated files if they drift.

## Test plan

- `make scan-gate-test` passes. With `TRIVY_GATE` temporarily set to `--severity HIGH`, `bad-critical` must be reported as passing when it should fail. Restore it afterwards.
- `make scan-fs` and `make scan-api` fail with the new gate before the Spring Boot change and pass after it.
- `make ci`, then `make cluster-up deploy cluster-e2e`.

## Risks

- Spring Security, Session and Data patch releases can change behaviour; the integration, browser and cluster tests cover sign-in, sessions and Valkey outages.
- A newer vulnerability database may report more CRITICAL findings. Report them; do not add ignore entries without the owner.

## Amendments (challenge 2026-12-26: sound, all findings accepted)

- **C1 (major).** `scan-fs` reads the Maven cache, which `scan-fs` does not fill. After the version change run `make api-build` first; only then `scan-fs` and `scan-api`, and confirm both reports list tomcat-embed-core 11.0.30. Without the new parent in the cache Trivy misses Tomcat and passes wrongly. `make ci` already has a safe order.
- **C2.** `TRIVY_GATE_SEVERITIES := HIGH,CRITICAL` is its own variable, used inside `TRIVY_GATE`. The negative checks need no source edit: `make scan-gate-test TRIVY_GATE_SEVERITIES=HIGH` must report `bad-critical`, and `=CRITICAL` must report `bad-high`.
- **C3.** The fixtures prove what `TRIVY_GATE` does, not that `trivy_report` uses it. The reviewer checks that `$(TRIVY_GATE)` is the last line of `trivy_report`; the before and after scans prove it once.
- **C4.** Every fixture has at least one `Results` entry (Trivy 0.76.2 `convert` exits 1 on an empty report, for an unrelated reason). `scan-gate-test` depends on `cache-dirs`, is `.PHONY` and is in the `lint` list. Add a `bad-critical-misconfig` case.
- **C5.** T1 also owns `tests/README.md` (a row for the suite) and the `README.md` layout list.
