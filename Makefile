include deploy/versions.mk

.DEFAULT_GOAL := help
SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.NOTPARALLEL:

HOST_UID := $(shell id -u)
HOST_GID := $(shell id -g)

CACHE_DIR := $(CURDIR)/.cache
SECRETS_DIR := $(CACHE_DIR)/secrets
SECRETS_FILE := $(SECRETS_DIR)/shop.env
SECRET_KEYS := SHOP_AUTH_CLIENT_SECRET VALKEY_PASSWORD KEYCLOAK_DB_PASSWORD KC_BOOTSTRAP_ADMIN_PASSWORD SHOP_TEST_CUSTOMER_PASSWORD SHOP_TEST_ADMIN_PASSWORD SHOP_PAYMENT_WEBHOOK_SECRET GRAFANA_ADMIN_PASSWORD SHOP_LOADTEST_TOKEN
COMPOSE = docker compose --env-file $(SECRETS_FILE) -f deploy/compose/compose.yaml $(COMPOSE_OBS_FILE)
E2E_COMPOSE := docker compose --env-file $(SECRETS_FILE) -p shop-e2e -f tests/e2e/compose.yaml
E2E_DOWN := $(E2E_COMPOSE) --profile runner down --volumes --remove-orphans
E2E_ARGS ?=
OVERLAY ?= local
OBS ?=
REPORT_DIR := build/reports/trivy
IMAGE_DIR := build/images
WEB_TOOLS_IMAGE := shop/web-tools:dev
API_IMAGE := shop/api:dev
WEB_IMAGE := shop/web:dev
KEYCLOAK_DEV_IMAGE := shop/keycloak:dev
K8S_TOOLS_IMAGE := shop/k8s-tools:dev
CLUSTER_NAME := shop
CLUSTER_PORT := 8088
CLUSTER_NODE_URL := http://shop-control-plane:30080
KIND_DIR := $(CACHE_DIR)/kind
CLUSTER_REPORT_DIR := build/reports/cluster-e2e
KIND_LABEL := label=io.x-k8s.kind.cluster=$(CLUSTER_NAME)
# kubeconform's Kubernetes version follows the kind node image: one source of truth.
K8S_VERSION := $(shell echo '$(KIND_NODE_IMAGE)' | sed -E 's/^[^:]*:v([0-9.]+)@.*/\1/')
# metrics-server's tag plus digest, passed to the chart as image.tag (the chart pins by tag only).
METRICS_SERVER_IMAGE_TAG := $(patsubst registry.k8s.io/metrics-server/metrics-server:%,%,$(METRICS_SERVER_IMAGE))

# Probed from inside a container, lazily, because the GID differs between Docker Desktop, WSL and CI runners.
DOCKER_SOCK_GID = $(shell docker run --rm -v /var/run/docker.sock:/s $(ALPINE_IMAGE) stat -c %g /s)

AS_HOST := --user $(HOST_UID):$(HOST_GID) -e HOME=/cache/home -v $(CACHE_DIR)/home:/cache/home

MVN_DOCKER := docker run --rm $(AS_HOST) -v $(CURDIR)/services/api:/workspace -v $(CACHE_DIR)/m2:/cache/m2 -w /workspace --entrypoint mvn
MVN_ARGS := -B -ntp -Dmaven.repo.local=/cache/m2/repository
# Testcontainers needs the Docker socket; shared by every target that runs the integration tests.
MVN_IT_DOCKER = -v /var/run/docker.sock:/var/run/docker.sock --group-add $(or $(DOCKER_SOCK_GID),$(error could not read the Docker socket GID; is Docker reachable?)) \
	--add-host=host.docker.internal:host-gateway -e TESTCONTAINERS_HOST_OVERRIDE=host.docker.internal -e POSTGRES_IMAGE -e VALKEY_IMAGE -e MAILPIT_IMAGE

export HOST_UID HOST_GID MAVEN_IMAGE POSTGRES_IMAGE VALKEY_IMAGE MAILPIT_IMAGE NGINX_IMAGE PLAYWRIGHT_IMAGE API_IMAGE WEB_IMAGE WEB_TOOLS_IMAGE MVN_ARGS \
	KEYCLOAK_IMAGE KEYCLOAK_DEV_IMAGE OTEL_LGTM_IMAGE K6_IMAGE \
	K8S_TOOLS_IMAGE KUBECTL_IMAGE KUBECONFORM_IMAGE GOLANG_IMAGE DOCKER_CLI_IMAGE KIND_NODE_IMAGE

# One schema location that picks the repository by API group: with two, every CRD kind is first looked up in the Kubernetes schemas,
# and GitHub's occasional 503 for those missing files fails the run. Other groups go to the CRD catalogue.
K8S_BUILTIN_GROUPS := v1 apps autoscaling batch policy networking.k8s.io rbac.authorization.k8s.io storage.k8s.io \
	scheduling.k8s.io coordination.k8s.io discovery.k8s.io node.k8s.io admissionregistration.k8s.io certificates.k8s.io
KUBECONFORM_ARGS = -strict -summary -kubernetes-version $(K8S_VERSION) -cache /cache \
	-schema-location 'https://raw.githubusercontent.com/{{if eq .Group $(patsubst %,"%",$(K8S_BUILTIN_GROUPS))}}yannh/kubernetes-json-schema/$(K8S_SCHEMAS_REF)/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}{{else}}datreeio/CRDs-catalog/$(CRD_SCHEMAS_REF)/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}{{end}}.json'

