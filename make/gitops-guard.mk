# Guard for overlays/gitops and its fixtures. Included from the Makefile; the checks are the jq programs make/gitops-{overlay,kustomization,render,project,application,route}.jq, run by make/gitops-yaml.sh on parsed YAML.

GITOPS_K8S_DIR ?= deploy/k8s
GITOPS_VERSIONS_FILE ?= deploy/versions.mk
GITOPS_BASE_VERSIONS_FILE ?= deploy/versions.mk
# The AppProject and Application the guard trusts: the checkout that runs it, never the tree under test (gitops-verify does not set this).
GITOPS_TRUST_DIR ?= deploy/gitops
GITOPS_LINKS_DIR := build/gitops-guard-links
GITOPS_GUARD_DIR := build/gitops-guard
GITOPS_GUARD_FIXTURES := deploy/k8s/testdata/gitops-guard
GITOPS_GUARD_TRUST := deploy/k8s/testdata/gitops-guard-trust
GITOPS_PROJECT_FIXTURES := deploy/k8s/testdata/gitops-project
GITOPS_APPLICATION_FIXTURES := deploy/k8s/testdata/gitops-application
GITOPS_ROUTE_FIXTURES := deploy/k8s/testdata/gitops-route
GITOPS_ROUTE_FILE := deploy/gitops/argocd-route.yaml
# overlays/public: the server files and the expected file of the tree under test (gitops-verify passes the pull request's copies; both are only parsed).
PUBLIC_SERVER_DIR ?= deploy/server
PUBLIC_EXPECTED ?= make/public-render.expected.json
PUBLIC_GUARD_FIXTURES := deploy/k8s/testdata/public-guard
gitops_yaml = K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-yaml.sh
gitops_guard_run = K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) VERSIONS_FILE=$(GITOPS_VERSIONS_FILE) BASE_VERSIONS_FILE=$(GITOPS_BASE_VERSIONS_FILE) TRUST_DIR=$(GITOPS_TRUST_DIR) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-guard.sh

.PHONY: k8s-public-guard public-guard-test public-guard-expected-update k8s-gitops-guard gitops-guard-test gitops-project-test gitops-application-test gitops-route-test gitops-yaml-json argocd-values-json gitops-route-check gitops-project-check gitops-application-check gitops-trust-check

# The files gitops-up applies from the working tree (AppProject, Application, route, Argo CD values) are parsed with Helm's parser and checked as JSON by
# make/gitops-yaml.sh and the make/gitops-*.jq programs (M56 to M58, M62). Variables go on the make command line; paths are repo-relative.
#   make gitops-yaml-json IN=<file.yaml> OUT=<file.json>        every document parsed and written as one v1 List
#   make argocd-values-json IN=<values.yaml> OUT=<values.json>  Helm's values loader, checked, written as JSON
#   make gitops-route-check | gitops-project-check | gitops-application-check IN=<file.yaml> [OUT=<file.json>]   (project also WHITELIST=<whitelist.tsv>)
#   make gitops-trust-check GITOPS_TRUST_SRC=<dir with project.yaml application.yaml argocd-route.yaml argocd-values.yaml> GITOPS_TRUST_OUT=<dir>
#       checks all four and writes project.json, application.json, route.json (each a v1 List for kubectl apply -f), values.json (for helm -f) and whitelist.tsv.
# A failure prints 'gitops-guard: <kind>: <reason>' lines to stderr and exits non-zero; gitops-trust-check then leaves no JSON in the out directory.
gitops-yaml-json: k8s-tools
	@$(gitops_yaml) yaml-json "$$IN" "$$OUT"

argocd-values-json: k8s-tools
	@$(gitops_yaml) values-json "$$IN" "$$OUT"

gitops-route-check: k8s-tools
	@$(gitops_yaml) check route "$$IN" "$${OUT:-}"

gitops-project-check: k8s-tools
	@$(gitops_yaml) check project "$$IN" "$${OUT:-}" "$${WHITELIST:-}"

gitops-application-check: k8s-tools
	@$(gitops_yaml) check application "$$IN" "$${OUT:-}"

gitops-trust-check: k8s-tools
	@$(gitops_yaml) trust-check "$$GITOPS_TRUST_SRC" "$$GITOPS_TRUST_OUT"

# Static checks of the overlay file (A0, A5), of every kustomization under the tree (A18, A19) and of the render of $(GITOPS_K8S_DIR)/overlays/gitops. GITOPS_K8S_DIR may name another repo-relative tree, such as a pull request head.
k8s-gitops-guard: k8s-tools
	@$(gitops_guard_run) $(GITOPS_K8S_DIR) $(GITOPS_GUARD_DIR)/tree

