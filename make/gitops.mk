# Argo CD in kind (make gitops-up): the Application `shop` tracks refs/heads/main and applies deploy/k8s/overlays/gitops. Included from the Makefile.
# Never runs in CI. `make deploy` and Argo CD exclude each other (D63); `deploy-gitops` is the CI path that applies the same overlay without Argo CD (A28).

ARGOCD_NAMESPACE := argocd
ARGOCD_URL := http://argocd.localhost:$(CLUSTER_PORT)
# Sum of memory requests in the argocd namespace must stay under this (A30).
GITOPS_MEMORY_REQUEST_LIMIT_MIB := 640
GITOPS_DIR := deploy/gitops
# The charts pin images by tag only; versions.mk holds tag@digest and the chart gets it through --set (A21).
ARGOCD_IMAGE_TAG := $(patsubst quay.io/argoproj/argocd:%,%,$(ARGOCD_IMAGE))
ARGOCD_REDIS_REPOSITORY := $(firstword $(subst :, ,$(ARGOCD_REDIS_IMAGE)))
ARGOCD_REDIS_TAG := $(patsubst $(ARGOCD_REDIS_REPOSITORY):%,%,$(ARGOCD_REDIS_IMAGE))
# Files gitops-up applies from the working tree and that Argo CD never syncs (M20). `override` keeps the command line from narrowing the list (M39); GITOPS_ALLOW_DIRTY=1 is the pre-merge escape.
override GITOPS_TRUST_PATHS := $(GITOPS_DIR) deploy/k8s/base/namespace.yaml deploy/k8s/components/kind/envoy-proxy.yaml
# git inside the tools image: the repository is mounted read-only and owned by another user.
git_in_tools = $(K8S_RUN) sh -c 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="*"; $(1)'

# gitops-up applies only what gitops-trust-check wrote (JSON produced by Helm's parser, M62): project, application, route and the values for helm.
GITOPS_CHECKED := build/gitops-up/checked
# Installs the chart with the checked values. The chart's sha256 is verified again inside the same container run as helm upgrade (M60). helm upgrade takes no --kube-version (only helm template does).
define argocd_install
stamp=$(KIND_DIR)/helm-argocd.stamp; want="argo-cd-$(ARGOCD_CHART_VERSION) $$(sha256sum $(GITOPS_CHECKED)/values.json | cut -d' ' -f1) $(ARGOCD_CHART_SHA256) $(ARGOCD_IMAGE) $(ARGOCD_REDIS_IMAGE)"; \
if [ "$$(cat $$stamp 2>/dev/null)" = "$$want" ] && $(HELM) list -n $(ARGOCD_NAMESPACE) --deployed --filter '^argocd$$' -o json | grep -qF '"chart":"argo-cd-$(ARGOCD_CHART_VERSION)"'; then \
	echo "argocd: argo-cd-$(ARGOCD_CHART_VERSION) already deployed with unchanged values"; \
else \
	$(K8S_RUN) sh -c 'echo "$(ARGOCD_CHART_SHA256)  $(ARGOCD_CHART_IN_CONTAINER)" | sha256sum -c - >/dev/null || { echo "argocd chart sha256 mismatch; nothing installed" >&2; exit 1; }; \
		helm upgrade --install argocd $(ARGOCD_CHART_IN_CONTAINER) --set global.image.tag=$(ARGOCD_IMAGE_TAG) --set redis.image.repository=$(ARGOCD_REDIS_REPOSITORY) --set redis.image.tag=$(ARGOCD_REDIS_TAG) -f $(GITOPS_CHECKED)/values.json -n $(ARGOCD_NAMESPACE) --create-namespace --wait --timeout 5m' && echo "$$want" > $$stamp; \
fi
endef

.PHONY: gitops-up gitops-down gitops-status gitops-sync gitops-memory deploy-gitops argo-check

# argo_refuse: exits 1 when Argo CD manages this cluster. The CRD is looked up with --ignore-not-found, so only a missing CRD counts as "no Argo CD"; any kubectl error fails closed (R6, M16).
# An Application in any namespace refuses, and so does a Deployment whose fields Argo CD's controller applied (the Application may have been deleted but its managedFields remain).
define argo_refuse
refuse() { echo "Argo CD manages this cluster: run make gitops-down first (or make cluster-down cluster-up)" >&2; exit 1; }; \
crd=$$($(KUBECTL) get crd applications.argoproj.io --ignore-not-found -o name) || exit 1; \
if [ -n "$$crd" ]; then apps=$$($(KUBECTL) get applications.argoproj.io -A -o name) || exit 1; [ -z "$$apps" ] || refuse; fi; \
managers=$$($(KUBECTL) -n shop get deploy api --ignore-not-found -o jsonpath='{.metadata.managedFields[*].manager}') || exit 1; \
case " $$managers " in *' argocd-controller '*) refuse;; esac
endef

