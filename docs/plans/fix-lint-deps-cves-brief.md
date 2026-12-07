# Fix: Dependabot alerts from the Oxlint migration (branch `fix-lint-deps-cves`)

Found 2026-12-07: Dependabot opened alerts #5 to #10 after `597199f` (ESLint to Oxlint). Alert #1 is older.

The body's statements that alert #1 is redocly's 5.1.9 and is out of scope are wrong. See amendment A1.

## Alerts

| # | Package | Lockfile | Locked | Advisory | Vulnerable | Patched |
|---|---|---|---|---|---|---|
| 5 | cross-spawn | `apps/web` | 7.0.6 | GHSA-ghv9-86vm-4v8m (critical, Windows batch files) | >=7.0.0 <7.1.0 | 7.1.0 |
| 7 | cross-spawn | `apps/web` | 7.0.6 | GHSA-m6qr-m48x-3xhh (high, Windows) | >=7.0.4 <7.1.0 | 7.1.0 |
| 8 | cross-spawn | `apps/web` | 7.0.6 | GHSA-w3gc-668g-rf8f (high, Windows) | >=7.0.0 <7.1.1 | 7.1.1 |
| 6 | minimatch | `apps/web` | 10.2.6, 11.0.9 | GHSA-c859-jr93-m5j4 (medium) | >=7.4.0 <=11.0.7 | 11.0.8 |
| 9 | minimatch | `apps/web` | 11.0.9 | GHSA-3924-r96c-gp9w (low) | >=11.0.6 <=11.0.9 | 11.0.10 |
| 10 | minimatch | `tests/e2e` | 11.0.9 | GHSA-3924-r96c-gp9w (low) | >=11.0.6 <=11.0.9 | 11.0.10 |
| 1 | minimatch | `apps/web` | 5.1.9 | GHSA-g3hv-75wg-m249 (medium, DoS) | >=7.0.0 <11.0.1 | 11.0.1 |

All are development-scope, transitive. Source: `gh api repos/{owner}/{repo}/dependabot/alerts` and `gh api /advisories/<id>` on 2026-12-07.

## Where they come from

- `@cloudflare/oxlint-config` 0.2.0 → `@nkzw/oxlint-config` 4.1.0 → `eslint-plugin-perfectionist` 5.14.0 and `@nkzw/eslint-plugin` 3.0.0, both with an `eslint` peer that pnpm auto-installs. `eslint` brings `cross-spawn` and `minimatch` (directly and through `@eslint/config-array`). `@typescript-eslint/typescript-estree` 8.74.0 brings `minimatch` 11.0.9.
  - `apps/web`: `eslint` 10.14.0 → `cross-spawn` 7.0.6, `minimatch` 10.2.6; `@eslint/config-array` 0.23.5 → `minimatch` 10.2.6; typescript-estree → `minimatch` 11.0.9.
  - `tests/e2e`: `eslint` 10.16.0 → `cross-spawn` 7.1.2 (patched), `minimatch` 11.0.9; config-array 0.23.7 and typescript-estree → `minimatch` 11.0.9.
- Alert #1: `openapi-typescript` 7.13.0 (latest) → `@redocly/openapi-core` 1.34.24 → `minimatch` 5.1.9. Not from the Oxlint migration.

## Goal and scope

Clear alerts #5 to #10 by moving the lockfiles to patched versions. Out of scope: alert #1 (see Rejected alternatives), any change to lint rules, source code or other dependencies.

## Design

Add pnpm `overrides` to `apps/web/pnpm-workspace.yaml` and `tests/e2e/pnpm-workspace.yaml` (pnpm 12 reads overrides from the workspace file). Each override has a version selector that matches only vulnerable versions, so it rewrites nothing else and stops matching once upstream moves on:

`apps/web/pnpm-workspace.yaml`:
```yaml
overrides:
  cross-spawn@>=7.0.0 <7.1.1: 7.1.2
  minimatch@>=10.0.0 <11.0.10: 11.0.10
```

`tests/e2e/pnpm-workspace.yaml`:
```yaml
overrides:
  minimatch@>=10.0.0 <11.0.10: 11.0.10
```

The minimatch selector starts at 10.0.0 so the 5.x copy used by `@redocly/openapi-core` stays on 5.1.9.

Versions and the 7-day gate (`minimumReleaseAge: 10080`), npm registry `time` field checked 2026-12-07 22:00 UTC:
- `cross-spawn` 7.1.2: published 2026-11-29. (8.0.0 exists but is a major bump; not needed.)
- `minimatch` 11.0.10: published 2026-11-30T19:39Z, about 7 days 2 hours old. 11.0.11 (2026-12-07) is too new.

