# Guard for overlays/cloud and its fixtures (R59). Included from the Makefile.
# The checks are make/cloud-kustomization.jq and make/cloud-render.jq (with its cloud-*-lib.jq modules), run on parsed YAML by make/cloud-yaml-tools.sh
# in the k8s-tools image; the stage, the digest fill and the kept render are make/cloud-guard.sh.

CLOUD_DEPLOY_DIR ?= deploy
CLOUD_GUARD_FIXTURES := deploy/k8s/testdata/cloud-guard

.PHONY: k8s-cloud-guard cloud-guard-test cloud-guard-expected-update

# Renders overlays/cloud with the gitops overlay's digests (a stage-only wrapper kustomization) and checks the render against the allow-lists.
# CLOUD_DEPLOY_DIR may name a repo-relative copy of deploy/ (the negative probes).
# A passing render of deploy is kept as build/cloud-guard/cloud.yaml: the guide applies those bytes, never the committed overlay alone.
k8s-cloud-guard: k8s-tools ## Check overlays/cloud: render with the gitops digests and check against allow-lists and the expected file
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) MAKE_KEYCLOAK_IMAGE='$(KEYCLOAK_IMAGE)' sh make/cloud-guard.sh $(CLOUD_DEPLOY_DIR)

# deploy/k8s/testdata/cloud-guard/render-cases.json and tree-cases.json list the cases (the header of make/cloud-guard-test.sh says how):
# render cases edit the good parsed render and run make/cloud-render.jq only; tree cases edit a copy of deploy/ and run the whole guard.
# good-* cases must pass; bad-* cases must fail with their expected text. Run by make/run-fixtures.sh.
cloud-guard-test: k8s-tools ## Run the cloud guard fixtures
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) MAKE_KEYCLOAK_IMAGE='$(KEYCLOAK_IMAGE)' \
		sh make/cloud-guard-test.sh $(CLOUD_GUARD_FIXTURES)

# E22, D1: rewrites make/cloud-render.expected.json from the render of deploy/: every object but the EnvoyProxy, grouped by kind,
# Deployment containers without image and env. Review its diff: a base change that alters it is a change to a guard file.
cloud-guard-expected-update: k8s-tools ## Rewrite make/cloud-render.expected.json from the current render (review the diff)
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/cloud-guard.sh --update deploy
