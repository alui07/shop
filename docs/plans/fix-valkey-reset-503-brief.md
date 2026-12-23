# Fix: a Valkey connection reset gives 500 instead of 503 (branch `fix/valkey-reset-503` from `main`)

Found 2026-12-22: the `ci` job on `main` after PR #35 (run 51184831759) failed `ValkeyOutageIT.thePublicCatalogKeepsServingWithoutACookieAndSessionRequestsGetA503:36`: `/api/me` with a session cookie returned 500, not 503, after `valkey.stop()`. The same code passed on the PR run. Owner asked for the fix and no CI re-run (a green re-run would only hide the race).

## Evidence

- Server log of the failing run (22:32:14): `ConnectionWatchdog Cannot reconnect ... Connection reset`, then `Servlet.service() ... threw exception`: `org.springframework.data.redis.RedisSystemException: Redis exception`, caused by `io.lettuce.core.RedisException: java.net.SocketException: Connection reset`.
- `services/api/src/main/java/dev/shop/api/auth/ValkeyFailureFilter.java` (`isValkeyFailure`) maps only `RedisConnectionFailureException` and Lettuce `RedisCommandTimeoutException` anywhere in the cause chain. Spring Data Redis 4.1.2 (`LettuceExceptionConverter`) turns a plain Lettuce `RedisException` into `RedisSystemException`, which the filter does not recognise, so it falls through to the servlet's 500.
- Which exception surfaces depends on timing: a request that opens a new connection after Valkey is gone gets `RedisConnectionException` (-> `RedisConnectionFailureException`, 503); a request whose command is on a connection that is reset or closed under it gets a plain Lettuce `RedisException` ("Connection reset", "Connection closed", "Currently not connected", queue full). In production the second case is the common one when Valkey crashes or restarts under load.

## Goal and scope

Any failure where Lettuce could not get a command to Valkey or an answer back gives the 503 problem response, as ADR/brief slice 3 C13 intended. Failures that are not Valkey's, and Valkey error replies (a bug in our command, not an outage), stay unhidden.

Out of scope: the rate limiter and catalog cache paths (they fail open on their own), retry or reconnect settings, Lettuce or Spring Data Redis versions.

## Design

In `isValkeyFailure`, walk the cause chain as today and return true for:

