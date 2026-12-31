# Fix: guard pin for the Keycloak import command (branch `fix/import-command-pin` from `main` at `b2da735`)

## Problem

PR #53 (Keycloak 26.8.4) adds `--spi-connections-jpa--quarkus--migration-strategy=update` to the `import` commands, because `import` otherwise refuses a database that an older Keycloak wrote (amendment K6 of its brief), and updates the pin in `make/public-workload-lib.jq`. Its `gitops-verify` fails: the job checks the pull request's manifests with `main`'s guard, which pins the old command. That is by design (ADR 0014), so nothing inside PR #53 can turn it green.

## Design

1. The public guard accepts exactly two `import` commands, compared as whole arrays: today's, and today's with that option at the end. The `keycloak` start command keeps one. No manifest and no expected file changes.
2. Fixtures: the new command passes; another strategy, a further option or shell command after it, a shell command before it, another shell, and the import command on the server container are refused, each with the expected file regenerated, so only the pin can refuse them.
3. `docs/release-and-rollback.md` describes the two-step procedure.
4. After the merge, the owner updates PR #53 from `main`. PR #53 keeps only the new command and adds a fixture that refuses the old one (`bad-keycloak-import-without-migration-with-expected-regenerated`); without that, nothing ends the transition.

The cloud guard also pins an `import` command, but `gitops-verify` does not run it, so PR #53 changes it alone.

## Rejected

- **Merging PR #53 past the red check:** the ruleset allows it, but the check is the only one that verifies signatures on a pull request.
- **Letting `gitops-verify` use the pull request's guard:** a pull request could then weaken its own check.
- **A pattern instead of two exact commands:** it would accept commands nobody reviewed.

## Risk

Until PR #53 merges, a pull request could add or leave out the option without failing the pin. `make/public-render.expected.json` still shows that change in the job summary for review. With the option, `import` may change the schema of Keycloak's database, which an upgrade needs.

## Test plan

`make public-guard-test k8s-public-guard`; the `gitops-verify` guard steps with this tree as the base and PR #53 as the head; `make ci`. One security reviewer (owner's request), who also covers the design; no separate challenger, because the change is one rule.
