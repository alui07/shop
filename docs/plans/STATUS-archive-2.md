# Status archive 2: fixes after slice 6

Finished and merged. Moved here from `STATUS.md` on 2027-01-01 to keep that file under 500 lines. The live resume point is `STATUS.md`.

## Fix: intermittent tests (brief `fix-flaky-tests-brief.md`, branch `fix-flaky-tests` from `main`)

Owner request 2026-12-09. One challenger, one reviewer.

| Step | State |
|---|---|
| Brief | done 2026-12-09: F1 `RateLimitIT` real-time refill (freeze the test clock, exact assertions); F2 payment settle hook needs the confirmation mail to succeed (wait for in-flight work only); F3 e2e sign-out 500 (reproduce with API logs, then fix) |
| Design challenge | done 2026-12-09 (`build/reports/fix-flaky-tests/challenge.md`): blocker C1 two-limit rules refill on every new pod (Bucket4j matches unnamed bandwidths only when there is one), so a production fix; C2 logout 500 from a partial session written back after deletion (deterministic IT); C3 the hook must still fail on refund and webhook-sender failures; C4, C5, C7, C8 minor. Accepted as A1 to A7; C6 rejected (pre-existing) |
| Implementation | T1 done 2026-12-09 (`build/reports/fix-flaky-tests/t1.md`): bandwidth ids (A1 red at 120, green at 118), frozen clock in `RateLimitIT` (red with a 2.5 s sleep, green after), `awaitNoneInFlight` plus the other-listener check (red with Mailpit frozen, green after); `RateLimitIT`, `WebhookIT`, `PaymentRaceIT` 5/5 at `--cpus=2`; `make test` green at 100%. T2 done (`t2.md`): `SafeSessionRepository.findById` also drops a session whose hash fails to map (`IllegalStateException`); new `SessionStoreIT` case red on the old code (`/logout` 500, `creationTime key must not be null`), green after; `make test` 704 at 100%; sign-out specs `--repeat-each=10 --workers=6` 161 passed, 3 runs. Link to the e2e flakes strongly indicated, not observed |
| Integration | first `make -k ci` stopped: it overlapped the owner's own `make -k ci` (shared `build/gitops-guard-results`). The owner's `make -k ci` 2026-12-09 green (`integ/ci-owner.log`: API 704 at 100%, web 501, compose e2e 105 passed). Owner approved `make gitops-down deploy cluster-e2e`: green (`integ/cluster.log`: 105 passed, 1 skipped; NetworkPolicy 27/27; PDB and metrics checks pass; `cluster-pins-check` green) |
| Review | round 1 2026-12-09 APPROVE (`review-r1.md`), minors only. m1 a stopped connection factory at shutdown logs "Dropping a session" although nothing is dropped (recorded, no code). m2 the new IT writes `lastAccessedTime` as an `Instant`, Spring Session writes epoch-millis `Long` (fixed: `toEpochMilli()`; `SessionStoreIT` 4/4 and `api-lint` green). m3 and m4 recorded below |
| Owner commits | final `make ci` green 2026-12-09 after the m2 fix (`integ/ci-final.log`: API 370 + 704 at 100%, web 501, compose e2e 105 passed 1 skipped); commands handed to the owner. PR #29 merged 2026-12-09 (`8fa6a4a`), `main` CI green (run 48412953039); digest bump PR #30 merged (`138d349`), `main` CI green (run 48425155724) |

### Changes to the brief (fix-flaky-tests)

- A1 rollout effects (review m3): Bucket4j matches stored bandwidths only by an equal id, so the first deploy refills every rule's buckets once (not only the two-limit rules). A rollback, or an old pod that starts late, writes id-less configurations again, and after a rollback the two-limit rules refill on every pod start. A future change to a limit's period resets that bandwidth to full capacity instead of carrying tokens over proportionally.
- Remaining gap (review m4): a request racing a logout can still get a 500 when its save finds the session deleted ("Session was invalidated"). Per A2 it was left alone, because no test shows it reachable over HTTP.
- The work is on the merged `slice-6c-cloud` checkout; the handoff creates `fix-flaky-tests` from `main`.

## Fix: Vite dev server RCE, GHSA-p4f5-76q4-ffq7 (brief `fix-vite-dev-server-rce-brief.md`, branch `fix-vite-dev-server-rce` from `main` at `8eefb1e`)

Found 2026-12-19: Dependabot alerts #11 and #12 are one critical advisory against `vite` 8.3.6 in `apps/web`. The dev server binds `0.0.0.0` inside its container, and compose publishes it on `127.0.0.1` only (A2). The owner approved the 8.3.7 bump. One challenger, one reviewer.

| Step | State |
|---|---|
| Brief | done 2026-12-19: exact pin 8.3.7 (published 2026-11-09, past the age gate; only the dependency change is `rolldown` `~1.2.18`, already locked), lockfile regenerated in `WEB_RUN` |
| Design challenge | done 2026-12-19 (`build/reports/fix-vite-dev-server-rce/challenge.md`): sound, no blocker. All findings accepted as A1 to A5. A1: the Vite 8 fix is in Rolldown 1.2.18, already locked, but the bump is still needed. A2: compose publishes on `127.0.0.1` only. A3: the age gate runs at the T1 install. A4: manual proof-of-concept check. A5: the expected lock diff is 18/18 lines. The lockfile dry run was not done: Docker Desktop is not running |
| Blocked | 2026-12-19: Docker Desktop is not running (`npipe dockerDesktopLinuxEngine` unreachable). T1 and integration wait for the owner to start it. Unblocked 2026-12-20 |
| Implementation | T1 in progress 2026-12-20. Pin and lockfile done; the lock diff is 24/24, all Vite (the orchestrator checked every line). A6 corrects A5's count. T1 done 2026-12-20 (`build/reports/fix-vite-dev-server-rce/t1.md`): `web-deps`, `web-lint`, `web-test` (100%), `web-build` and `generate` (no diff) all exit 0 |
| Integration | 2026-12-20 (`build/reports/fix-vite-dev-server-rce/integ/`): `make -k ci` green (`ci.log`: API 704, web 501 at 100%, all scans pass with no Vite finding in `fs.json`, compose e2e 105 passed 1 skipped). `make cluster-up deploy cluster-e2e` green (`cluster.log`: 105 passed, 1 skipped; NetworkPolicy 27/27). `make dev` (`dev.log`): the web container runs vite 8.3.7 and http://localhost:5173 returns 200. A4 check (`poc.log`): `/@fs/etc/hostname` returned 403 before and after the `/@id/__vite-browser-external:` injection request, which only got the SPA index back. Stack stopped with `make down` |
| Review | round 1 2026-12-20 APPROVE (`build/reports/fix-vite-dev-server-rce/review-r1.md`). One minor: this section's intro called the dev server `0.0.0.0` without the A2 qualifier (fixed). Note: a Trivy count of 0 doesn't show its database knows this advisory. The real confirmation is Dependabot closing #11 and #12 after the merge |
| Owner commits | `make ci` green 2026-12-20 (integration run above; only `STATUS.md` changed since). Merged as PR #34 (`9509fff`) |
