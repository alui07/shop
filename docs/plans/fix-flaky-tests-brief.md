# Fix: intermittent tests (branch `fix-flaky-tests` from `main`)

Owner request 2026-12-09. Fix the root cause of each intermittent failure listed in `STATUS.md` ("Open after slice 6", item 3). Owner constraints: minimal added code, nothing speculative, and tests stay deterministic and at least as strict as before. No raised timeouts, no retries, no `@Disabled`. One challenger and one reviewer (not a high-risk slice).

## Evidence and causes

### F1. `RateLimitIT`: buckets refill in real time
- `anotherAccountIsUnaffectedAndTheBucketRefillsWhenTheClockMoves`: expected 429, got 409 (`build/reports/slice-6b/fix-r1/integ/05-ci.log:3433`, test took 2.845 s).
- `aBucketCreatedAtTheOldCapacityFollowsTheNewConfiguration`: 121 allowed, the assertion allows 118 to 120 (6c integration, `ci-r4.log`).

Cause: `MutableClock` (`support/MutableClock.java`) is `Instant.now()` plus an offset, and both the app limiter and the test's `pod(...)` limiters read it. Checkout allows 30 a minute with greedy refill, so one token every 2 s; admin writes refill one token a second. Whenever the loop takes longer than that interval, a token refills, and the request that should be refused goes through (409 is the checkout's cart-version conflict). The earlier suspicion (the backend's 5 s backoff) does not fit: a backoff fails open with every request allowed, and the log shows no backend failure.

### F2. `WebhookIT` and `PaymentRaceIT`: settle hook needs mail to succeed
- `WebhookIT.aValidSuccessPaysTheOrderAndTakesTheHeldStock` (`build/reports/slice-6b/fix-r2/integ/01-ci.log:4616`) and `PaymentRaceIT.theSameEventDeliveredManyTimesAtOnceHasOneEffect()[1]` (`build/fix-nginx/ci-1-paymentrace-timeout.log:2372`). Both fail with `ConditionTimeoutException` at `EventFixtures.awaitQuiet` in `PaymentShopIT.waitForEventsToSettle` (`@AfterEach`), not in the test body.
- In both runs, about 3 s after the `OrderPaid` event, `OrderConfirmationMailer` failed with `MailSendException`. Modulith then logged "Leaving event publication uncompleted" (fix-nginx log, lines ~2236 and 4599). Mail goes to Mailpit through a mapped port; the connect timeout is 2 s (`application.yaml:37`).

Cause: `awaitQuiet` waits for `count(*) FROM event_publication = 0`, which means every publication completed (completion mode `delete`). Jobs are off in tests, so a failed publication is never retried and the wait always runs out. The hook's stated purpose (`PaymentShopIT:28`) is only that no listener is still running when the next test truncates the tables. The payment tests do not test mail; the mail tests (`OutboxIT`, `EventRetryJobIT`) check Mailpit and the publication table themselves.

### F3. e2e sign-out
- `csrf.spec.ts:76`: `POST /logout` answered 500 (`build/reports/slice-6c/platform-e2e2.log:229`, kind cluster, during the obs rollout).
- `auth.spec.ts:30`: after clicking Sign out, the header showed neither link within 5 s (`build/reports/slice-6c/integ-ci.log:8243`, compose).

Cause unknown. No API log survived either run (`make e2e` overwrites `build/reports/e2e/stack.log`). A 500 on `/logout` is a server bug either way. Leads to check, unproven: a request racing the logout writes the deleted session back partially (Spring Session on Valkey), so a later load fails; `ValkeyOidcSessionRegistry` or the session store times out under load; the SPA's in-flight `/api/me` after sign-in.

## Design

### D1 (F1). Freeze the test clock for limiter tests
- `MutableClock`: add `freeze()`, which stops time at the current instant (the offset still applies on top), and make `reset()` also unfreeze. `AuthIT`'s `@AfterEach` already calls `reset()`. That is about 5 lines.
- `RateLimitITSupport`: in its `@BeforeEach`, call `clock.freeze()`.
- Tighten the assertions now that time is exact. The implementer derives each value from Bucket4j's greedy refill and confirms it in a run:
  - `aBucketCreatedAtTheOldCapacityFollowsTheNewConfiguration`: `isEqualTo(118)`, because the proportional inheritance gives 59/60 of 120.
  - `theHourlyBandwidthAppliesEvenWhenTheMinuteBandwidthNeverDoes`: the exact count, expected 119.
  - `theCheckoutAfterTheMinuteCapacity…`: `Retry-After` `isEqualTo(2)`.
- Rejected:
  - Widening the ranges: that weakens the tests.
  - A `Clock.fixed` only for `pod(...)`: the HTTP tests use the app's limiter and need the shared clock.
  - Freezing in `AuthIT` for every test: it changes clock semantics for about 30 other classes.

### D2 (F2). The settle hook waits for in-flight work, not for success
- Add `EventFixtures.awaitNoneInFlight(jdbc)`. It waits until no publication is still to be processed: no row with a status other than failed. The challenger confirms against Spring Modulith 2.1.2's JDBC v2 registry which `status` values a row can hold, including `NULL`, and which status a listener failure leaves in completion mode `delete`.
- `PaymentShopIT.waitForEventsToSettle` uses it. `awaitQuiet` stays as it is for `OutboxIT` and `EventRetryJobIT`, which do need completion.
- A failed publication left behind is truncated by `CatalogFixtures` (it truncates `event_publication`).
- Rejected:
  - Raising the mail timeouts in tests: it hides the symptom and is the kind of change the owner ruled out.
  - Enabling the retry job in tests: it brings back the background-job interference fixed in `fix-test-stability`.
  - Stubbing mail for payment tests: a new context costs startup time, and mail stays real in the mail tests.
- Not done: finding why Mailpit's SMTP connect took more than 2 s. That is infrastructure under load, and production retries a failed send through `EventRetryJob`.

### D3 (F3). Reproduce, then fix the server cause
1. Keep the evidence. `make e2e` copies `stack.log` into a per-run name only if that is a one-line Makefile change. Otherwise, save the log by hand for this investigation. Decide which and report it.
2. Reproduce under load with `make e2e E2E_ARGS="specs/auth.spec.ts specs/csrf.spec.ts specs/logout.spec.ts --repeat-each=10 --workers=6"`. If needed, run the full suite several times while CPU-limiting the API container. Find the API stack trace for the 500 and any non-2xx `/logout`, `/api/me` or `/oauth2` line.
3. Fix the cause in the API (or the web app, if the header race is client-side). Add one deterministic regression test at the lowest level that shows it: an API IT or a web unit test. It must fail before the fix.
4. If no reproduction comes after reasonable effort (about 40 full-suite-equivalent runs), change nothing, report what was tried, and stop. No speculative fix.

## Work split
- **T1 (Sonnet), D1 and D2:** `services/api/src/test/java/dev/shop/api/support/{MutableClock,EventFixtures,PaymentShopIT}.java`, `services/api/src/test/java/dev/shop/api/auth/{RateLimitIT,RateLimitITSupport}.java`.
- **T2 (Sonnet), D3:** files found by the investigation under `services/api/src/main/**`, the new test, `apps/web/**` only if the cause is client-side, and the `Makefile` `e2e` recipe only for D3 step 1. Disjoint from T1. If the fix needs a T1 file, stop and report.
- **Docs (orchestrator):** `STATUS.md`; `tests/README.md` only if test conventions change.

## Test plan
- T1:
  - Before the change, show the flake can happen: run `RateLimitIT` with a sleep longer than 2 s injected between the loop and the 31st call (throwaway, not committed) and see it fail. Show the same run passes after the change.
  - `make test`, which runs the API with 100% line and branch coverage.
  - Run `RateLimitIT`, `WebhookIT` and `PaymentRaceIT` 5 times each with the API container at `--cpus=2`. Record the command.
  - For D2, a throwaway check with Mailpit frozen (`mailpit.freeze()`) during a payment test. Before the change, the hook times out at 30 s. After it, the hook returns once the listener has failed.
- T2: the reproduction command, the stack trace, the regression test red then green, and the repeat command run 3 times green.
- Integration: `make ci`. `make cluster-up deploy cluster-e2e` only if app code changes (T2).

Reports go to `build/reports/fix-flaky-tests/`.

## Risks
- **Freezing time during HTTP tests:** ID-token `iat`/`exp` checks and session idle checks read a clock that no longer moves. Tests that last seconds stay within the 60 s skew. `anotherAccount…` already advances the clock by one minute.
- **D2 could hide a real listener failure in a payment test.** Only mail listeners run on `OrderPaid`, and a test of their behaviour checks Mailpit directly. The challenger lists every listener reachable from `PaymentShopIT` subclasses.
- **T2 may not reproduce:** step 4 covers that.

## Amendments (design challenge 2026-12-09, `build/reports/fix-flaky-tests/challenge.md`)

- **A1 (C1, production defect).** In Bucket4j 8.22.0, `replaceConfiguration` matches bandwidths that have no id only when there is at most one, so a two-limit rule (`CHECKOUT`, `ADMIN_WRITES`) restarts at full capacity on every configuration replacement. Because `configurationVersion` is the pod start time, every new pod refills each bucket it touches, hourly caps included. Fix: `RateLimiter.configuration()` gives each bandwidth `.id(limit.period().toString())`. `aBucketCreatedAtTheOldCapacity…` then asserts exactly 118. Correct the `RateLimiter` Javadoc where it says an equal replacement "changes nothing". Rollout effect: buckets stored without ids refill once and expire within an hour. T1 now also owns `services/api/src/main/java/dev/shop/api/auth/RateLimiter.java`.
- **A2 (C2, replaces D3 steps 2 to 4).** Probable cause: a racing request writes the deleted session back as a partial hash (Spring Session `RedisSessionRepository.save`), and `/logout` re-reads it (`SecurityContextLogoutHandler` → `findById`). `RedisSessionMapper` throws `IllegalStateException`, which `SafeSessionRepository` does not catch, so the request returns 500. Proof first: an API IT signs in, replaces the session hash with only `lastAccessedTime`, then POSTs `/logout` and GETs `/api/me`. Both must be red before the fix. Fix in `SafeSessionRepository.findById`: a session hash that cannot be mapped is deleted and treated as absent (never filled in with defaults). Also handle the "Session was invalidated" save only if a test shows it reachable over HTTP. Then run the e2e repeat as confirmation (D3 step 2), with `stack.log` kept per run if that is the `Makefile:173` one-liner. In the report, state the link to the e2e flakes as strongly indicated, not observed. `cluster-e2e` is required since app code changes.
- **A3 (C3).** Three listeners are reachable from `PaymentShopIT`: `notification.order-confirmation`, `payment.refund` and `fakepsp.webhook-sender`. After the wait, the hook asserts that no `FAILED` row has a `listener_id` other than `notification.order-confirmation`, so refund and webhook-sender failures still fail the test.
- **A4 (C4).** Statuses are `PUBLISHED`, `PROCESSING`, `COMPLETED`, `FAILED`, `RESUBMITTED`. Wait predicate: `count(*) FROM event_publication WHERE status IS DISTINCT FROM 'FAILED'` = 0.
- **A5 (C5).** Freeze in `RateLimitIT` (`@BeforeEach`), not `RateLimitITSupport`, because `RateLimitOutageIT` needs a moving clock for its backoff. Expected: Retry-After 2, hourly 119, inherited 118.
- **A6 (C7).** The mail failure came 3.1 s after the webhook, so its cause is unknown, not the connect timeout. It stays out of scope.
- **A7 (C8).** `--cpus=2` runs use a `MVN_DOCKER` override; record the exact command.
- **Rejected: C6.** `OutboxIT` and `EventRetryJobIT` clean up in their own `@AfterEach`. That predates this work and is not a flake source; noted only.
