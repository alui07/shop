# Guard for overlays/gitops and its fixtures. Included from the Makefile; the checks live in make/gitops-guard.sh and the awk files beside it.

GITOPS_K8S_DIR ?= deploy/k8s
GITOPS_VERSIONS_FILE ?= deploy/versions.mk
GITOPS_BASE_VERSIONS_FILE ?= deploy/versions.mk
# The AppProject and Application the guard trusts: the checkout that runs it, never the tree under test (gitops-verify does not set this).
GITOPS_TRUST_DIR ?= deploy/gitops
GITOPS_LINKS_DIR := build/gitops-guard-links
GITOPS_GUARD_DIR := build/gitops-guard
GITOPS_GUARD_FIXTURES := deploy/k8s/testdata/gitops-guard
GITOPS_GUARD_TRUST := deploy/k8s/testdata/gitops-guard-trust
GITOPS_ROUTE_FIXTURES := deploy/k8s/testdata/gitops-route
GITOPS_ROUTE_FILE := deploy/gitops/argocd-route.yaml
gitops_yaml = K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-yaml.sh
gitops_guard_run = K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) KUBECTL_IMAGE=$(KUBECTL_IMAGE) VERSIONS_FILE=$${versions:-$(GITOPS_VERSIONS_FILE)} BASE_VERSIONS_FILE=$(GITOPS_BASE_VERSIONS_FILE) TRUST_DIR=$${GITOPS_FIXTURE_TRUST:-$(GITOPS_TRUST_DIR)} RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-guard.sh

.PHONY: k8s-gitops-guard gitops-guard-test gitops-route-test gitops-yaml-json argocd-values-json gitops-route-check gitops-project-check gitops-application-check gitops-trust-check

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