# Only kind gets the Docker socket (cluster create, image load, log export).
KIND = docker run --rm --pull=never $(AS_HOST) -v /var/run/docker.sock:/var/run/docker.sock \
	--group-add $(or $(DOCKER_SOCK_GID),$(error could not read the Docker socket GID; is Docker reachable?)) \
	-v $(KIND_DIR):/cache/kind -v $(CURDIR):/work:ro -v $(CURDIR)/$(CLUSTER_REPORT_DIR):/reports -w /work $(K8S_TOOLS_IMAGE) kind
# kubectl and Helm join the kind network and use the internal kubeconfig; the host network is never used.
K8S_DOCKER = docker run --rm --pull=never -i $(AS_HOST) --network kind -e KUBECONFIG=/cache/kind/kubeconfig \
	-v $(KIND_DIR):/cache/kind -v $(CURDIR):/work:ro -v $(CURDIR)/$(CLUSTER_REPORT_DIR):/reports -w /work
K8S_RUN = $(K8S_DOCKER) $(K8S_TOOLS_IMAGE)
KUBECTL = $(K8S_RUN) kubectl
HELM = $(K8S_RUN) helm

# Installs a Helm release unless the pinned chart version is deployed with the same values file (stamp under .cache/kind).
# $(1) release, $(2) namespace, $(3) chart name and version as Helm lists it, $(4) chart reference and version flags, $(5) values file,
# $(6) optional pin that is also passed in $(4) (an image), recorded in the stamp so changing it reinstalls
define helm_release
stamp=$(KIND_DIR)/helm-$(1).stamp; want="$(3) $$(sha256sum $(5) | cut -d' ' -f1)$(if $(6), $(6))"; \
if [ "$$(cat $$stamp 2>/dev/null)" = "$$want" ] && $(HELM) list -n $(2) --deployed --filter '^$(1)$$' -o json | grep -qF '"chart":"$(3)"'; then \
	echo "$(1): $(3) already deployed with unchanged values"; \
else \
	$(HELM) upgrade --install $(1) $(4) -f $(5) -n $(2) --create-namespace --wait --timeout 5m && echo "$$want" > $$stamp; \
fi
endef

# Node tooling for a project directory ($(1)), with optional extra docker flags ($(2)). Nothing in tests/e2e needs a browser, so it shares the web tools image.
NODE_RUN = docker run --rm --pull=never $(AS_HOST) -e pnpm_config_store_dir=/cache/pnpm $(2) \
	-v $(CURDIR)/$(1):/app -v $(CACHE_DIR)/pnpm:/cache/pnpm -w /app $(WEB_TOOLS_IMAGE)
# The API's committed OpenAPI document is mounted read-only; the generate scripts read it from OPENAPI_SPEC.
WEB_RUN = $(call NODE_RUN,apps/web,-v $(CURDIR)/services/api/openapi:/spec:ro -e OPENAPI_SPEC=/spec/openapi.json)
E2E_RUN = $(call NODE_RUN,tests/e2e)

# Trivy resolves pom.xml dependencies from $$HOME/.m2/repository; without the mount it hits Maven Central and gets rate limited.
TRIVY := docker run --rm $(AS_HOST) -e TRIVY_CACHE_DIR=/cache/trivy -v $(CACHE_DIR)/trivy:/cache/trivy \
	-v $(CACHE_DIR)/m2/repository:/cache/home/.m2/repository:ro \
	-v $(CURDIR):/src:ro -v $(CURDIR)/build:/build -w /src $(TRIVY_IMAGE)

# Scans once to JSON without failing, converts to SARIF, then gates on the same JSON.
# `trivy convert` has no --ignore-unfixed, so it is applied at scan time and also affects the SARIF.
# $(1) trivy subcommand and target, $(2) report name, $(3) optional cleanup once the scan has read its input. TRIVY_GATE is in make/scan-gate.mk.
define trivy_report
$(TRIVY) $(1) --quiet --scanners vuln,secret,misconfig --ignore-unfixed --format json --exit-code 0 --output /build/reports/trivy/$(2).json
$(3)
$(TRIVY) convert --quiet --format sarif --output /build/reports/trivy/$(2).sarif /build/reports/trivy/$(2).json
$(TRIVY_GATE) /build/reports/trivy/$(2).json
endef

.PHONY: help secrets keycloak-build scan-keycloak dev down logs lint test build scan ci fmt clean renovate-validate cache-dirs \
	api-lint api-test api-spec api-build api-stop api-start web-tools web-deps web-lint web-test web-build web-api-client generate \
	e2e e2e-deps e2e-lint e2e-version-lock docker-lint workflow-lint compose-lint scan-fs scan-api scan-web \
	k8s-tools k8s-lint cluster-up cluster-down cluster-smoke cluster-e2e cluster-pins-check calico-pins-check envoy-gateway-pin-check cluster-diagnostics cluster-traffic deploy deploy-overlay-check deploy-apply kubectl

include make/obs.mk
include make/loadtest.mk
include make/supply-chain.mk
include make/gitops-guard.mk
include make/cloud-guard.mk
include make/versions-lint.mk
include make/gitops.mk
include make/argocd-config.mk
include make/migration-lint.mk
include make/admission.mk
include make/scan-gate.mk
include make/public.mk

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_-]+:.*## / {printf "  %-18s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

cache-dirs:
	@mkdir -p $(CACHE_DIR)/m2/repository $(CACHE_DIR)/pnpm $(CACHE_DIR)/trivy $(CACHE_DIR)/home $(CACHE_DIR)/home/.m2/repository build/reports/trivy build/reports/e2e $(IMAGE_DIR) \
		$(KIND_DIR) $(CACHE_DIR)/kubeconform $(CLUSTER_REPORT_DIR)

