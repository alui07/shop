# Guard for overlays/gitops and its fixtures. Included from the Makefile; the checks live in make/gitops-guard.sh and the awk files beside it.

GITOPS_K8S_DIR ?= deploy/k8s
GITOPS_VERSIONS_FILE ?= deploy/versions.mk
GITOPS_BASE_VERSIONS_FILE ?= deploy/versions.mk
GITOPS_LINKS_DIR := build/gitops-guard-links
GITOPS_GUARD_DIR := build/gitops-guard
GITOPS_GUARD_FIXTURES := deploy/k8s/testdata/gitops-guard
gitops_guard_run = KUBECTL_IMAGE=$(KUBECTL_IMAGE) VERSIONS_FILE=$${versions:-$(GITOPS_VERSIONS_FILE)} BASE_VERSIONS_FILE=$(GITOPS_BASE_VERSIONS_FILE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-guard.sh

.PHONY: k8s-gitops-guard gitops-guard-test

# Static checks of the overlay file (A0, A5), of every kustomization under the tree (A18, A19) and of the render of $(GITOPS_K8S_DIR)/overlays/gitops. GITOPS_K8S_DIR may name another repo-relative tree, such as a pull request head.
k8s-gitops-guard:
	@$(gitops_guard_run) $(GITOPS_K8S_DIR) $(GITOPS_GUARD_DIR)/tree

# A fixture directory holds a kustomization.yaml (the overlay file under test) and optionally a versions.mk (instead of GITOPS_VERSIONS_FILE) and a tree/ laid over the staged copy of deploy/k8s (to edit base manifests),
# or a versions-path file (its text is the versions file path), or instead a k8s-dir file whose text is passed as GITOPS_K8S_DIR.
# Symlinks for the symlink fixtures are made under $(GITOPS_LINKS_DIR) first (the repository holds none). good-* must pass; bad-* must fail with the text of its `expected` file in the output.
gitops-guard-test:
	@mkdir -p $(GITOPS_LINKS_DIR) && ln -sfn ../../deploy/k8s $(GITOPS_LINKS_DIR)/k8s && ln -sfn ../../deploy/versions.mk $(GITOPS_LINKS_DIR)/versions.mk \
	&& mkdir -p $(GITOPS_LINKS_DIR)/k8s-with-link && cp -R deploy/k8s/. $(GITOPS_LINKS_DIR)/k8s-with-link/ && ln -sfn /etc $(GITOPS_LINKS_DIR)/k8s-with-link/base/link || exit 1; \
	set -- $(GITOPS_GUARD_FIXTURES)/*/; [ -d "$$1" ] || { echo "no fixtures in $(GITOPS_GUARD_FIXTURES)" >&2; exit 1; }; \
	failed=0; good=0; bad=0; \
	for dir in "$$@"; do \
		name=$$(basename $$dir); \
		code=0; versions=; [ ! -f $$dir/versions.mk ] || versions=$$dir/versions.mk; [ ! -f $$dir/versions-path ] || versions=$$(cat $$dir/versions-path); \
		if [ -f $$dir/k8s-dir ]; then \
			out=$$($(gitops_guard_run) "$$(cat $$dir/k8s-dir)" $(GITOPS_GUARD_DIR)/fixture-$$name 2>&1) || code=$$?; \
		else \
			tree=; [ ! -d $$dir/tree ] || tree=$$dir/tree; \
			out=$$($(gitops_guard_run) deploy/k8s $(GITOPS_GUARD_DIR)/fixture-$$name $$dir/kustomization.yaml $$tree 2>&1) || code=$$?; \
		fi; \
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
