# Fix: NSS CVE in the Keycloak base image (branch `fix/keycloak-nss-cve` from `main`)

Found 2026-12-23: the `ci` job of PR #38 (run 51426751614) fails `scan-keycloak` on CVE-2026-149235 (HIGH, CVSS 7.5, denial of service) in six packages of the pinned `26.8.2-5` image: `nspr` 4.39.0-5.el9_6 and `nss`, `nss-softokn`, `nss-softokn-freebl`, `nss-sysinit`, `nss-util` 3.124.0-5.el9_6. The advisory is new (RHSA-2026:121541 for RHEL 9). `main` has the same pin, so every PR fails.

## Evidence (2026-12-23)

- Fresh Trivy database (updated 2026-12-23T19:14Z): `26.8.2-5` has this one finding beyond the accepted ones. `26.8.4-2` (`sha256:d6fa62cd...`, built 2026-12-23) has no fixable HIGH or CRITICAL finding, also without the ignore file; it ships guava 33.7.2.
- Red Hat's CVE page says a remote attacker can crash "applications using NSS" through a race condition and use-after-free (CWE-416). It names no function, and NVD and cve.org gave no details, so the check rests on what the JVM does with NSS.
- The running Java process in kind (`/proc/<java pid>/maps`; PID 1 is `kc.sh`) maps `libnss3`, `libnssutil3`, `libnspr4`, `libplc4` and `libplds4`, but not softoken, freebl, `libssl3`, `libsmime3` or sqlite.
- `libsystemconf.so` (Red Hat OpenJDK) opens `libnss3.so` with `dlopen` and calls only `SECMOD_GetSystemFIPSEnabled`. The JDK initialises NSS only through SunPKCS11 with an NSS configuration, which `java.security` sets only in `fips.provider.1`.
- So the 2026-12-22 sqlite statement "the JVM loads NSS only in FIPS mode" was imprecise: it initialises NSS only then. Its conclusion holds (sqlite is not loaded).

## Design

One entry in `deploy/keycloak/.trivyignore.yaml`, scoped to the six package versions, `expired_at` 2027-01-22 (30 days). ADR 0014, the threat model (A20, G10, R15) and the README stay true. The wording of the two sqlite statements is corrected.

## Rejected

- **Upgrade to `26.8.4-2` now:** fixes all five accepted CVEs, but the build is hours old and the owner keeps a 7-day wait. Owner decision 2026-12-23: accept now, upgrade once the build is a week old (from 2026-12-30).

## Test plan

`make scan-keycloak` with a current database, then `make ci`, then `make deploy cluster-e2e`.

## Amendments (challenge 2026-12-23: sound, all findings accepted)

- **A1.** The upgrade is due 2026-12-30, not "before the entries expire": 26.8.3 and 26.8.4 also fix CVEs in Keycloak itself, which the Trivy gate does not report (release notes of 2026-12-15 and 2026-12-21). `26.8.3-0` already meets the 7-day rule but probably still needs the nss entry, and would mean two upgrades in a week.
- **A2.** `NSS_FIPS` in the environment also switches the JVM to NSS (tested in the image). Nothing in the repo sets it. The nss and sqlite statements and R15 name it as a reason to revisit.
- **A3.** The upgrade needs the 26.8.3 and 26.8.4 migration notes read, then `make ci` and the cluster tests.
- **A4.** A newer rebuild must itself be 7 days old. Renovate does not enforce that for this image (`timestamp-optional`).
- **A5.** `SunPKCS11` is not configured outside FIPS mode, TLS uses SunJSSE and signing uses SunRsaSign (tested with a Java probe in the image).
- **A6.** `make deploy cluster-e2e` is left to the pull request's CI: the ignore file is not part of any image, and deploying from a second clone would replace the local cluster's secrets.