# Prerequisite of deploy, before anything is built. Without a cluster it does nothing: deploy then says "run make cluster-up first".
argo-check: cache-dirs k8s-tools
	@if [ -z "$$(docker ps -q --filter $(KIND_LABEL))" ]; then exit 0; fi; $(call argo_refuse)

gitops-up: secrets k8s-tools cache-dirs argocd-chart ## Install Argo CD in kind and let it deploy overlays/gitops from main (needs make cluster-up, no obs); http://argocd.localhost:8088
	@if [ -z "$$(docker ps -q --filter $(KIND_LABEL))" ]; then echo "run make cluster-up first" >&2; exit 1; fi
	@obs=$$($(KUBECTL) get namespace $(OBS_NAMESPACE) --ignore-not-found -o name) || exit 1; \
	if [ -z "$(ALLOW_BOTH)" ] && [ -n "$$obs" ]; then \
		echo "the obs stack is installed and the node cannot hold both stacks (memory): run make obs-down first, or ALLOW_BOTH=1 to override" >&2; exit 1; fi
	@managers=$$($(KUBECTL) -n shop get deploy api --ignore-not-found -o jsonpath='{.metadata.managedFields[*].manager}') || exit 1; \
	case " $$managers " in *' shop-deploy '*) \
		echo "make deploy applied this stack (field manager shop-deploy), and Argo CD cannot remove those fields: run make cluster-down cluster-up first" >&2; exit 1;; esac
	@dirty=$$($(call git_in_tools,git status --porcelain -- $(GITOPS_TRUST_PATHS))) || exit 1; \
	if [ -n "$$dirty" ] && [ -n "$(GITOPS_ALLOW_DIRTY)" ]; then \
		echo "warning: GITOPS_ALLOW_DIRTY is set: applying uncommitted trust files (a pre-merge escape; never use it on a cluster that matters):" >&2; echo "$$dirty" >&2; \
	elif [ -n "$$dirty" ]; then echo "uncommitted changes in the files gitops-up applies; commit or discard them first (before slice 6b merges, GITOPS_ALLOW_DIRTY=1 skips this check):" >&2; echo "$$dirty" >&2; exit 1; fi; \
	if ! $(call git_in_tools,git diff --quiet origin/main -- $(GITOPS_TRUST_PATHS)); then \
		echo "warning: $(GITOPS_TRUST_PATHS) differ from origin/main (expected before slice 6b merges); re-run make gitops-up after they change on main" >&2; fi
	@cidrs=$$(sed -n 's/^  \(podSubnet\|serviceSubnet\): //p' deploy/kind/cluster.yaml) || exit 1; \
	[ "$$(printf '%s\n' "$$cidrs" | grep -c .)" -eq 2 ] || { echo "deploy/kind/cluster.yaml must hold exactly one podSubnet and one serviceSubnet, found: $$cidrs" >&2; exit 1; }; \
	for cidr in $$cidrs; do \
		grep -q "^              - $$cidr$$" $(GITOPS_DIR)/network-policies.yaml || { echo "$(GITOPS_DIR)/network-policies.yaml does not exclude $$cidr, a range of deploy/kind/cluster.yaml" >&2; exit 1; }; done
	@mkdir -p $(GITOPS_CHECKED) && $(MAKE) --no-print-directory gitops-trust-check GITOPS_TRUST_SRC=$(GITOPS_DIR) GITOPS_TRUST_OUT=$(GITOPS_CHECKED) || { echo "$(GITOPS_DIR) fails the gitops guard checks; nothing was applied" >&2; exit 1; }
	@$(MAKE) --no-print-directory argocd-config-check ARGOCD_VALUES=$(GITOPS_DIR)/argocd-values.yaml ARGOCD_CONFIG_EXPECTED=$(GITOPS_DIR)/argocd-config.expected.yaml || { echo "$(GITOPS_DIR)/argocd-values.yaml renders Argo CD settings that differ from $(GITOPS_DIR)/argocd-config.expected.yaml; nothing was applied" >&2; exit 1; }
	printf 'apiVersion: v1\nkind: Namespace\nmetadata:\n  name: $(ARGOCD_NAMESPACE)\n  labels:\n    pod-security.kubernetes.io/enforce: restricted\n    pod-security.kubernetes.io/enforce-version: v1.36\n    pod-security.kubernetes.io/audit: restricted\n    pod-security.kubernetes.io/audit-version: v1.36\n    pod-security.kubernetes.io/warn: restricted\n    pod-security.kubernetes.io/warn-version: v1.36\n' \
		| $(K8S_DOCKER) $(K8S_TOOLS_IMAGE) kubectl apply --server-side --field-manager=shop-deploy -f - > /dev/null
	@$(argocd_install)
	$(KUBECTL) apply --server-side --field-manager=shop-deploy -f $(GITOPS_DIR)/network-policies.yaml -f $(GITOPS_CHECKED)/route.json
	$(KUBECTL) apply --server-side --field-manager=shop-deploy -f deploy/k8s/base/namespace.yaml
	$(KUBECTL) label namespace shop policy.sigstore.dev/include=true --overwrite
	@include=$$($(KUBECTL) get namespace shop -o jsonpath='{.metadata.labels.policy\.sigstore\.dev/include}') && enforce=$$($(KUBECTL) get namespace shop -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}') \
		&& [ "$$include" = true ] && [ "$$enforce" = restricted ] || { echo "namespace shop lacks policy.sigstore.dev/include=true or pod-security.kubernetes.io/enforce=restricted" >&2; exit 1; }
	@$(call apply_secrets)
	$(KUBECTL) apply --server-side --field-manager=shop-deploy -f deploy/k8s/components/kind/envoy-proxy.yaml
	$(KUBECTL) apply --server-side --field-manager=shop-deploy -f $(GITOPS_CHECKED)/project.json -f $(GITOPS_CHECKED)/application.json
	@echo "waiting for Application shop to be Synced and Healthy (up to 15 min; the first sync pulls every image)"
	@for attempt in $$(seq 90); do \
		state=$$($(KUBECTL) -n $(ARGOCD_NAMESPACE) get application shop -o jsonpath='{.status.sync.status} {.status.health.status}' 2>/dev/null || true); \
		[ "$$state" != "Synced Healthy" ] || { echo "Application shop: $$state"; exit 0; }; \
		[ $$((attempt % 6)) -ne 0 ] || echo "Application shop: $${state:-not reported yet}"; \
		sleep 10; \
	done; echo "Application shop is not Synced and Healthy after 15 min: make kubectl ARGS=\"-n $(ARGOCD_NAMESPACE) get application shop -o yaml\"" >&2; exit 1
	@$(MAKE) --no-print-directory gitops-memory
	@echo "Argo CD $(ARGOCD_URL) (anonymous read-only). Re-run make gitops-up after $(GITOPS_DIR), base/namespace.yaml or components/kind/envoy-proxy.yaml change on main."

