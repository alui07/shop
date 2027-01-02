# Chore: minimatch alerts and random `k8s-lint` failures (suggested branch `chore/tooling-fixes` from `main` at `6296943`)

## Goal

Backlog items 7 and 5 of `STATUS.md`:

1. Close Dependabot alerts #13 to #18 (minimatch; 2 medium, 4 low). It is a development tool dependency of ESLint and typescript-eslint in `apps/web` and `tests/e2e`. Dependabot cannot fix it, because an override in both `pnpm-workspace.yaml` files pins 11.0.10.
2. Stop `make k8s-lint` failing at random. kubeconform tries the Kubernetes schema repository first for every kind, CRDs included. Those files do not exist, GitHub answers some of the requests with 503 instead of 404, and kubeconform then stops with an error. It caches only successful downloads, so these lookups repeat on every run, even with a full cache.

Out of scope: minimatch 5.1.9 (used by `@redocly/openapi-core`, no open alert), other dependency updates, downloads that fail while the cache is cold, schema pins.

## Versions (checked 2027-01-02 03:52 UTC; gate: published before 2026-12-26 03:52 UTC)

| Package | Version | Published | Source |
|---|---|---|---|
| `minimatch` | 11.0.27 | 2026-12-26 01:35 UTC | registry.npmjs.org. The alerts need 11.0.25 or later; 11.0.28 and later are too new |
| `@isaacs/nonrecursive-glob-match` (`^1.1.13`) | 1.1.13 | 2026-12-25 17:58 UTC | registry.npmjs.org |
| `brace-expansion` (`^5.1.6`) | 5.1.6 | 2026-12-17 09:29 UTC | registry.npmjs.org |

## Design

1. In both `pnpm-workspace.yaml` files the override becomes `minimatch@>=10.0.0 <11.0.25: 11.0.27`. Regenerate each lockfile with pnpm in the tools container; only minimatch and its dependencies may change.
2. `KUBECONFORM_ARGS` in the `Makefile` gets one `-schema-location` instead of two. kubeconform 0.8.0 renders the location as a Go template (`pkg/registry/registry.go`), so a condition on `.Group` picks the repository: the built-in groups go to the Kubernetes schemas, everything else to the CRD catalogue. `.Group` is `v1` for core kinds. The built-in groups are listed by name, because `gateway.networking.k8s.io` is a CRD group and a suffix rule would misplace it. List the groups the repo renders today plus the common built-in ones (`batch`, `rbac.authorization.k8s.io`, `storage.k8s.io` and similar).

A built-in group missing from the list fails with "could not find schema" and a catalogue URL, so the mistake is visible and never skips validation. `-ignore-missing-schemas` stays off.

## Rejected

- **Retrying `k8s-lint`:** kubeconform already retries twice, and the useless requests stay.
- **Trying the CRD catalogue first:** moves the same problem to the built-in kinds.
- **Two kubeconform runs with `-skip`:** two lists of kinds to maintain.
- **Committing the schemas:** many generated files to keep in step with the charts.

## Tasks

One implementer: `Makefile` (`KUBECONFORM_ARGS` only), `apps/web/{pnpm-workspace.yaml,pnpm-lock.yaml}`, `tests/e2e/{pnpm-workspace.yaml,pnpm-lock.yaml}`.

## Test plan

1. `git diff` of both lockfiles shows only minimatch and its dependencies; no minimatch 10.x or 11.x below 11.0.25 remains.
2. `make web-lint e2e-lint web-test`.
3. `make k8s-lint` three times in a row. The resource counts in the summaries equal those of the old arguments, with no skipped resources.
4. With the cache filled, one overlay render (`public`, which has CRDs) validates with `--network none`. The old arguments fail the same way offline, which proves the lookups are gone.
5. Strictness kept: an unknown field in a Deployment and in an HTTPRoute each still fail.
6. `make ci`, then `make cluster-up deploy cluster-e2e`, because files under `tests/e2e` change.

## Risks

- A minimatch change could alter which files ESLint checks: compare the linted file lists before and after.
- kubeconform's template fields are not a documented contract for conditions; the version is pinned, and a change would fail the lint.

## Amendments (challenge 2027-01-02, all six findings accepted, all minor; they override the body)

- **T1.** `https://raw.githubusercontent.com/` comes before the `{{if}}` and `.json` after the `{{end}}`: kubeconform requires the raw location to start with `http` and end in `json`. `eq` takes several arguments: `{{if eq .Group "v1" "apps" …}}`.
- **T2.** The built-in groups go in a variable `K8S_BUILTIN_GROUPS` beside `KUBECONFORM_ARGS`, and the template quotes them with `$(patsubst %,"%",$(K8S_BUILTIN_GROUPS))`.
- **T3.** A built-in group missing from the list fails with "could not find schema for <Kind>", without a URL, and exit code 1. It is still never skipped; the variable name leads to the cause.
- **T4.** Regenerate the lockfiles with `pnpm install --lockfile-only` in the tools container (no make target does this). Registry metadata lines, such as a new `deprecated:` note, may also change; none did.
- **T5.** The lint is Oxlint, which loads typescript-eslint packages through its JS plugins. So the first risk is a plugin that fails to load with minimatch's new entry points, which `make web-lint e2e-lint` covers; no file lists are compared.
- **T6.** Test 4: the new arguments pass offline, the old ones fail on CRD kinds. After the merge, check that alerts #13 to #18 are closed.