# Generates the per-checkout dev and test secrets. Idempotent: adds missing keys, keeps existing ones, never prints a value.
secrets:
	@umask 077; mkdir -p $(SECRETS_DIR); touch $(SECRETS_FILE); chmod 600 $(SECRETS_FILE); \
	[ ! -s $(SECRETS_FILE) ] || [ -z "$$(tail -c1 $(SECRETS_FILE))" ] || echo >> $(SECRETS_FILE); \
	for key in $(SECRET_KEYS); do \
		if grep -q "^$$key=" $(SECRETS_FILE); then \
			value=$$(grep -m1 "^$$key=" $(SECRETS_FILE) | cut -d= -f2-); \
			[ $${#value} -ge 32 ] || { echo "$$key in $(SECRETS_FILE) is shorter than 32 characters; delete that line and run make secrets" >&2; exit 1; }; \
		else \
			value=$$(head -c 96 /dev/urandom | base64 -w0 | tr -dc A-Za-z0-9 | cut -c1-40); \
			[ $${#value} -ge 32 ] || { echo "could not generate $$key" >&2; exit 1; }; \
			echo "$$key=$$value" >> $(SECRETS_FILE); \
		fi; \
	done

keycloak-build: ## Build shop/keycloak:dev (optimised, realm baked in)
	docker build --build-arg KEYCLOAK_IMAGE=$(KEYCLOAK_IMAGE) --provenance=false --sbom=false -t $(KEYCLOAK_DEV_IMAGE) deploy/keycloak

dev: secrets keycloak-build web-tools web-deps ## Start Postgres, Valkey, Keycloak, Mailpit, API and web dev server (http://localhost:5173); OBS=1 adds Grafana (http://localhost:3000)
	$(OBS_COMPOSE_ENV) $(COMPOSE) up -d
	@echo "web http://localhost:5173  keycloak http://localhost:8180  mailpit http://localhost:8025  postgres localhost:5432"
	@echo "Test users customer@example.test and admin@example.test; passwords are SHOP_TEST_*_PASSWORD in $(SECRETS_FILE); Keycloak console user admin (KC_BOOTSTRAP_ADMIN_PASSWORD)"
	@echo "The first API start downloads Maven dependencies; follow it with: make logs"

down: secrets ## Stop the dev stack, including the OBS=1 observability container
	COMPOSE_PROFILES=obs $(COMPOSE) down --remove-orphans

logs: secrets ## Follow dev stack logs
	$(COMPOSE) logs -f --tail=100

api-stop: secrets ## Stop the API in the dev stack (to see the unavailable state)
	$(COMPOSE) stop api

api-start: secrets ## Start the API in the dev stack again
	$(COMPOSE) start api

lint: api-lint web-lint e2e-lint e2e-version-lock docker-lint workflow-lint compose-lint k8s-lint loadtest-lint prom-lint supply-chain-test gitops-guard-test public-guard-test cloud-guard-test loadtest-guard-test versions-lint-test gitops-project-test gitops-application-test gitops-route-test argocd-config-check argocd-config-check-test migration-lint migration-lint-test scan-gate-test ## Spotless, Oxlint, tsc, Prettier, hadolint, actionlint, zizmor, compose config, kubeconform, k6 inspect

test: api-test web-test ## Unit and integration tests for both apps; fails below 100% coverage

build: api-build web-build keycloak-build ## Build the runtime images shop/api:dev, shop/web:dev and shop/keycloak:dev

scan: scan-fs scan-api scan-web scan-keycloak ## Trivy scans (repo and the API, web and Keycloak images); fails on fixable HIGH/CRITICAL

e2e: secrets build e2e-deps ## Browser tests against the built images; one spec: make e2e E2E_ARGS=specs/catalog.spec.ts
	trap '$(E2E_DOWN)' INT TERM; \
	$(E2E_COMPOSE) up -d --wait --wait-timeout 120 && { $(E2E_COMPOSE) --profile runner run --rm -T e2e ./node_modules/.bin/playwright test $(E2E_ARGS); s=$$?; } || s=$$?; \
	$(E2E_COMPOSE) logs --no-color > build/reports/e2e/stack.log 2>&1 || true; \
	$(E2E_DOWN) || true; \
	exit $$s

ci: ## Everything the PR workflow runs: lint test build scan e2e
	$(MAKE) lint test build scan e2e

fmt: web-deps e2e-deps ## Apply Spotless and Prettier formatting
	$(MVN_DOCKER) $(MAVEN_IMAGE) $(MVN_ARGS) spotless:apply
	$(WEB_RUN) pnpm run format
	$(E2E_RUN) pnpm run format

clean: secrets ## Remove the dev stack, the kind cluster, build outputs and reports (keeps .cache)
	COMPOSE_PROFILES=obs $(COMPOSE) down --volumes --remove-orphans
	$(E2E_COMPOSE) --profile runner down --volumes --remove-orphans
	$(MAKE) cluster-down
	rm -rf build services/api/target apps/web/dist apps/web/node_modules apps/web/coverage tests/e2e/node_modules tests/e2e/reports

renovate-validate: ## Validate renovate.json with the pinned Renovate image
	docker run --rm -v $(CURDIR)/renovate.json:/work/renovate.json:ro -w /work $(RENOVATE_IMAGE) renovate-config-validator --strict

api-lint: cache-dirs
	$(MVN_DOCKER) $(MAVEN_IMAGE) $(MVN_ARGS) spotless:check

api-test: cache-dirs
	$(MVN_DOCKER) $(MVN_IT_DOCKER) $(MAVEN_IMAGE) $(MVN_ARGS) verify

api-spec: cache-dirs ## Rewrite services/api/openapi/openapi.json from the running code (runs only OpenApiContractIT)
	$(MVN_DOCKER) $(MVN_IT_DOCKER) -e UPDATE_OPENAPI=true $(MAVEN_IMAGE) $(MVN_ARGS) \
		-Dit.test=OpenApiContractIT -Dtest=none -Dsurefire.failIfNoSpecifiedTests=false -Djacoco.skip=true verify

# The jar is built with the cached Maven repository, not inside docker build, so the image build never downloads from Maven Central.
# Attestations make the image ID an index digest that changes on every build with the containerd store, which would roll pods on every deploy.
api-build: cache-dirs
	rm -f services/api/target/api-*.jar services/api/target/api-*.jar.original
	$(MVN_DOCKER) $(MAVEN_IMAGE) $(MVN_ARGS) -DskipTests package
	docker run --rm $(AS_HOST) -v $(CURDIR)/services/api:/workspace -w /workspace --entrypoint sh $(MAVEN_IMAGE) \
		-c 'rm -rf target/extracted && java -Djarmode=tools -jar target/api-*.jar extract --layers --launcher --destination target/extracted'
	@# A tar context: the extracted files have fixed timestamps, and Docker re-sends a folder's files only when timestamp or size differ, so it kept old classes.
	tar --owner=0 --group=0 --numeric-owner -C services/api -cf - Dockerfile target/extracted | docker build --build-arg JRE_IMAGE=$(JRE_IMAGE) --provenance=false --sbom=false -t $(API_IMAGE) -

web-tools:
	docker build --target dev --build-arg NODE_IMAGE=$(NODE_IMAGE) --build-arg NGINX_IMAGE=$(NGINX_IMAGE) \
		--build-arg PNPM_VERSION=$(PNPM_VERSION) -t $(WEB_TOOLS_IMAGE) apps/web

web-deps: cache-dirs web-tools
	$(WEB_RUN) pnpm install --frozen-lockfile

web-lint: web-deps
	$(WEB_RUN) pnpm run lint
	$(WEB_RUN) pnpm run typecheck
	$(WEB_RUN) pnpm run format:check
	$(WEB_RUN) pnpm run generate:api:check
	$(WEB_RUN) pnpm run generate:routes:check

web-api-client: web-deps ## Regenerate apps/web/src/api/schema.d.ts from the committed OpenAPI document
	$(WEB_RUN) pnpm run generate:api

generate: ## Regenerate the OpenAPI document, the web API client and the route tree, in that order
	$(MAKE) api-spec
	$(MAKE) web-api-client
	$(WEB_RUN) pnpm run generate:routes

web-test: web-deps
	$(WEB_RUN) pnpm run test

web-build:
	docker build --build-arg NODE_IMAGE=$(NODE_IMAGE) --build-arg NGINX_IMAGE=$(NGINX_IMAGE) \
		--build-arg PNPM_VERSION=$(PNPM_VERSION) --provenance=false --sbom=false -t $(WEB_IMAGE) apps/web

e2e-deps: cache-dirs web-tools
	$(E2E_RUN) pnpm install --frozen-lockfile

e2e-lint: e2e-deps
	$(E2E_RUN) pnpm run lint
	$(E2E_RUN) pnpm run typecheck
	$(E2E_RUN) pnpm run format:check

# The Playwright npm package and the browser image must be the same release.
e2e-version-lock:
	@image=$$(sed -n 's/^PLAYWRIGHT_IMAGE := [^:]*:v\([0-9.]*\)-.*/\1/p' deploy/versions.mk); \
	package=$$(sed -n 's/.*"@playwright\/test": *"\([^"]*\)".*/\1/p' tests/e2e/package.json); \
	if [ -z "$$image" ] || [ "$$image" != "$$package" ]; then \
		echo "Playwright version mismatch: image '$$image' (deploy/versions.mk), @playwright/test '$$package' (tests/e2e/package.json)" >&2; exit 1; fi

docker-lint:
	docker run --rm --user $(HOST_UID):$(HOST_GID) -v $(CURDIR):/work:ro -w /work $(HADOLINT_IMAGE) hadolint services/api/Dockerfile apps/web/Dockerfile deploy/k8s-tools/Dockerfile deploy/keycloak/Dockerfile

workflow-lint:
	docker run --rm --user $(HOST_UID):$(HOST_GID) -v $(CURDIR):/repo:ro -w /repo $(ACTIONLINT_IMAGE) -color
	docker run --rm --user $(HOST_UID):$(HOST_GID) -v $(CURDIR):/repo:ro -w /repo $(ZIZMOR_IMAGE) --offline .github/workflows

compose-lint: secrets
	$(COMPOSE) config -q
	COMPOSE_PROFILES=obs $(COMPOSE) config -q
	COMPOSE_PROFILES=obs $(COMPOSE) -f deploy/compose/compose.obs.yaml config -q
	$(E2E_COMPOSE) --profile runner config -q
	@$(call forbid_loadtest_in_compose,$(COMPOSE))
	@$(call forbid_loadtest_in_compose,$(COMPOSE) --profile '*')
	@$(call forbid_loadtest_in_compose,COMPOSE_PROFILES=obs $(COMPOSE) -f deploy/compose/compose.obs.yaml)
	@$(call forbid_loadtest_in_compose,$(E2E_COMPOSE) --profile runner)

scan-fs: cache-dirs
	$(call trivy_report,fs --skip-dirs .git --skip-dirs .cache --skip-dirs build --skip-dirs '**/node_modules' --skip-dirs '**/target' --skip-dirs '**/dist' --skip-dirs '**/coverage' --skip-dirs tests/e2e/reports .,fs)

scan-api: cache-dirs api-build
	docker save $(API_IMAGE) -o $(IMAGE_DIR)/api.tar
	$(call trivy_report,image --input /build/images/api.tar,api,rm -f $(IMAGE_DIR)/api.tar)

# Exceptions expire in apps/web/.trivyignore.yaml.
scan-web: cache-dirs web-build
	docker save $(WEB_IMAGE) -o $(IMAGE_DIR)/web.tar
	$(call trivy_report,image --ignorefile /src/apps/web/.trivyignore.yaml --input /build/images/web.tar,web,rm -f $(IMAGE_DIR)/web.tar)

# Third-party image that we only re-optimise: fixable HIGH and CRITICAL fail like the others. Exceptions expire in deploy/keycloak/.trivyignore.yaml.
scan-keycloak: cache-dirs keycloak-build
	docker save $(KEYCLOAK_DEV_IMAGE) -o $(IMAGE_DIR)/keycloak.tar
	$(call trivy_report,image --ignorefile /src/deploy/keycloak/.trivyignore.yaml --input /build/images/keycloak.tar,keycloak,rm -f $(IMAGE_DIR)/keycloak.tar)

k8s-tools:
	docker build --build-arg KUBECTL_IMAGE=$(KUBECTL_IMAGE) --build-arg DOCKER_CLI_IMAGE=$(DOCKER_CLI_IMAGE) \
		--build-arg GOLANG_IMAGE=$(GOLANG_IMAGE) --build-arg ALPINE_IMAGE=$(ALPINE_IMAGE) \
		--build-arg KIND_VERSION=$(KIND_VERSION) --build-arg HELM_VERSION=$(HELM_VERSION) \
		--build-arg GIT_APK_VERSION=$(GIT_APK_VERSION) --build-arg JQ_APK_VERSION=$(JQ_APK_VERSION) \
		-t $(K8S_TOOLS_IMAGE) deploy/k8s-tools

cluster-up: cache-dirs k8s-tools ## Create the kind cluster with Calico, Envoy Gateway, CloudNativePG and metrics-server (idempotent)
	@if [ -z "$$(docker ps -aq --filter $(KIND_LABEL))" ]; then \
		$(KIND) create cluster --name $(CLUSTER_NAME) --config deploy/kind/cluster.yaml --image $(KIND_NODE_IMAGE) --kubeconfig /cache/kind/kubeconfig.external; \
	elif [ -z "$$(docker ps -q --filter $(KIND_LABEL))" ]; then \
		docker start $(CLUSTER_NAME)-control-plane; \
	fi
	@docker port $(CLUSTER_NAME)-control-plane 30089 >/dev/null 2>&1 || { echo "the kind node lacks the Keycloak port mapping (30089); recreate it: make cluster-down cluster-up" >&2; exit 1; }
	@docker port $(CLUSTER_NAME)-control-plane 30025 >/dev/null 2>&1 || echo "Mailpit UI not on 127.0.0.1:8026; recreate with make cluster-down cluster-up to get it" >&2
	@( umask 077; $(KIND) get kubeconfig --internal --name $(CLUSTER_NAME) > $(KIND_DIR)/kubeconfig ); chmod 600 $(KIND_DIR)/kubeconfig
	@for attempt in $$(seq 60); do $(KUBECTL) get --raw /readyz >/dev/null 2>&1 && exit 0; sleep 2; done; echo "the API server did not become ready (/readyz)" >&2; exit 1
	@# The manifest comes from raw.githubusercontent.com, which fails at times.
	@for attempt in $$(seq 5); do $(KUBECTL) apply --server-side -k deploy/kind/calico && exit 0; sleep 10; done; echo "could not apply deploy/kind/calico" >&2; exit 1
	$(KUBECTL) -n kube-system rollout status ds/calico-node --timeout=300s
	$(KUBECTL) -n kube-system rollout status deploy/calico-kube-controllers --timeout=300s
	$(KUBECTL) wait --for=condition=Ready node --all --timeout=300s
	$(KUBECTL) -n kube-system rollout status deploy/coredns --timeout=300s
	@$(call helm_release,eg,envoy-gateway-system,gateway-helm-$(ENVOY_GATEWAY_CHART_VERSION),oci://docker.io/envoyproxy/gateway-helm --version $(ENVOY_GATEWAY_CHART_VERSION) --set global.images.envoyGateway.image=$(ENVOY_GATEWAY_IMAGE),deploy/kind/envoy-gateway-values.yaml,$(ENVOY_GATEWAY_IMAGE))
	@$(call helm_release,cnpg,cnpg-system,cloudnative-pg-$(CNPG_CHART_VERSION),cloudnative-pg --repo https://cloudnative-pg.github.io/charts --version $(CNPG_CHART_VERSION) --set image.repository=$(word 1,$(subst :, ,$(CNPG_OPERATOR_IMAGE))) --set image.tag=$(patsubst $(word 1,$(subst :, ,$(CNPG_OPERATOR_IMAGE))):%,%,$(CNPG_OPERATOR_IMAGE)),deploy/kind/cnpg-values.yaml,$(CNPG_OPERATOR_IMAGE))
	@$(call helm_release,metrics-server,kube-system,metrics-server-$(METRICS_SERVER_CHART_VERSION),metrics-server --repo https://kubernetes-sigs.github.io/metrics-server/ --version $(METRICS_SERVER_CHART_VERSION) --set image.tag=$(METRICS_SERVER_IMAGE_TAG),deploy/kind/metrics-server-values.yaml,$(METRICS_SERVER_IMAGE_TAG))
	$(KUBECTL) wait --for=condition=Available apiservice/v1beta1.metrics.k8s.io --timeout=180s
	$(KUBECTL) apply --server-side -f deploy/kind/gatewayclass.yaml
	$(KUBECTL) wait --for=condition=Accepted gatewayclass/envoy-gateway --timeout=120s

# E12: only what the repo installs must run by digest (the pods are selected in make/cluster-pins.jq).
cluster-pins-check: k8s-tools ## Fail when a platform pod runs an image that is not pinned by digest (needs make cluster-up deploy)
	@tagged=$$($(KUBECTL) get pods -A -o json | $(K8S_DOCKER) $(K8S_TOOLS_IMAGE) jq -r -f make/cluster-pins.jq) \
		|| { echo "cluster-pins-check: could not list the pods" >&2; exit 1; }; \
	if [ -n "$$tagged" ]; then printf '%s\n' "$$tagged" >&2; echo "cluster-pins-check: images above are not pinned by digest" >&2; exit 1; fi; \
	echo "cluster-pins-check: every platform container runs by digest"

# E14: parsed check of the Calico kustomization (three images, equal newTag, 64-hex digests, manifest at a commit).
calico-pins-check: k8s-tools ## Check the parsed pins of the Calico kustomization (images by digest, equal tags)
	@K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) \
		sh make/yaml-check.sh calico-pins-check make/calico-pins.jq deploy/kind/calico/kustomization.yaml && echo "calico-pins-check: ok"

# E13: the controller image pin must be the chart's own release.
ENVOY_GATEWAY_IMAGE_TAG := $(word 1,$(subst @, ,$(lastword $(subst /, ,$(ENVOY_GATEWAY_IMAGE)))))
envoy-gateway-pin-check: ## Check that ENVOY_GATEWAY_IMAGE carries the chart version tag
	@[ "$(ENVOY_GATEWAY_IMAGE_TAG)" = "gateway:$(ENVOY_GATEWAY_CHART_VERSION)" ] || { echo "ENVOY_GATEWAY_IMAGE ($(ENVOY_GATEWAY_IMAGE)) must carry the tag of ENVOY_GATEWAY_CHART_VERSION ($(ENVOY_GATEWAY_CHART_VERSION)); bump them together" >&2; exit 1; }

cluster-down: ## Remove the kind cluster and its kubeconfig
	@ids=$$(docker ps -aq --filter $(KIND_LABEL)); if [ -n "$$ids" ]; then docker rm -f -v $$ids; fi
	rm -rf $(KIND_DIR)

deploy: deploy-overlay-check argo-check secrets build k8s-tools cache-dirs ## Load the :dev images into kind and apply the app (needs make cluster-up); OVERLAY=obs exports telemetry
	@if [ -z "$$(docker ps -q --filter $(KIND_LABEL))" ]; then echo "run make cluster-up first" >&2; exit 1; fi
	@$(MAKE) --no-print-directory deploy-apply cluster-smoke || { $(MAKE) --no-print-directory cluster-diagnostics; exit 1; }
	@$(loadtest_clear_restore_marker)
	@echo "http://localhost:$(CLUSTER_PORT)"

# Creates the Secrets the manifests reference from .cache/secrets/shop.env, which is mounted read-only. Nothing is printed; the keys are the variable names.
define apply_secrets
$(K8S_DOCKER) -v $(SECRETS_DIR):/secrets:ro $(K8S_TOOLS_IMAGE) sh -c ' \
	set -e; . /secrets/shop.env; \
	apply() { kubectl apply --server-side --field-manager=shop-deploy -f - > /dev/null; }; \
	kubectl -n shop create secret generic shop-auth --from-literal="SHOP_AUTH_CLIENT_SECRET=$$SHOP_AUTH_CLIENT_SECRET" --dry-run=client -o yaml | apply; \
	kubectl -n shop create secret generic valkey-auth --from-literal="VALKEY_PASSWORD=$$VALKEY_PASSWORD" --dry-run=client -o yaml | apply; \
	kubectl -n shop create secret generic keycloak-test-users --from-literal="SHOP_TEST_CUSTOMER_PASSWORD=$$SHOP_TEST_CUSTOMER_PASSWORD" \
		--from-literal="SHOP_TEST_ADMIN_PASSWORD=$$SHOP_TEST_ADMIN_PASSWORD" --dry-run=client -o yaml | apply; \
	kubectl -n shop create secret generic shop-payment --from-literal="SHOP_PAYMENT_WEBHOOK_SECRET=$$SHOP_PAYMENT_WEBHOOK_SECRET" --dry-run=client -o yaml | apply; \
	kubectl -n shop create secret generic shop-loadtest --from-literal="SHOP_LOADTEST_TOKEN=$$SHOP_LOADTEST_TOKEN" --dry-run=client -o yaml | apply'
endef

# Namespace and Secrets go in before the workloads so no pod starts against an old Secret. Each Deployment carries a hash of only the Secrets it consumes
# (values in a fixed order, never printed), so a changed secret rolls exactly its consumers. VALKEY_IMAGE and MAILPIT_IMAGE (versions.mk) are the only pins for those images.
# Mailpit exists in overlays/local; overlays/obs builds on it. OVERLAY picks the overlay deploy-apply renders.
# The image ID goes into a pod template annotation so a rebuilt :dev image rolls the pods exactly once and an unchanged one is a no-op.
# First prerequisite of deploy and deploy-apply: refuses before anything is built or applied.
deploy-overlay-check: export OVERLAY := $(OVERLAY)
deploy-overlay-check:
	@case "$$OVERLAY" in ''|*[!a-z0-9-]*) echo "OVERLAY must match [a-z0-9-]+" >&2; exit 1;; esac
	@case "$$OVERLAY" in gitops|cloud|public) echo "make deploy loads :dev images; OVERLAY=$$OVERLAY is for Argo CD, the public server or render-only use" >&2; exit 1;; esac

deploy-apply: deploy-overlay-check argo-check
	$(KIND) load docker-image --name $(CLUSTER_NAME) $(API_IMAGE) $(WEB_IMAGE) $(KEYCLOAK_DEV_IMAGE)
	$(K8S_DOCKER) $(K8S_TOOLS_IMAGE) kubectl apply --server-side --field-manager=shop-deploy -f deploy/k8s/base/namespace.yaml
	@$(call apply_secrets)
	@$(K8S_DOCKER) -v $(SECRETS_DIR):/secrets:ro -e API_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(API_IMAGE)) -e WEB_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(WEB_IMAGE)) \
		-e KEYCLOAK_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(KEYCLOAK_DEV_IMAGE)) -e VALKEY_IMAGE -e MAILPIT_IMAGE $(K8S_TOOLS_IMAGE) sh -c ' \
		set -e; . /secrets/shop.env; \
		hash() { printf "%s\n" "$$@" | sha256sum | cut -d" " -f1; }; \
		SHOP_AUTH_HASH=$$(hash "$$SHOP_AUTH_CLIENT_SECRET"); VALKEY_AUTH_HASH=$$(hash "$$VALKEY_PASSWORD"); \
		KEYCLOAK_TEST_USERS_HASH=$$(hash "$$SHOP_TEST_CUSTOMER_PASSWORD" "$$SHOP_TEST_ADMIN_PASSWORD"); \
		SHOP_PAYMENT_HASH=$$(hash "$$SHOP_PAYMENT_WEBHOOK_SECRET"); SHOP_LOADTEST_HASH=$$(hash "$$SHOP_LOADTEST_TOKEN"); \
		for attempt in 1 2 3; do \
			kubectl kustomize deploy/k8s/overlays/$(OVERLAY) \
				| sed -e "s/api-image-id-placeholder/$$API_IMAGE_ID/" -e "s/web-image-id-placeholder/$$WEB_IMAGE_ID/" -e "s/keycloak-image-id-placeholder/$$KEYCLOAK_IMAGE_ID/" \
				-e "s/shop-auth-hash-placeholder/$$SHOP_AUTH_HASH/" -e "s/valkey-auth-hash-placeholder/$$VALKEY_AUTH_HASH/" -e "s/keycloak-test-users-hash-placeholder/$$KEYCLOAK_TEST_USERS_HASH/" \
				-e "s/shop-payment-hash-placeholder/$$SHOP_PAYMENT_HASH/" -e "s/shop-loadtest-hash-placeholder/$$SHOP_LOADTEST_HASH/" \
				-e "s|valkey-image-placeholder|$$VALKEY_IMAGE|" -e "s|mailpit-image-placeholder|$$MAILPIT_IMAGE|" \
				| kubectl apply --server-side --field-manager=shop-deploy -f - && exit 0; \
			echo "apply failed (attempt $$attempt of 3)" >&2; sleep 10; \
		done; exit 1'
	$(K8S_RUN) sh -c 'rendered=$$(kubectl kustomize deploy/k8s/overlays/$(OVERLAY)); for policy in $(OBS_ONLY_NETWORK_POLICIES); do \
		printf "%s\n" "$$rendered" | grep -qx "  name: $$policy" || kubectl -n shop delete networkpolicy "$$policy" --ignore-not-found; done; \
		printf "%s\n" "$$rendered" | grep -qx "  name: loadtest" || kubectl -n shop delete httproute loadtest --ignore-not-found'
	$(KUBECTL) wait --for=condition=Ready cluster.postgresql.cnpg.io/shop-db cluster.postgresql.cnpg.io/keycloak-db -n shop --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/valkey --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/mailpit --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/keycloak --timeout=420s
	$(KUBECTL) -n shop rollout status deploy/api --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/web --timeout=300s
	$(K8S_RUN) sh deploy/k8s-tools/wait-api-replicas.sh
	$(KUBECTL) -n shop wait --for=condition=Programmed gateway/shop --timeout=180s

# Plain bash /dev/tcp from the host (no curl there); HTTP/1.1 because Envoy rejects HTTP/1.0.
cluster-smoke:
	@for path in / /api/status; do \
		ok=; \
		for attempt in $$(seq 30); do \
			if status=$$( exec 3<>/dev/tcp/127.0.0.1/$(CLUSTER_PORT) && printf 'GET %s HTTP/1.1\r\nHost: localhost:%s\r\nConnection: close\r\n\r\n' "$$path" $(CLUSTER_PORT) >&3 && head -n1 <&3 ) 2>/dev/null \
				&& case "$$status" in *' 200 '*) true;; *) false;; esac; then ok=1; break; fi; \
			sleep 2; \
		done; \
		[ -n "$$ok" ] || { echo "smoke check failed: GET $$path on 127.0.0.1:$(CLUSTER_PORT)" >&2; exit 1; }; \
		echo "smoke ok: GET $$path"; \
	done