gitops-down: ## Remove Argo CD and what it deployed from kind (CNPG Clusters stay when main's overlay carries Delete=false); make deploy works again
	@if [ -n "$$($(KUBECTL) get crd applications.argoproj.io --ignore-not-found -o name)" ]; then \
		$(KUBECTL) -n $(ARGOCD_NAMESPACE) delete application shop --ignore-not-found --wait --timeout=300s \
		|| { echo "the Application did not delete in 300 s: look at make kubectl ARGS=\"-n $(ARGOCD_NAMESPACE) describe application shop\"; if it is stuck, make cluster-down cluster-up (finalizers are never stripped)" >&2; exit 1; }; fi
	@if [ -n "$$($(KUBECTL) get namespace shop --ignore-not-found -o name)" ]; then $(KUBECTL) label namespace shop policy.sigstore.dev/include-; fi
	$(HELM) uninstall argocd -n $(ARGOCD_NAMESPACE) --ignore-not-found --wait
	rm -f $(KIND_DIR)/helm-argocd.stamp
	$(KUBECTL) delete namespace $(ARGOCD_NAMESPACE) --ignore-not-found --wait=true
	$(KUBECTL) delete crd applications.argoproj.io applicationsets.argoproj.io appprojects.argoproj.io --ignore-not-found

