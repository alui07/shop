# The grammar of deploy/versions.mk (amendments E41, E42, K20 of the slice 6c brief). Included from the Makefile;
# the rules are make/versions-lint.sh, run in the k8s-tools image on a read-only repository.

VERSIONS_LINT_CASES := deploy/testdata/versions-lint/cases.tsv
versions_lint_run = docker run --rm --pull=never --network none --user $(HOST_UID):$(HOST_GID) -v $(CURDIR):/work:ro

.PHONY: versions-lint versions-lint-test

versions-lint: k8s-tools ## Check that deploy/versions.mk holds only comments and NAME_(IMAGE|VERSION|REF|SHA256) := pin lines
	@$(versions_lint_run) -w /work $(K8S_TOOLS_IMAGE) sh make/versions-lint.sh deploy/versions.mk && echo "versions-lint: ok"

# $(VERSIONS_LINT_CASES) holds one case per line (format in make/versions-lint-test.sh): an edit of deploy/versions.mk.
# good-* cases must pass and bad-* cases must fail with their expected text. Run by make/run-fixtures.sh.
versions-lint-test: k8s-tools ## Run the versions-lint fixtures
	@rm -rf build/versions-lint-cases && mkdir -p build/versions-lint-cases
	@$(versions_lint_run) -v $(CURDIR)/build:/work/build -w /work $(K8S_TOOLS_IMAGE) sh make/versions-lint-test.sh $(VERSIONS_LINT_CASES) build/versions-lint-cases
	@sh make/run-fixtures.sh "versions lint" build/versions-lint-results 8 build/versions-lint-cases/cases.tsv -- \
		$(versions_lint_run) -w /work $(K8S_TOOLS_IMAGE) sh make/versions-lint.sh