cluster-e2e: secrets e2e-deps k8s-tools cache-dirs ## Playwright, NetworkPolicy and PDB tests against the kind cluster, with an HPA replica report (run make cluster-up deploy first)
	@$(loadtest_refuse_live_minting)
	rm -rf $(CLUSTER_REPORT_DIR)
	mkdir -p $(CLUSTER_REPORT_DIR)
	@status=0; \
	trap 'docker rm -f shop-hpa-sampler >/dev/null 2>&1 || true' EXIT; trap 'exit 130' INT TERM; \
	$(MAKE) --no-print-directory cluster-smoke || status=1; \
	set -a; . $(SECRETS_FILE); set +a; \
	docker rm -f shop-hpa-sampler >/dev/null 2>&1 || true; \
	$(K8S_DOCKER) -d --name shop-hpa-sampler $(K8S_TOOLS_IMAGE) sh deploy/k8s-tools/hpa-report.sh sample /reports/hpa-samples.csv >/dev/null; \
	docker run --rm --init --shm-size 1g --network kind --user $(HOST_UID):$(HOST_GID) -e HOME=/cache/home -e CI=true -e GITHUB_ACTIONS \
		-e E2E_UPSTREAM=shop-control-plane:30080 -e E2E_IDP_UPSTREAM=shop-control-plane:30089 -e E2E_MAILPIT_URL=http://shop-control-plane:30025 -e E2E_REPORT_DIR=/reports \
		-e SHOP_TEST_CUSTOMER_PASSWORD -e SHOP_TEST_ADMIN_PASSWORD \
		-v $(CURDIR)/tests/e2e:/e2e:ro -v $(CACHE_DIR)/home:/cache/home -v $(CURDIR)/$(CLUSTER_REPORT_DIR):/reports -w /e2e \
		$(PLAYWRIGHT_IMAGE) ./node_modules/.bin/playwright test $(E2E_ARGS) || status=1; \
	{ $(K8S_RUN) sh tests/e2e/cluster/network-policy-test.sh 2>&1 | tee $(CLUSTER_REPORT_DIR)/network-policy.log; } || status=1; \
	docker rm -f shop-hpa-sampler >/dev/null 2>&1 || true; \
	{ $(K8S_RUN) sh deploy/k8s-tools/hpa-report.sh summary /reports/hpa-samples.csv 2>&1 | tee $(CLUSTER_REPORT_DIR)/hpa.log; } || status=1; \
	{ $(K8S_RUN) sh tests/e2e/cluster/pdb-test.sh 2>&1 | tee $(CLUSTER_REPORT_DIR)/pdb.log; } || status=1; \
	limits_start=$$(date -u +%Y-%m-%dT%H:%M:%SZ); \
	{ docker run --rm --init --network kind --user $(HOST_UID):$(HOST_GID) -e HOME=/tmp -v $(CURDIR)/tests/e2e:/e2e:ro $(K6_IMAGE) run /e2e/cluster/limits-test.js 2>&1 | tee $(CLUSTER_REPORT_DIR)/limits.log; } || status=1; \
	{ $(K8S_RUN) sh tests/e2e/cluster/limits-access-log-test.sh "$$limits_start" /reports/limits.log 2>&1 | tee $(CLUSTER_REPORT_DIR)/limits-access-log.log; } || status=1; \
	$(MAKE) --no-print-directory cluster-pins-check || status=1; \
	if [ $$status -ne 0 ]; then $(MAKE) --no-print-directory cluster-diagnostics; fi; \
	exit $$status