# Sync status, health and the synced revision; then the Deployment images of Argo CD's own render of that revision (the server's manifests endpoint through the API server proxy; status.summary.images stays empty) against each Deployment's pod template, and rollout status. Exit 1 on a mismatch or an unfinished rollout.
gitops-status: k8s-tools cache-dirs ## Argo CD sync status, health, revision, and whether the shop Deployments run what Argo CD rendered
	@$(K8S_RUN) sh -c ' \
		set -eu; \
		app=$$(kubectl -n $(ARGOCD_NAMESPACE) get application shop -o json); \
		revision=$$(printf "%s" "$$app" | jq -r ".status.sync.revision // \"none\""); \
		printf "%s" "$$app" | jq -r "\"sync: \(.status.sync.status // \"unknown\")  health: \(.status.health.status // \"unknown\")  revision: \(.status.sync.revision // \"none\")\""; \
		export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="*"; \
		local_main=$$(git rev-parse --verify -q origin/main || true); \
		[ -z "$$local_main" ] || [ "$$local_main" = "$$revision" ] || echo "note: local origin/main is $$local_main, Argo CD has synced $$revision (git fetch may be due, or a sync is pending)"; \
		wanted=$$(kubectl get --raw /api/v1/namespaces/$(ARGOCD_NAMESPACE)/services/argocd-server:80/proxy/api/v1/applications/shop/manifests \
			| jq -r ".manifests[] | fromjson | select(.kind == \"Deployment\") | .metadata.name as \$$name | .spec.template.spec | ([.containers[].image] + [(.initContainers // [])[].image])[] | \"\(\$$name)\t\(.)\"" | sort -u); \
		running=$$(kubectl -n shop get deploy -o json | jq -r ".items[] | .metadata.name as \$$name | .spec.template.spec | ([.containers[].image] + [(.initContainers // [])[].image])[] | \"\(\$$name)\t\(.)\"" | sort -u); \
		status=0; \
		[ -n "$$wanted" ] || { echo "Argo CD rendered no Deployment images" >&2; status=1; }; \
		tab=$$(printf "\t"); \
		extra=$$(printf "%s\n" "$$running" | while IFS="$$tab" read -r name image; do printf "%s\n" "$$wanted" | grep -qxF "$$name$$tab$$image" || echo "MISMATCH: Deployment $$name runs $$image, which Argo CD did not render for it"; done); \
		missing=$$(printf "%s\n" "$$wanted" | while IFS="$$tab" read -r name image; do printf "%s\n" "$$running" | grep -qxF "$$name$$tab$$image" || echo "MISMATCH: Argo CD rendered $$image for Deployment $$name, which does not run it"; done); \
		[ -z "$$extra$$missing" ] || { printf "%s\n" "$$extra" "$$missing" | grep . >&2; status=1; }; \
		for deployment in $$(kubectl -n shop get deploy -o name); do kubectl -n shop rollout status "$$deployment" --timeout=10s >/dev/null || { echo "ROLLOUT NOT COMPLETE: $$deployment" >&2; status=1; }; done; \
		[ $$status -ne 0 ] || echo "shop Deployments match the images Argo CD rendered; rollouts complete"; \
		exit $$status'

gitops-sync: ## Ask Argo CD to refresh the Application now instead of waiting for the next poll
	$(KUBECTL) -n $(ARGOCD_NAMESPACE) annotate --overwrite application/shop argocd.argoproj.io/refresh=normal

# Fails when the containers in the argocd namespace request more than GITOPS_MEMORY_REQUEST_LIMIT_MIB, or when one requests no memory at all.
gitops-memory:
	@$(KUBECTL) -n $(ARGOCD_NAMESPACE) get pods -o go-template='{{range .items}}{{if ne .status.phase "Succeeded"}}{{range .spec.containers}}{{with .resources}}{{with .requests}}{{.memory}}{{end}}{{end}}{{"\n"}}{{end}}{{end}}{{end}}' \
		| awk -v ns=$(ARGOCD_NAMESPACE) -v limit=$(GITOPS_MEMORY_REQUEST_LIMIT_MIB) -f make/memory-requests.awk

# What CI runs on digest PRs (A28): the gitops overlay, applied the way Argo CD would, with images pulled from GHCR. No build, no kind load, no placeholders.
# Namespace and Secrets go in first, as in deploy-apply. Refuses when Argo CD manages the cluster.
deploy-gitops: secrets k8s-tools cache-dirs ## Apply overlays/gitops without Argo CD (digests pulled from GHCR); what CI runs on digest PRs
	@if [ -z "$$(docker ps -q --filter $(KIND_LABEL))" ]; then echo "run make cluster-up first" >&2; exit 1; fi
	@$(call argo_refuse)
	$(KUBECTL) apply --server-side --field-manager=shop-deploy -f deploy/k8s/base/namespace.yaml
	@$(call apply_secrets)
	$(K8S_RUN) sh -c 'kubectl kustomize deploy/k8s/overlays/gitops | kubectl apply --server-side --field-manager=shop-deploy -f -'
	$(KUBECTL) wait --for=condition=Ready cluster.postgresql.cnpg.io/shop-db cluster.postgresql.cnpg.io/keycloak-db -n shop --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/valkey --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/mailpit --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/keycloak --timeout=420s
	$(KUBECTL) -n shop rollout status deploy/api --timeout=300s
	$(KUBECTL) -n shop rollout status deploy/web --timeout=300s
	$(K8S_RUN) sh deploy/k8s-tools/wait-api-replicas.sh
	$(KUBECTL) -n shop wait --for=condition=Programmed gateway/shop --timeout=180s
	@$(MAKE) --no-print-directory cluster-smoke || { $(MAKE) --no-print-directory cluster-diagnostics; exit 1; }
