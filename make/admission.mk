# sigstore policy-controller in kind (make admission-up): pods in namespace shop must carry the supply-chain workflow's attestation, or be a pinned third-party image.
# Never runs in CI. Needs make gitops-up first (it labels namespace shop). Included from the Makefile.

ADMISSION_NAMESPACE := cosign-system
ADMISSION_DIR := deploy/admission
# Sum of memory requests in cosign-system must stay under this.
ADMISSION_MEMORY_REQUEST_LIMIT_MIB := 192
# The chart takes the image as tag@digest in webhook.image.version.
POLICY_CONTROLLER_IMAGE_VERSION := $(patsubst ghcr.io/sigstore/policy-controller/policy-controller:%,%,$(POLICY_CONTROLLER_IMAGE))
# Third-party images with a pass entry; the CNPG Postgres images come from the base imageName fields (M6).
ADMISSION_STATIC_IMAGES := $(VALKEY_IMAGE) $(MAILPIT_IMAGE) $(CNPG_OPERATOR_IMAGE)
ADMISSION_ENV = -e "STATIC_IMAGES=$(ADMISSION_STATIC_IMAGES)" -e COSIGN_IMAGE=$(COSIGN_IMAGE) -e UNLISTED_IMAGE=$(NGINX_IMAGE)

.PHONY: admission-up admission-check admission-down admission-memory

admission-up: k8s-tools cache-dirs ## Install sigstore policy-controller in kind and deny unattested images in namespace shop (needs make gitops-up)
	@if [ "$$($(KUBECTL) get namespace shop --ignore-not-found -o jsonpath='{.metadata.labels.policy\.sigstore\.dev/include}')" != true ]; then \
		echo "namespace shop lacks policy.sigstore.dev/include=true: run make gitops-up first" >&2; exit 1; fi
	printf 'apiVersion: v1\nkind: Namespace\nmetadata:\n  name: $(ADMISSION_NAMESPACE)\n  labels:\n    pod-security.kubernetes.io/enforce: baseline\n    pod-security.kubernetes.io/enforce-version: v1.36\n' \
		| $(K8S_DOCKER) $(K8S_TOOLS_IMAGE) kubectl apply --server-side --field-manager=shop-admission -f - > /dev/null
	@$(call helm_release,policy-controller,$(ADMISSION_NAMESPACE),policy-controller-$(POLICY_CONTROLLER_CHART_VERSION),policy-controller --repo https://sigstore.github.io/helm-charts --version $(POLICY_CONTROLLER_CHART_VERSION) --set webhook.image.version=$(POLICY_CONTROLLER_IMAGE_VERSION),$(ADMISSION_DIR)/values.yaml,$(POLICY_CONTROLLER_IMAGE))
	$(KUBECTL) -n $(ADMISSION_NAMESPACE) rollout status deploy/policy-controller-webhook --timeout=180s
	$(KUBECTL) apply --dry-run=server --field-manager=shop-admission -f $(ADMISSION_DIR)/shop-images.yaml
	$(K8S_DOCKER) $(ADMISSION_ENV) $(K8S_TOOLS_IMAGE) sh -c 'sh $(ADMISSION_DIR)/static-images.sh policy | kubectl apply --dry-run=server --field-manager=shop-admission -f -'
	@# no-match-policy is deny: pods in shop are refused until both policies exist, so they go in back to back.
	$(KUBECTL) apply --server-side --field-manager=shop-admission -f $(ADMISSION_DIR)/shop-images.yaml
	$(K8S_DOCKER) $(ADMISSION_ENV) $(K8S_TOOLS_IMAGE) sh -c 'sh $(ADMISSION_DIR)/static-images.sh policy | kubectl apply --server-side --field-manager=shop-admission -f -'
	@$(MAKE) --no-print-directory admission-memory
	@echo "Admission is on for namespace shop. make admission-check probes it; make admission-down removes it (also the break-glass when the webhook blocks the cluster)."

admission-check: k8s-tools cache-dirs ## Probe admission: the api digest and pinned images pass; unattested, wrong-identity and unlisted images are denied
	$(K8S_DOCKER) $(ADMISSION_ENV) $(K8S_TOOLS_IMAGE) sh $(ADMISSION_DIR)/check.sh

# Order matters: with failurePolicy Fail a dead webhook blocks every pod in shop, so the webhook configurations go before the chart (its post-delete hook uses an unpinned image, hence --no-hooks).
admission-down: k8s-tools cache-dirs ## Remove policy-controller and its policies (break-glass: also works when the webhook is down)
	-$(KUBECTL) -n $(ADMISSION_NAMESPACE) scale deploy/policy-controller-webhook --replicas=0
	$(KUBECTL) delete validatingwebhookconfiguration policy.sigstore.dev validating.clusterimagepolicy.sigstore.dev --ignore-not-found
	$(KUBECTL) delete mutatingwebhookconfiguration policy.sigstore.dev defaulting.clusterimagepolicy.sigstore.dev --ignore-not-found
	@# The policy CRD converts through the webhook; without this, listing or deleting the policies (and so deleting the CRD) hangs once the webhook is gone.
	-$(KUBECTL) patch crd clusterimagepolicies.policy.sigstore.dev --type merge -p '{"spec":{"conversion":{"strategy":"None","webhook":null}}}'
	$(HELM) uninstall policy-controller -n $(ADMISSION_NAMESPACE) --no-hooks --ignore-not-found
	$(KUBECTL) -n $(ADMISSION_NAMESPACE) delete leases --all --ignore-not-found
	$(KUBECTL) delete namespace $(ADMISSION_NAMESPACE) --ignore-not-found --wait=true
	@# The controller put a finalizer on each policy and is gone, so the policies could never be deleted (and the CRD never go).
	$(K8S_RUN) sh -c 'for policy in $$(kubectl get clusterimagepolicy -o name 2>/dev/null); do kubectl patch "$$policy" --type merge -p "{\"metadata\":{\"finalizers\":null}}"; done'
	$(KUBECTL) delete crd clusterimagepolicies.policy.sigstore.dev trustroots.policy.sigstore.dev --ignore-not-found
	rm -f $(KIND_DIR)/helm-policy-controller.stamp

# Fails when the containers in cosign-system request more than ADMISSION_MEMORY_REQUEST_LIMIT_MIB, or when one requests no memory at all.
admission-memory:
	@$(KUBECTL) -n $(ADMISSION_NAMESPACE) get pods -o go-template='{{range .items}}{{if ne .status.phase "Succeeded"}}{{range .spec.containers}}{{with .resources}}{{with .requests}}{{.memory}}{{end}}{{end}}{{"\n"}}{{end}}{{end}}{{end}}' \
		| awk -v ns=$(ADMISSION_NAMESPACE) -v limit=$(ADMISSION_MEMORY_REQUEST_LIMIT_MIB) -f make/memory-requests.awk