cluster-diagnostics: cache-dirs ## Write cluster state and logs to build/reports/cluster-e2e
	@mkdir -p $(CLUSTER_REPORT_DIR)/diagnostics
	@$(K8S_RUN) sh deploy/k8s-tools/diagnostics.sh || true
	@$(KIND) export logs /reports/diagnostics/kind-logs --name $(CLUSTER_NAME) || true

kubectl: cache-dirs ## Run kubectl against the kind cluster, for example: make kubectl ARGS="get pods -n shop"
	@$(KUBECTL) $(ARGS)

cluster-traffic: ## Request /api/status every 100 ms through the gateway and print failures; Ctrl-C to stop
	docker run --rm --init -t --network kind $(ALPINE_IMAGE) sh -c ' \
		n=0; while :; do \
			n=$$((n + 1)); \
			wget -q -T 2 -O /dev/null $(CLUSTER_NODE_URL)/api/status || echo "$$(date -u +%T) FAIL"; \
			if [ $$((n % 50)) -eq 0 ]; then echo "$$n requests"; fi; \
			sleep 0.1; \
		done'

k8s-lint: cache-dirs versions-lint k8s-loadtest-guard k8s-rate-limit-guard k8s-gitops-guard k8s-public-guard k8s-cloud-guard calico-pins-check envoy-gateway-pin-check
	for overlay in $(K8S_OVERLAYS); do \
		docker run --rm --user $(HOST_UID):$(HOST_GID) -v $(CURDIR)/deploy:/deploy:ro $(KUBECTL_IMAGE) kustomize /deploy/k8s/overlays/$$overlay \
			| docker run --rm -i --user $(HOST_UID):$(HOST_GID) -v $(CACHE_DIR)/kubeconform:/cache $(KUBECONFORM_IMAGE) $(KUBECONFORM_ARGS) - || exit 1; \
	done
	docker run --rm --user $(HOST_UID):$(HOST_GID) -v $(CACHE_DIR)/kubeconform:/cache -v $(CURDIR):/work:ro -w /work $(KUBECONFORM_IMAGE) \
		$(KUBECONFORM_ARGS) deploy/kind/gatewayclass.yaml deploy/observability/grafana-route.yaml tests/e2e/cluster/network-policy-probes.yaml \
		deploy/observability/network-policies.yaml tests/e2e/cluster/network-policy-probes-obs.yaml \
		deploy/gitops/project.yaml deploy/gitops/application.yaml deploy/gitops/network-policies.yaml deploy/gitops/argocd-route.yaml \
		deploy/server/envoy-proxy-admin.yaml deploy/server/network-policies-admin.yaml deploy/server/certificate.yaml deploy/server/issuer-selfsigned.yaml deploy/server/issuer-staging.yaml deploy/server/issuer-production.yaml