- `RedisConnectionFailureException` (as today);
- any `io.lettuce.core.RedisException` that is not an `io.lettuce.core.RedisCommandExecutionException`. This covers `RedisCommandTimeoutException` (a subclass, today's second case), `RedisConnectionException`, `RedisCommandInterruptedException` and the plain transport `RedisException`s above.

`RedisCommandExecutionException` (the server answered with an error, e.g. `WRONGTYPE`, `NOSCRIPT`) keeps propagating as a 500, because it is a bug, not unavailability. The implementer checks the Lettuce 7.5.2 class hierarchy (`.cache/m2/repository/io/lettuce/lettuce-core/7.5.2.RELEASE`, `javap` in the Maven container) and records which subclasses of `RedisCommandExecutionException` exist (e.g. `RedisLoadingException`, `RedisBusyException`); if a subclass means "server temporarily unavailable" (`LOADING`, `BUSY`), include it in the 503 set explicitly.

Update the class comment on `isValkeyFailure` so it says what counts and why error replies do not.

## Rejected alternatives

- **Match `RedisSystemException`**: Spring wraps every Lettuce `RedisException`, error replies included, so it would hide bugs behind 503.
- **Match `IOException` causes only**: misses Lettuce's "Connection closed" and "Currently not connected", which carry no `IOException` cause.
- **Match on the exception message**: brittle across Lettuce versions.
- **Make the IT wait until Valkey is gone before the request**: hides the production bug the flake revealed.

## Work split

- **T1 (api):** `services/api/src/main/java/dev/shop/api/auth/ValkeyFailureFilter.java` and `services/api/src/test/java/dev/shop/api/auth/ValkeyFailureFilterTest.java`. New unit tests, red before the change and green after:
  - the exact chain from CI: `ServletException` <- `RedisSystemException` <- `io.lettuce.core.RedisException` <- `java.net.SocketException("Connection reset")` gives 503;
  - `RedisSystemException` <- `RedisException("Connection closed")` (no cause) gives 503;
  - `RedisSystemException` <- `RedisCommandExecutionException("WRONGTYPE ...")` is rethrown;
  - any `RedisCommandExecutionException` subclass added to the 503 set has its own test.
  Coverage stays at 100% line and branch.
- Orchestrator: this brief, `docs/plans/STATUS.md`.

## Test plan

1. T1: `make api-lint`; `make api-test` (full, 100% coverage). Also, to show the IT is stable: run `ValkeyOutageIT` five times through the Makefile with a command-line `MVN_ARGS` that adds `-Dit.test=ValkeyOutageIT -Dtest=ValkeyFailureFilterTest -Dsurefire.failIfNoSpecifiedTests=false -Djacoco.skip=true` (keep the file's existing `MVN_ARGS` values); all pass.
2. `make -k ci`.
3. `make cluster-up deploy cluster-e2e` (app code changed).

## Risks

- A Valkey outage that used to show as 500 in logs now logs a WARN and returns 503; the existing log line (`The session store is unavailable: <root class>`) keeps it visible.
- The race cannot be forced from the IT without changing timing; the unit tests pin the mapping, and the IT stops flaking because both timing paths now give 503.

## Amendments (challenge 2026-12-22, `build/reports/fix-valkey-reset-503/challenge.md`)

Library claims verified against the cached jars (Lettuce 7.5.2, Spring Data Redis 4.1.2, Spring Session 4.1.1, Spring Web 7.0.10). The rate limiter catches every Lettuce `RedisException` and fails open, and the catalog caches are Caffeine, so what reaches the handlers is the session store, the OIDC registry and the revalidation lock, all on the same Valkey.

- **A1 (finding 1, major).** Valkey failures raised inside Spring MVC (e.g. a session save when the response commits during message conversion) reach `ApiExceptionHandler.handleDataAccess` and become 500. Move the rule into a public helper `services/api/src/main/java/dev/shop/api/web/ValkeyFailures.java` (next to `LockFailures`), use it from `ValkeyFailureFilter` and from `handleDataAccess`, which returns the same 503 problem detail ("The session store is temporarily unavailable") and logs a WARN with the root class only. Tests in `ValkeyFailuresTest` (new) and `ApiExceptionHandlerTest`.
- **A2 (finding 2).** Error replies that mean the server is temporarily unavailable give 503: `RedisLoadingException`, `RedisBusyException`, `RedisReadOnlyException`. Every other `RedisCommandExecutionException`, OOM included, stays 500. Each of the three has a test.
- **A3 (finding 3).** An error reply outside that set anywhere in the chain wins: the failure is not a Valkey outage even if another link is a transport exception. One test for that branch.
- **A4 (finding 4).** `RedisProtocolException` (malformed reply) is a bug: not a 503. One test.
- **A5 (finding 5).** In `ValkeyFailureFilter`, if the response is already committed, rethrow instead of `response.reset()`. One test.
- **A6 (finding 6).** The five `ValkeyOutageIT` runs are a regression check; the unit test with the exact CI chain is the proof. A deterministic reset test (Toxiproxy) is a follow-up, not in this change. When overriding `MVN_ARGS` on the command line, start from the Makefile's value `-B -ntp -Dmaven.repo.local=/cache/m2/repository`.
- **A7 (finding 7).** The helper's comment states the rule (transport failures and the three unavailable replies count; other error replies and protocol errors do not) and that the broad rule is safe because the rate limiter handles its own Lettuce failures. Keep the existing JDBC-timeout test.
- **Work split, replaced.** T1 (api) owns `ValkeyFailures.java` and `ValkeyFailuresTest.java` (new), `ValkeyFailureFilter.java`, `ValkeyFailureFilterTest.java`, `ApiExceptionHandler.java`, `ApiExceptionHandlerTest.java`.
- **A8 (implementation 2026-12-22).** `auth` may now depend on `web` (`auth/package-info.java`), as eight other modules do; `web` imports nothing from `auth`, so no cycle. `ModularityTest` enforces it.
