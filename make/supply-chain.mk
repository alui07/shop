# Publish, index, SBOM, sign and verify the shop images, bump the GitOps overlay. Included from the Makefile; the logic lives in deploy/k8s-tools/*.sh.
# Keyless signing and attestation only work on GitHub Actions; `make publish-dry-run` runs the same scripts against a local registry with a throwaway key.

# The production repository is fixed: the environment cannot redirect verification or signing. Only `make publish sbom publish-index GHCR_REPO=...` (the dry run) changes GHCR_REPO.
override PROD_GHCR_REPO := ghcr.io/alui07/shop
GHCR_REPO := $(PROD_GHCR_REPO)
PUBLISH_DIR ?= build/publish
DIGESTS_ENV ?= $(PUBLISH_DIR)/digests.env
GITOPS_KUSTOMIZATION ?= deploy/k8s/overlays/gitops/kustomization.yaml
DRY_RUN_REGISTRY_PORT ?= 5000
DRY_RUN_DIR := build/publish-dry-run

# supply_env_for REPO: the environment of the host-side scripts.
supply_env_for = COSIGN_IMAGE=$(COSIGN_IMAGE) K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) GHCR_REPO=$(1) HOST_UID=$(HOST_UID) HOST_GID=$(HOST_GID) \
	CACHE_DIR=$(CACHE_DIR) PUBLISH_DIR=$(PUBLISH_DIR) DIGESTS_ENV=$(DIGESTS_ENV)
supply_env = $(call supply_env_for,$(GHCR_REPO))
prod_supply_env = $(call supply_env_for,$(PROD_GHCR_REPO))