# A fixture directory holds a kustomization.yaml (the overlay file under test) and optionally a versions.mk (instead of GITOPS_VERSIONS_FILE) and a tree/ laid over the staged copy of deploy/k8s (to edit base manifests),
# or a trust/ directory (project.yaml and application.yaml, passed as TRUST_DIR; without one the hermetic copy in $(GITOPS_GUARD_TRUST) is used, so the test never reads deploy/gitops),
# or a versions-path file (its text is the versions file path), or instead a k8s-dir file whose text is passed as GITOPS_K8S_DIR.
# Symlinks for the symlink fixtures are made under $(GITOPS_LINKS_DIR) first (the repository holds none). good-* must pass; bad-* must fail with the text of its `expected` file in the output.
gitops-guard-test: k8s-tools
	@mkdir -p $(GITOPS_LINKS_DIR) && ln -sfn ../../deploy/k8s $(GITOPS_LINKS_DIR)/k8s && ln -sfn ../../deploy/versions.mk $(GITOPS_LINKS_DIR)/versions.mk \
	&& mkdir -p $(GITOPS_LINKS_DIR)/k8s-with-link && cp -R deploy/k8s/. $(GITOPS_LINKS_DIR)/k8s-with-link/ && ln -sfn /etc $(GITOPS_LINKS_DIR)/k8s-with-link/base/link || exit 1; \
	set -- $(GITOPS_GUARD_FIXTURES)/*/; [ -d "$$1" ] || { echo "no fixtures in $(GITOPS_GUARD_FIXTURES)" >&2; exit 1; }; \
	failed=0; good=0; bad=0; \
	run_fixture() { \
		dir=$$1; name=$$(basename $$dir); code=0; versions=; GITOPS_FIXTURE_TRUST=$(GITOPS_GUARD_TRUST); [ ! -d $$dir/trust ] || GITOPS_FIXTURE_TRUST=$$dir/trust; [ ! -f $$dir/versions.mk ] || versions=$$dir/versions.mk; [ ! -f $$dir/versions-path ] || versions=$$(cat $$dir/versions-path); \
		if [ -f $$dir/k8s-dir ]; then \
			out=$$($(gitops_guard_run) "$$(cat $$dir/k8s-dir)" $(GITOPS_GUARD_DIR)/fixture-$$name 2>&1) || code=$$?; \
		else \
			tree=; [ ! -d $$dir/tree ] || tree=$$dir/tree; \
			out=$$($(gitops_guard_run) deploy/k8s $(GITOPS_GUARD_DIR)/fixture-$$name $$dir/kustomization.yaml $$tree 2>&1) || code=$$?; \
		fi; \
		printf '%s\n' "$$out" > $$results/$$name.out; echo $$code > $$results/$$name.code; \
	}; \
	results=build/gitops-guard-results; mkdir -p $$results; running=0; \
	for dir in "$$@"; do run_fixture $$dir & running=$$((running + 1)); [ $$((running % 6)) -ne 0 ] || wait; done; wait; \
	for dir in "$$@"; do \
		name=$$(basename $$dir); code=$$(cat $$results/$$name.code); out=$$(cat $$results/$$name.out); \
		case $$name in \
		good-*) good=$$((good + 1)); [ $$code -eq 0 ] || { echo "$$name: expected a pass, got:" >&2; printf '%s\n' "$$out" >&2; failed=1; } ;; \
		bad-*) bad=$$((bad + 1)); \
			[ $$code -ne 0 ] || { echo "$$name: expected a failure, the guard passed" >&2; failed=1; continue; }; \
			want=$$(cat $$dir/expected); \
			printf '%s\n' "$$out" | grep -qF -- "$$want" || { echo "$$name: failed for another reason than '$$want':" >&2; printf '%s\n' "$$out" >&2; failed=1; } ;; \
		*) echo "$$name: fixture directories start with good- or bad-" >&2; failed=1 ;; \
		esac; \
	done; \
	[ $$good -gt 0 ] && [ $$bad -gt 0 ] || { echo "need good and bad fixtures" >&2; exit 1; }; \
	[ $$failed -eq 0 ] && echo "gitops guard fixtures ok ($$good good, $$bad bad)"

# gitops-route-check on the real route and on each fixture file: good-*.yaml must pass; bad-*.yaml must fail with the text of the file bad-*.expected beside it in the output. Also gitops-trust-check on deploy/gitops (passes, writes the four JSON files) and on a copy whose values gain extraObjects (fails, writes nothing).
gitops-route-test: k8s-tools
	@failed=0; good=0; bad=0; \
	$(gitops_yaml) check route $(GITOPS_ROUTE_FILE) || failed=1; \
	results=build/gitops-route-test; mkdir -p $$results; running=0; \
	for file in $(GITOPS_ROUTE_FIXTURES)/*.yaml; do \
		name=$$(basename $$file .yaml); \
		( code=0; $(gitops_yaml) check route $$file > $$results/$$name.out 2>&1 || code=$$?; echo $$code > $$results/$$name.code ) & \
		running=$$((running + 1)); [ $$((running % 8)) -ne 0 ] || wait; \
	done; wait; \
	for file in $(GITOPS_ROUTE_FIXTURES)/*.yaml; do \
		name=$$(basename $$file .yaml); code=$$(cat $$results/$$name.code); out=$$(cat $$results/$$name.out); \
		case $$name in \
		good-*) good=$$((good + 1)); [ $$code -eq 0 ] || { echo "$$name: expected a pass, got:" >&2; printf '%s\n' "$$out" >&2; failed=1; } ;; \
		bad-*) bad=$$((bad + 1)); \
			[ $$code -ne 0 ] || { echo "$$name: expected a failure, the route check passed" >&2; failed=1; continue; }; \
			want=$$(cat $(GITOPS_ROUTE_FIXTURES)/$$name.expected); \
			printf '%s\n' "$$out" | grep -qF -- "$$want" || { echo "$$name: failed for another reason than '$$want':" >&2; printf '%s\n' "$$out" >&2; failed=1; } ;; \
		*) echo "$$name: route fixtures start with good- or bad-" >&2; failed=1 ;; \
		esac; \
	done; \
	trust=build/gitops-trust-test; mkdir -p $$trust/bad-src && cp $(GITOPS_TRUST_DIR)/project.yaml $(GITOPS_TRUST_DIR)/application.yaml $(GITOPS_TRUST_DIR)/argocd-route.yaml $(GITOPS_TRUST_DIR)/argocd-values.yaml $$trust/bad-src/ \
	&& printf 'extraObjects: []\n' >> $$trust/bad-src/argocd-values.yaml || exit 1; \
	$(gitops_yaml) trust-check $(GITOPS_TRUST_DIR) $$trust/good || failed=1; \
	for json in project application route values; do [ -s $$trust/good/$$json.json ] || { echo "gitops-trust-check wrote no $$trust/good/$$json.json" >&2; failed=1; }; done; \
	if $(gitops_yaml) trust-check $$trust/bad-src $$trust/bad 2>/dev/null; then echo "gitops-trust-check accepted a values file with extraObjects" >&2; failed=1; fi; \
	for json in project application route values; do [ ! -e $$trust/bad/$$json.json ] || { echo "gitops-trust-check left $$trust/bad/$$json.json after a failure" >&2; failed=1; }; done; \
	[ $$good -gt 0 ] && [ $$bad -gt 0 ] || { echo "need good and bad route fixtures" >&2; exit 1; }; \
	[ $$failed -eq 0 ] && echo "gitops route fixtures ok ($$good good, $$bad bad)"