Compatibility: `eslint` 10.16.0 and `@eslint/config-array` 0.23.7 already use `minimatch` 11 in `tests/e2e`, so moving 10.14.0 and 0.23.5 from 10.2.6 to 11.0.10 follows upstream. The challenger should confirm that minimatch 11 keeps the named `minimatch` export eslint 10.14 imports. Oxlint only loads these packages through its JS plugins, and `make web-lint e2e-lint` proves the plugins still load.

### Rejected alternatives

- Bumping `@cloudflare/oxlint-config`: 0.2.0 is the latest; the chain sits in `@nkzw/oxlint-config`'s plugin peers.
- Pinning `eslint` to 10.16.0 through an override: fixes cross-spawn in `apps/web` but leaves `minimatch` 11.0.9 (#9, #10), so minimatch overrides are needed anyway.
- Fixing alert #1 by forcing `minimatch` 11 on redocly: `@redocly/openapi-core/lib/utils.js` does `const minimatch = require("minimatch"); minimatch(url, pattern)`. That only works with the v5 default export and would break `make generate`. There is no patched 5.x, and `openapi-typescript` 7.13.0 is the latest. Risk is low: build-time only, and the patterns come from our own config. Recommendation: the owner dismisses #1 as "tolerable risk" with this reason. Not done by an agent because it is an outward-facing action.

## Tasks

Run each in the container from the Makefile's `WEB_RUN`/`E2E_RUN` (`make -n web-deps` prints it), with `pnpm install` instead of `pnpm install --frozen-lockfile`. No Makefile target writes lockfiles; do not add one.

1. **web**: owns `apps/web/pnpm-workspace.yaml`, `apps/web/pnpm-lock.yaml`. Add the overrides and regenerate the lockfile.
2. **e2e**: owns `tests/e2e/pnpm-workspace.yaml`, `tests/e2e/pnpm-lock.yaml`. Same.

There are no docs tasks. The orchestrator records the work in `STATUS.md`.

## Test plan

- Lockfiles: `grep -nE "^  (cross-spawn|minimatch)@" <dir>/pnpm-lock.yaml` shows only `cross-spawn@7.1.2`, `minimatch@11.0.10`, and in `apps/web` also `minimatch@5.1.9`.
- `make web-deps e2e-deps` (frozen install accepts the new lockfiles).
- `make web-lint e2e-lint web-test`.
- `make generate` leaves no diff (redocly still works).
- Orchestrator: `make ci`. No app, deploy or runtime e2e code changes and these are dev-only packages, so no cluster run.

## Risks and open questions

- If pnpm picks a different version for a selector-scoped override, or rejects the range syntax, fall back to the unscoped form for `cross-spawn` and to `minimatch@>=10: 11.0.10`, and report it.
- Renovate may want to bump the override pins. That is harmless; the selectors keep it limited to the vulnerable ranges.

## Amendments (design challenge 2026-12-07; override the body)

- A1 (major, accepted): alert #1 is from `minimatch` 10.2.6 (`eslint` 10.14.0 and `@eslint/config-array` 0.23.5), not redocly's 5.1.9, which is outside GHSA-g3hv's `>=7.0.0 <11.0.1` range. The same override fixes it, so #1 is in scope and no dismissal is needed. Scope is alerts #1 and #5 to #10. The `>=10.0.0` lower bound stays, to leave redocly's 5.1.9 (not vulnerable) alone. The redocly rejected alternative no longer applies. Test plan: after merge, confirm Dependabot closes #1 and #5 to #10.
- A2 (minor, accepted): oxlint does not run ESLint's own minimatch code (`eslint-helpers.js`, config-array). Compatibility rests on a static check: eslint 10.14.0 uses `require("minimatch").Minimatch` with `{ dot: true }`, config-array 0.23.5 uses `import { Minimatch }`, and typescript-estree uses the named `minimatch`. minimatch 11 exports all of these. `make web-lint e2e-lint` only proves the JS plugins load.
- A3 (minor, accepted): Renovate may open a `cross-spawn` 8 major PR on the override. Reject it, because 8 breaks eslint 10.14's `^7` range. This goes in Risks instead of "harmless".
- Noted: the challenger's dry run (`pnpm install --lockfile-only`, pnpm 12.21.0) changed only the cross-spawn and minimatch entries and the `overrides:` block, and passed the supply-chain policy. It printed a peer-dependency warning; implementers compare it with a run before the change. `make scan-fs` may currently fail on cross-spawn GHSA-ghv9 (critical) and should pass after the change.
- A4 (review r1, accepted): use `pnpm install --no-frozen-lockfile`. Plain `pnpm install` runs frozen in the tools container and fails with `ERR_PNPM_LOCKFILE_CONFIG_MISMATCH`.