# require_repo_file PATH: a repository-relative path without `..` that exists as a file, so Docker never creates a root-owned directory for a mount.
define require_repo_file
case '$(1)' in /*|..|../*|*/..|*/../*) echo "error: '$(1)' must be a repository-relative path without '..'" >&2; exit 1;; esac; \
[ -f '$(1)' ] || { echo "error: '$(1)' does not exist or is not a file" >&2; exit 1; }; \
[ "$$(realpath -s -- '$(1)')" = "$$(realpath -- '$(1)')" ] || { echo "error: '$(1)' resolves through a symbolic link" >&2; exit 1; }
endef
# Key mode (throwaway key, local registry) belongs to publish-dry-run alone: the production targets drop it from the environment.
no_key_mode = env -u VERIFY_KEY -u SIGN_KEY
# The k8s-tools image with the repository read-only and no network, for scripts that only read files and history.
tools_pure = docker run --rm --pull=never -i --network none $(AS_HOST) -v $(CURDIR):/work:ro -w /work $(K8S_TOOLS_IMAGE)

.PHONY: publish-needed publish publish-index sbom sign verify-images gitops-bump publish-dry-run supply-chain-test

publish-needed: k8s-tools cache-dirs ## Write build/publish/needed: whether a push to main must publish new images
	@mkdir -p $(PUBLISH_DIR); \
	v=$$($(tools_pure) sh deploy/k8s-tools/publish-needed.sh $(GITOPS_KUSTOMIZATION)) || v=true; \
	case "$$v" in true|false) ;; *) v=true ;; esac; \
	printf '%s\n' "$$v" > $(PUBLISH_DIR)/needed; echo "publish needed: $$v"

publish: k8s-tools cache-dirs ## Push shop/{api,web,keycloak}:dev as sha-<commit>-<arch> (PUBLISH_TAG=sha-<40 hex> PUBLISH_ARCH=amd64|arm64) and write platform-digests-<arch>.env
	@$(supply_env) PUBLISH_TAG=$(PUBLISH_TAG) PUBLISH_ARCH=$(PUBLISH_ARCH) bash deploy/k8s-tools/publish-images.sh

publish-index: k8s-tools cache-dirs ## Join both platform-digests-<arch>.env into one image index per image (PUBLISH_TAG=sha-<40 hex>) and write build/publish/digests.env
	@$(supply_env) PUBLISH_TAG=$(PUBLISH_TAG) bash deploy/k8s-tools/publish-index.sh

sbom: cache-dirs ## SPDX 2.3 SBOMs of the local images and their sbom.sha256 in build/publish/ (Syft, from docker-archive tarballs, no network)
	@set -e; mkdir -p $(PUBLISH_DIR); rm -f $(PUBLISH_DIR)/sbom.sha256; \
	for name in api web keycloak; do \
		docker save shop/$$name:dev -o $(IMAGE_DIR)/$$name.tar; \
		docker run --rm --network none --tmpfs /tmp:mode=1777 $(AS_HOST) -e SYFT_CHECK_FOR_APP_UPDATE=false \
			-v $(CURDIR)/$(IMAGE_DIR):/images:ro -v $(CURDIR)/$(PUBLISH_DIR):/out $(SYFT_IMAGE) \
			docker-archive:/images/$$name.tar --source-name $(GHCR_REPO)/$$name -o spdx-json@2.3=/out/$$name.spdx.json; \
		rm -f $(IMAGE_DIR)/$$name.tar; \
	done; \
	cd $(PUBLISH_DIR); sha256sum api.spdx.json web.spdx.json keycloak.spdx.json > sbom.sha256

sign: k8s-tools cache-dirs ## Keyless cosign signature of each digest in digests.env (GitHub Actions only)
	@$(call require_repo_file,$(DIGESTS_ENV)); $(no_key_mode) $(prod_supply_env) bash deploy/k8s-tools/sign-images.sh

verify-images: k8s-tools cache-dirs ## Verify signature, provenance and per-platform SBOM; OVERLAY_FILE=<path> [BASE_OVERLAY_FILE=<path>] or DIGESTS_ENV=<path>
	@if [ -n '$(OVERLAY_FILE)' ]; then $(call require_repo_file,$(OVERLAY_FILE)); else $(call require_repo_file,$(DIGESTS_ENV)); fi; \
	if [ -n '$(BASE_OVERLAY_FILE)' ]; then $(call require_repo_file,$(BASE_OVERLAY_FILE)); fi; \
	$(no_key_mode) $(prod_supply_env) OVERLAY_FILE=$(OVERLAY_FILE) BASE_OVERLAY_FILE=$(BASE_OVERLAY_FILE) MAIN_REF=$(or $(MAIN_REF),origin/main) bash deploy/k8s-tools/verify-images.sh

gitops-bump: k8s-tools cache-dirs ## Write the digests of DIGESTS_ENV into the GitOps overlay file (GITOPS_KUSTOMIZATION)
	@$(call require_repo_file,$(GITOPS_KUSTOMIZATION)); $(call require_repo_file,$(DIGESTS_ENV)); \
	docker run --rm --pull=never --network none $(AS_HOST) -v $(CURDIR):/work:ro -v $(abspath $(GITOPS_KUSTOMIZATION)):/target.yaml -w /work $(K8S_TOOLS_IMAGE) \
		sh deploy/k8s-tools/bump-gitops-digests.sh /target.yaml $(DIGESTS_ENV)

publish-dry-run: k8s-tools cache-dirs ## Publish, SBOM, index, sign, verify and bump against a throwaway local registry and key (needs the :dev images)
	@$(supply_env) PUBLISH_DIR=$(DRY_RUN_DIR) DIGESTS_ENV=$(DRY_RUN_DIR)/digests.env GITOPS_KUSTOMIZATION=$(GITOPS_KUSTOMIZATION) \
		DRY_RUN_REGISTRY_PORT=$(DRY_RUN_REGISTRY_PORT) SYFT_IMAGE=$(SYFT_IMAGE) REGISTRY_IMAGE=$(REGISTRY_IMAGE) ALPINE_IMAGE=$(ALPINE_IMAGE) bash deploy/k8s-tools/publish-dry-run.sh

supply-chain-test: k8s-tools cache-dirs ## Offline tests of the bump script, the overlay checks, and publish, index and verify against a fake registry
	@$(supply_env) bash deploy/k8s-tools/supply-chain-test.sh
