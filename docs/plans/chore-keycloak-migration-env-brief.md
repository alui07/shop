# Chore: set Keycloak's migration strategy once (branches `chore/migration-env-guard`, then `chore/migration-env`, from `main`)

Backlog item 6 in `STATUS.md` (owner decision 2026-12-31). Background: amendment K6 of `fix-keycloak-26-8-4-brief.md`.

## Problem

`--spi-connections-jpa--quarkus--migration-strategy=update` is repeated in four `import` commands (base, kind, public, cloud) and pinned in two guards. The overlays replace the whole command, so a new overlay can forget the option, and the kind command is not guarded.

## Goal

The option is set once, as `KC_SPI_CONNECTIONS_JPA__QUARKUS__MIGRATION_STRATEGY=update` in the `env` of the `import` container in `deploy/k8s/base/keycloak.yaml`. Every overlay inherits it, because kustomize merges `env` by name. The `keycloak` server container does not get it.

## Why two pull requests

The backlog item assumed one. `gitops-verify` checks a pull request's manifests with `main`'s public guard (ADR 0014), and that guard refuses both the unknown variable and the command without the option. So the guard must accept the new form first, as in `fix-import-command-pin-brief.md`. The cloud guard is not run by `gitops-verify` and changes in the second pull request alone.

## PR 1: the public guard accepts both forms

`make/public-workload-lib.jq`. The `import` container must match exactly one of two pairs, compared as whole values:

| | Command | Variable |
|---|---|---|
| today | today's, with the option | absent |
| new | today's without the option | exactly `{name, value: "update"}` |

- Every mix is refused: option and variable together, neither, another value, `valueFrom`, a repeated name.
- The variable stays refused on the `keycloak` container (closed name list).
- No manifest and no expected file changes.
- Fixtures in `deploy/k8s/testdata/public-guard/cases/{good,realm}.json`, each with the expected file regenerated, so that only the rule can refuse it: the new form passes; neither, both, a wrong value, a Secret as the source, and the variable on the server container are refused. Existing fixtures keep their meaning.
- Fixture counts in `README.md` and `tests/README.md` where they are stated.

## PR 2: move the option (after PR 1 is on `main`)

- `base/keycloak.yaml`: the variable on `import`, with the comment that explains it; the command loses the option. Kind, public and cloud commands lose it too.
- Public guard: only the new form is left. Cloud guard: `import_command` without the option, and `import_env_rules` requires exactly `update`.
- Fixtures: the old form is refused (this ends the transition); for both guards a missing and a wrong value.
- `make public-guard-expected-update cloud-guard-expected-update`, both diffs reviewed.
- Docs: ADR 0006, the cloud guide, the README known limit (kind inherits the variable now; upgrading an existing database in CI stays untested), backlog item 6.

## Rejected

- **Leaving it as it is:** it works, but the owner decided to remove the repetition.
- **`ENV` in the Dockerfile:** rejected in K6; it is less visible and would also reach the server.
- **Merging one pull request past a red `gitops-verify`:** it is the only check that verifies signatures on a pull request.
- **Allowing command and variable independently during the transition:** it would accept an `import` without migration.

## Tasks

One implementer per pull request; the changes are small and share files. One challenger for both, one reviewer each.

## Test plan

- PR 1: `make k8s-public-guard public-guard-test`, and the guard step of `gitops-verify` on a scratch tree that holds PR 2's public form; then `make ci`. No cluster run: no manifest, app or e2e code changes.
- PR 2: `make k8s-public-guard public-guard-test k8s-cloud-guard cloud-guard-test k8s-loadtest-guard loadtest-guard-test`; the import on a throwaway database written by 26.8.2, with the variable and without (the script of K6, adapted); `make ci`; `make cluster-up deploy cluster-e2e`; the public proof.

## Risks

- Until PR 2 merges, a pull request may use either form. Both migrate, so neither is weaker.
- A misspelt variable would be ignored silently by Keycloak. The guards pin name and value for public and cloud; the upgrade test on a 26.8.2 database proves that the name works.

## Amendments (challenge 2026-12-31: sound, 4 minor, all accepted)

Report: `build/reports/chore-keycloak-migration-env/challenge.md`. A scratch tree in PR 2's form fails today's public guard with exactly two errors (variable, command), so the split is needed and sufficient; the Keycloak 26.8.4 source maps the variable to the option.

- **C1.** PR 2 rewrites five existing cases in `cases/realm.json` whose edits contain the option (`without-migration`, `other-migration-strategy`, `option-after-migration`, `command-after-migration`, `server-runs-import-command`); otherwise one becomes a no-op and four fail for the wrong reason. It adds a case that refuses the old command. In PR 1, `without-migration` already covers "neither".
- **C2.** The pair rule gets its own message, apart from "the command differs from the pinned one": an unknown command keeps that message, and a known command with the wrong variable gets the new one. The PR 1 cases for both, a wrong value and `valueFrom` expect the new message. "Neither" keeps the command message. PR 2 needs an explicit rule, exactly one entry equal to `update`, because the name list does not require a variable to be present.
- **C3.** In base the variable goes last in the `import` env, after `JAVA_OPTS_KC_HEAP`, because a case in `cases/workloads.json` edits an entry by index.
- **C4.** The pending Deploy pull request merges before PR 2. Other open branches are updated from `main` after PR 2, because `gitops-verify` checks the branch head.