# The same checks on overlays/public, plus make/public-render.jq: the parsed render and the server files against PUBLIC_EXPECTED and fixed rules,
# the images and markers against overlays/gitops, and the Application as platform.sh patches it.
k8s-public-guard: k8s-tools ## Check overlays/public and deploy/server against the rules and the expected file
	@PUBLIC_SERVER_DIR=$(PUBLIC_SERVER_DIR) PUBLIC_EXPECTED=$(PUBLIC_EXPECTED) $(gitops_guard_run) --overlay public $(GITOPS_K8S_DIR) $(GITOPS_GUARD_DIR)/public-tree

# Review the diff: it is the list of what changes on the public server's surface. Always from this checkout, never from GITOPS_K8S_DIR.
public-guard-expected-update: k8s-tools ## Rewrite make/public-render.expected.json from overlays/public and deploy/server (review the diff)
	@$(gitops_guard_run) --overlay public --update deploy/k8s $(GITOPS_GUARD_DIR)/public-update

public-guard-test: k8s-tools ## Run the public guard fixtures
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) GUARD_OVERLAY=public \
	sh make/gitops-guard-test.sh $(PUBLIC_GUARD_FIXTURES)/cases $(GITOPS_GUARD_TRUST)

# deploy/k8s/testdata/gitops-guard/cases/*.json list the guard cases, one file per rule group (long YAML bodies are in files/): each edits the real overlay (jq over its parsed form, or sed over its text), adds files under deploy/k8s, or
# swaps the versions file, the AppProject and Application copy or the k8s directory (the header of make/gitops-guard-test.sh lists every input). good-* cases must pass; bad-* cases must
# fail with their expected text. The cases are built under build/gitops-guard-cases and run by make/run-fixtures.sh; the symlink inputs are made under $(GITOPS_LINKS_DIR) first (the repository holds none).
gitops-guard-test: k8s-tools
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) GITOPS_VERSIONS_FILE=$(GITOPS_VERSIONS_FILE) GITOPS_BASE_VERSIONS_FILE=$(GITOPS_BASE_VERSIONS_FILE) \
	sh make/gitops-guard-test.sh $(GITOPS_GUARD_FIXTURES)/cases $(GITOPS_GUARD_TRUST)

# gitops-project-check and gitops-application-check on each flat fixture file: good-*.yaml must pass; bad-*.yaml must fail with the text of the file bad-*.expected beside it.
gitops-project-test: k8s-tools
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/run-fixtures.sh "gitops project" build/gitops-project-test 8 $(GITOPS_PROJECT_FIXTURES) -- sh make/gitops-yaml.sh check project

gitops-application-test: k8s-tools
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/run-fixtures.sh "gitops application" build/gitops-application-test 8 $(GITOPS_APPLICATION_FIXTURES) -- sh make/gitops-yaml.sh check application

# gitops-route-check on the real route and on each fixture file: good-*.yaml must pass; bad-*.yaml must fail with the text of the file bad-*.expected beside it in the output. Also gitops-trust-check on deploy/gitops (passes, writes the four JSON files) and on a copy whose values gain extraObjects (fails, writes nothing).
gitops-route-test: k8s-tools
	@failed=0; \
	$(gitops_yaml) check route $(GITOPS_ROUTE_FILE) || failed=1; \
	K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/run-fixtures.sh "gitops route" build/gitops-route-test 8 $(GITOPS_ROUTE_FIXTURES) -- sh make/gitops-yaml.sh check route || failed=1; \
	trust=build/gitops-trust-test; mkdir -p $$trust/bad-src && cp $(GITOPS_TRUST_DIR)/project.yaml $(GITOPS_TRUST_DIR)/application.yaml $(GITOPS_TRUST_DIR)/argocd-route.yaml $(GITOPS_TRUST_DIR)/argocd-values.yaml $$trust/bad-src/ \
	&& printf 'extraObjects: []\n' >> $$trust/bad-src/argocd-values.yaml || exit 1; \
	$(gitops_yaml) trust-check $(GITOPS_TRUST_DIR) $$trust/good || failed=1; \
	for json in project application route values; do [ -s $$trust/good/$$json.json ] || { echo "gitops-trust-check wrote no $$trust/good/$$json.json" >&2; failed=1; }; done; \
	if $(gitops_yaml) trust-check $$trust/bad-src $$trust/bad 2>/dev/null; then echo "gitops-trust-check accepted a values file with extraObjects" >&2; failed=1; fi; \
	for json in project application route values; do [ ! -e $$trust/bad/$$json.json ] || { echo "gitops-trust-check left $$trust/bad/$$json.json after a failure" >&2; failed=1; }; done; \
	[ $$failed -eq 0 ]
