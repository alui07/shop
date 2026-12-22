# Fix: Vite dev server RCE, GHSA-p4f5-76q4-ffq7 (branch `fix-vite-dev-server-rce` from `main`)

Found 2026-12-19: Dependabot alerts #11 (`apps/web/package.json`) and #12 (`apps/web/pnpm-lock.yaml`), opened 2026-12-17, are the same advisory. Neither PR #29, #30 nor #31 touched Vite.

## Evidence

- Advisory GHSA-p4f5-76q4-ffq7 / CVE-2026-140097, critical, published 2026-12-16, listed in CISA KEV (`gh api /advisories/GHSA-p4f5-76q4-ffq7`, read 2026-12-19). The dev server's `__vite-browser-external:<suffix>` and `__vite-optional-peer-dep:<suffix>` virtual modules embed the URL-derived id unescaped. An HTTP request can make the server read files past `server.fs` and run code through the `eval` used for `new Worker` and `import.meta.glob`. It only affects a dev server exposed to the network.
- Vulnerable `>= 8.3.0, < 8.3.7`, patched in 8.3.7 (the alert's range). Other ranges for 8.2, 8.1, 7.x and <=6.x don't apply.
- The repo is exposed: `apps/web/vite.config.ts:24` sets `server.host: '0.0.0.0'` for the compose dev stack (`make dev`). The built web image serves static files with nginx and doesn't run Vite. Vite is only used at build time there.
- Current pin: `"vite": "8.3.6"` (`apps/web/package.json:51`). The lockfile has one copy, `vite@8.3.6`, used by `@vitejs/plugin-react`, `@tailwindcss/vite`, `@tanstack/router-plugin` (through `unplugin`) and `vitest`.
- npm registry (`registry.npmjs.org/vite`, read 2026-12-19): 8.3.7 was published 2026-11-09T10:25Z, 40 days ago, so it passes `minimumReleaseAge: 10080`. Its dependencies match 8.3.6 except `rolldown` `~1.2.16` -> `~1.2.18`, and the lockfile already resolves `rolldown@1.2.18`. Its peer dependencies are the same as 8.3.6.
- The 8.3.7 release notes (GitHub, 2026-11-09) list the Rolldown 1.2.18 update (`517affb`, one of the advisory's fix commits), lint rules, tests and build sourcemaps. The rest of the fix was kept out of the notes until disclosure.

## Goal and scope

Move `apps/web` to Vite 8.3.7 so both alerts close. Out of scope: Vite 8.3.8 or 8.4.x, `server.host`, other dependencies, `tests/e2e` (it doesn't depend on Vite).

## Design

Set `"vite": "8.3.7"` in `apps/web/package.json` (exact pin, like every other entry) and regenerate `apps/web/pnpm-lock.yaml` with `pnpm install --no-frozen-lockfile` in the `WEB_RUN` container (`make -n web-deps` prints the command; precedent in `fix-lint-deps-cves-brief.md` A4). No Makefile target writes lockfiles, and none should be added. The expected lockfile change is the importer's `vite` specifier and version, the `vite@8.3.7` package and snapshot entries with their integrity hash, and every snapshot key that embeds `vite@8.3.6(...)`. Nothing else should change. Any other change is a finding.

## Rejected alternatives

- **8.3.8** (2026-11-11, also patched): it adds unrelated build and CSS changes. The owner approved 8.3.7, and Renovate can propose later patches.
- **8.4.x**: a minor bump, and 8.4.4 (2026-12-15) is inside the age gate.
- **pnpm override** (`vite@<8.3.7: 8.3.7`): Vite is a direct dependency, so the pin itself is the right place. An override would leave `package.json` and alert #11 showing 8.3.6.
- **Binding the dev server to localhost only**: compose needs `0.0.0.0` inside the container to publish the port. A safeguard there is separate work, and the patch fixes the flaw anyway.

## Work split

- **T1 (web):** `apps/web/package.json` (the `vite` line only) and `apps/web/pnpm-lock.yaml`.
- Orchestrator: this brief, `docs/plans/STATUS.md`.

## Test plan

1. `make web-deps` (the frozen install accepts the new lockfile, and the supply-chain policy passes).
2. `make web-lint web-test web-build` (100% coverage; the build uses Vite).
3. `make generate`: no diff (the route tree comes from `@tanstack/router-plugin`, which runs on Vite).
4. `git diff --stat`: only the two T1 files and the plan files. The lockfile diff is limited to Vite entries, as described under Design.
5. Orchestrator: `make -k ci` (includes `scan-fs`, which reads the lockfile, and compose e2e on the dev images), then `make cluster-up deploy cluster-e2e` (app code changed, per CLAUDE.md), then `make dev` and load http://localhost:5173 (the slice touches the dev server).

## Risks

- A hidden behaviour change in 8.3.7 beyond the release notes. Lint, the unit tests, the build and both e2e runs cover this.
- `pnpm install --no-frozen-lockfile` re-resolves ranges and may pull in unrelated updates. Test plan step 4 catches that, and the lockfile diff must stay limited to Vite.

## Amendments (challenge 2026-12-19, `build/reports/fix-vite-dev-server-rce/challenge.md`)

- **A1 (F1).** In Vite 8 the flaw is in Rolldown (the advisory's notes on the fixes say 8.3.7 depends on the Rolldown 1.2.17 fix; npm never published 1.2.17, so 1.2.18 is the first fixed release). `v8.3.6...v8.3.7` contains only one fix commit, `517affb` (Rolldown 1.2.18). The escape fixes #24043 and #24044 went to `v7` and `v6`. The lockfile already resolves `rolldown@1.2.18`, so the installed dev server probably already runs the fixed code. Evidence line 12 ("the rest of the fix was kept out of the notes") and Risk 1 are wrong. The bump is still needed: 8.3.6's `~1.2.16` range would allow an unfixed Rolldown in any fresh resolution, and the alerts stay open until the pin moves. "Do nothing" is therefore rejected.
- **A2 (F2).** The dev server isn't exposed beyond the host. `deploy/compose/compose.yaml:160` publishes `127.0.0.1:5173:5173`, and `0.0.0.0` applies only inside the container. Only the host's loopback and containers on the compose network can reach it. This lowers the risk but doesn't change the design.
- **A3 (F3).** The release-age gate is enforced by T1's `pnpm install --no-frozen-lockfile`, not by `make web-deps`. The frozen install in test step 1 only proves the new lockfile is accepted.
- **A4 (F4).** Add a manual check with `make dev` running, based on the advisory's proof of concept:
  1. `curl -s -o /dev/null -w '%{http_code}' http://localhost:5173/@fs/etc/hostname` returns `403`.
  2. Send one injection request to `/@id/__vite-browser-external:` with an `import '/etc/hostname'` suffix.
  3. Repeat step 1. It still returns `403`.

  Record the result in `STATUS.md`.
- **A5 (F5).** The expected lockfile diff is exactly 18 lines changed (`git diff --numstat` shows `18 18`):
  - the importer's specifier and version;
  - the `vite@8.3.7` key and its integrity, `sha512-oxh0dMxrayBr33ScJvvBJ2HBQ2jc1TBrXKR2NyL/MJ9WPuX19mN2DXWUmywKdyw5RFVQBo8hmtb2FMC0LHrnng==`;
  - 14 `vite@8.3.6(@types/node@26.6.6)(jiti@2.7.0)` references.

  The vite snapshot keeps `rolldown: 1.2.18`. Any other change is a finding.
- Noted (F6): Renovate has no open Vite PR. No action.
- **A6 (T1, 2026-12-20), corrects A5's count.** The real lockfile diff is `24 24`: the importer's specifier and version, the package key and integrity, and 20 references to `vite@8.3.6(@types/node@26.6.6)(jiti@2.7.0)` (6 `vite:` dependency lines plus 14 snapshot keys and values). A5 was counted by hand without a dry run. Every added line matches a removed line apart from the Vite version, except the integrity line, which matches A5. No other package changed.
