# Flyway migration lint (slice 6b, M10). Included from the Makefile; the rules live in make/migration-lint.sh and make/migration-lint-contract.awk.

# The branch the pull request merges into. The base commit is `git merge-base HEAD $(MIGRATION_BASE)`; CI checks out full history.
MIGRATION_BASE ?= origin/main

migration_lint_run = docker run --rm --pull=never -i --network none $(AS_HOST) -e MIGRATION_BASE=$(MIGRATION_BASE) -v $(CURDIR):/work:ro

.PHONY: migration-lint migration-lint-test

migration-lint: k8s-tools cache-dirs ## Check the Flyway migrations against the base: base files untouched, new versions above it, contract rules (MIGRATION_BASE=origin/main)
	@$(migration_lint_run) -w /work $(K8S_TOOLS_IMAGE) sh make/migration-lint.sh lint

# The repository is read-only; only build/ is writable, for the temporary repositories of the cases.
migration-lint-test: k8s-tools cache-dirs ## Run the migration lint against temporary git repositories, one per rule
	@mkdir -p build && $(migration_lint_run) -v $(CURDIR)/build:/work/build -w /work $(K8S_TOOLS_IMAGE) sh make/migration-lint.sh test
