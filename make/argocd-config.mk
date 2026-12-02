# Argo CD security settings checked by rendering the pinned chart (brief amendments M44, M50 to M53, M56 to M59, M62). Included from the Makefile after make/gitops.mk.
# The values file is parsed by Helm's own values loader (make/gitops-yaml.sh values-json: all documents merged, template delimiters in strings or keys refused, top-level allow-list,
# no metrics toggles) and the chart is rendered from that JSON, so what is checked is what gitops-up installs. The chart is rendered with helm template in the k8s-tools image, offline,
# from one downloaded file whose sha256 is pinned (ARGOCD_CHART_SHA256), with --kube-version of the kind node and the same --set flags as gitops-up.
# The data of the ConfigMaps argocd-rbac-cm, argocd-cm and argocd-cmd-params-cm is extracted verbatim (make/gitops-argocd-config.awk) and every rendered object is hashed;
# the text is diffed against the expected file, so a policy.csv blank line, a deeper-indented grant, a policy.extra.csv key or server.disable.auth fails like any other change.
# The four pins (ARGOCD_CHART_VERSION, ARGOCD_CHART_SHA256, ARGOCD_IMAGE, ARGOCD_REDIS_IMAGE) may come from the caller (gitops-verify passes the head's); every recipe re-checks their format
# and reads them from the environment (never from make text), so a hostile value cannot reach a shell command or the chart's --set flags.

ARGOCD_VALUES ?= deploy/gitops/argocd-values.yaml
ARGOCD_CONFIG_EXPECTED ?= deploy/gitops/argocd-config.expected.yaml
ARGOCD_CONFIG_BASE ?= deploy/gitops/argocd-config.expected.yaml
ARGOCD_CONFIG_DIR := build/argocd-config
ARGOCD_CONFIG_FIXTURES := deploy/k8s/testdata/argocd-config
# The kind node's Kubernetes version (v1.36.4 from kindest/node:v1.36.4@sha256:...): .Capabilities.KubeVersion in the render.
ARGOCD_KUBE_VERSION := $(firstword $(subst @, ,$(patsubst kindest/node:%,%,$(KIND_NODE_IMAGE))))

# make would expand $(shell ...) in a pin given on the command line before any recipe runs, so a dollar sign in a pin stops make here.
$(foreach pin,ARGOCD_CHART_VERSION ARGOCD_CHART_SHA256 ARGOCD_IMAGE ARGOCD_REDIS_IMAGE,$(if $(findstring $$,$(value $(pin))),$(error $(pin) must not contain a dollar sign)))
export ARGOCD_VALUES ARGOCD_CONFIG_EXPECTED ARGOCD_CONFIG_BASE ARGOCD_KUBE_VERSION ARGOCD_CHART_VERSION ARGOCD_CHART_SHA256 ARGOCD_IMAGE ARGOCD_REDIS_IMAGE

# The cache is the container's HOME (/cache/home), so the downloaded chart is ARGOCD_CHART_IN_CONTAINER inside the tool image.
# The URL is the one the chart repository's index.yaml lists for the version (argoproj.github.io/argo-helm serves the index; the .tgz lives in the GitHub release).
# These three make variables are for gitops.mk; the recipes below build the same names in the shell from the validated environment.
ARGOCD_CHART_FILE := argo-cd-$(ARGOCD_CHART_VERSION).tgz
ARGOCD_CHART_TGZ := $(CACHE_DIR)/home/charts/$(ARGOCD_CHART_FILE)
ARGOCD_CHART_IN_CONTAINER := /cache/home/charts/$(ARGOCD_CHART_FILE)
ARGOCD_CHART_URL := https://github.com/argoproj/argo-helm/releases/download/argo-cd-$(ARGOCD_CHART_VERSION)/$(ARGOCD_CHART_FILE)

# The expected file holds: render-sha256 (the whole helm template output; deterministic, rendered twice byte-identical, so nothing is stripped before hashing),
# the data of the three security ConfigMaps verbatim, then one line per rendered object, "kind/namespace/name sha256:<hash of that document>" (namespace "-" for cluster-scoped),
# sorted bytewise, so a review diff shows which object changed.
# Shell functions: argocd_pins validates the four pins and sets chart_file, image_tag, redis_repository, redis_tag; argocd_config_text <values file> prints the text;
# argocd_config_diff <values file> <expected file> diffs it. Paths are repo-relative (the repository is mounted read-only at /work).
define argocd_config_functions
path_error() { echo "argocd-config: '$$1' must be a repo-relative path of letters, digits and . _ - /" >&2; return 1; }; \
safe_path() { case "$$1" in ''|/*|*..*|*[!A-Za-z0-9._/-]*) path_error "$$1"; return 1;; esac; [ -f "$$1" ] || { echo "argocd-config: $$1 does not exist" >&2; return 1; }; }; \
safe_output_path() { case "$$1" in ''|/*|*..*|*[!A-Za-z0-9._/-]*) path_error "$$1"; return 1;; esac; [ ! -d "$$1" ] || { echo "argocd-config: $$1 is a directory" >&2; return 1; }; }; \
pin_error() { echo "argocd-config: $$1 does not have the expected format ($$2)" >&2; return 1; }; \
argocd_pins() { \
	tag_pattern='[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}@sha256:[0-9a-f]{64}'; \
	printf '%s\n' "$$ARGOCD_CHART_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' || { pin_error ARGOCD_CHART_VERSION "major.minor.patch"; return 1; }; \
	printf '%s\n' "$$ARGOCD_CHART_SHA256" | grep -Eq '^[0-9a-f]{64}$$' || { pin_error ARGOCD_CHART_SHA256 "64 lowercase hex digits"; return 1; }; \
	printf '%s\n' "$$ARGOCD_IMAGE" | grep -Eq "^quay\.io/argoproj/argocd:$$tag_pattern\$$" || { pin_error ARGOCD_IMAGE "quay.io/argoproj/argocd:<tag>@sha256:<64 hex digits>"; return 1; }; \
	printf '%s\n' "$$ARGOCD_REDIS_IMAGE" | grep -Eq "^redis:$$tag_pattern\$$" || { pin_error ARGOCD_REDIS_IMAGE "redis:<tag>@sha256:<64 hex digits>"; return 1; }; \
	printf '%s\n' "$$ARGOCD_KUBE_VERSION" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$$' || { pin_error ARGOCD_KUBE_VERSION "vMAJOR.MINOR.PATCH, from KIND_NODE_IMAGE"; return 1; }; \
	chart_file=argo-cd-$$ARGOCD_CHART_VERSION.tgz; image_tag=$${ARGOCD_IMAGE#quay.io/argoproj/argocd:}; redis_repository=redis; redis_tag=$${ARGOCD_REDIS_IMAGE#redis:}; \
}; \
argocd_config_text() { \
	argocd_pins && safe_path "$$1" || return 1; \
	mkdir -p $(ARGOCD_CONFIG_DIR); work=$$(mktemp -d "$(ARGOCD_CONFIG_DIR)/work.XXXXXX") || return 1; \
	K8S_TOOLS_IMAGE=$(K8S_TOOLS_IMAGE) RUN_USER=$(HOST_UID):$(HOST_GID) sh make/gitops-yaml.sh values-json "$$1" "$$work/values.json" || { rm -r -- "$$work"; return 1; }; \
	rendered=$$(docker run --rm --pull=never --network none $(AS_HOST) -v $(CURDIR):/work:ro -w /work $(K8S_TOOLS_IMAGE) \
		helm template argocd /cache/home/charts/$$chart_file --namespace $(ARGOCD_NAMESPACE) -f "$$work/values.json" --kube-version "$$ARGOCD_KUBE_VERSION" \
		--set global.image.tag="$$image_tag" --set redis.image.repository="$$redis_repository" --set redis.image.tag="$$redis_tag") || { echo "argocd-config: helm template failed for $$1" >&2; rm -r -- "$$work"; return 1; }; \
	printf 'render-sha256: %s\n' "$$(printf '%s\n' "$$rendered" | sha256sum | cut -d' ' -f1)"; \
	: > "$$work/objects"; \
	printf '%s\n' "$$rendered" | awk -v dir="$$work" -f make/gitops-argocd-config.awk; \
	printf -- '---\nObjects\n'; \
	while read -r object number; do printf '%s sha256:%s\n' "$$object" "$$(sha256sum < "$$work/doc.$$number" | cut -d' ' -f1)"; done < "$$work/objects" | LC_ALL=C sort; \
	rm -r -- "$$work"; \
}; \
argocd_config_diff() { \
	safe_path "$$2" || return 1; \
	mkdir -p $(ARGOCD_CONFIG_DIR) && actual=$$(mktemp "$(ARGOCD_CONFIG_DIR)/actual.XXXXXX") && argocd_config_text "$$1" > "$$actual" || return 1; \
	diff -u "$$2" "$$actual" || { rm -f "$$actual"; echo "argocd-config: the chart rendered from $$1 differs from $$2 (ConfigMap data, the object list or any other rendered field changed; run make argocd-config-update in a separate, reviewed pull request)" >&2; return 1; }; \
	rm -f "$$actual"; \
};
endef

.PHONY: argocd-chart argocd-config-check argocd-config-update argocd-config-diff argocd-config-check-test

# Downloads the chart into the cache from the argo-helm release URL of ARGOCD_CHART_VERSION only, and refuses any file whose sha256 differs from ARGOCD_CHART_SHA256; a cached file is reused only after the same check.
argocd-chart: cache-dirs k8s-tools ## Download the pinned Argo CD chart into the cache and verify its sha256 (ARGOCD_CHART_TGZ)
	@$(argocd_config_functions) argocd_pins || exit 1; \
	chart_host=$(CACHE_DIR)/home/charts/$$chart_file; mkdir -p $(CACHE_DIR)/home/charts; \
	if [ -f $$chart_host ] && echo "$$ARGOCD_CHART_SHA256  $$chart_host" | sha256sum -c - >/dev/null 2>&1; then exit 0; fi; \
	rm -f $$chart_host; \
	url=https://github.com/argoproj/argo-helm/releases/download/argo-cd-$$ARGOCD_CHART_VERSION/$$chart_file; \
	download=$$(mktemp $(CACHE_DIR)/home/charts/download.XXXXXX) || exit 1; \
	docker run --rm --pull=never $(AS_HOST) $(K8S_TOOLS_IMAGE) wget -q -O /cache/home/charts/$$(basename $$download) "$$url" || { rm -f $$download; echo "argocd-chart: download of $$url failed" >&2; exit 1; }; \
	if ! echo "$$ARGOCD_CHART_SHA256  $$download" | sha256sum -c - >/dev/null 2>&1; then rm -f $$download; echo "argocd-chart: $$chart_file does not match ARGOCD_CHART_SHA256 ($$ARGOCD_CHART_SHA256); refusing it" >&2; exit 1; fi; \
	chmod 644 $$download && mv $$download $$chart_host

argocd-config-check: argocd-chart ## Render the Argo CD chart and compare it with the expected file (ARGOCD_VALUES, ARGOCD_CONFIG_EXPECTED)
	@$(argocd_config_functions) argocd_config_diff "$$ARGOCD_VALUES" "$$ARGOCD_CONFIG_EXPECTED" && echo "argocd config ok"

# Rewrites the expected file from the values file and prints the diff of the previous render (kept in the cache) against the new one. Review the diff: it is the security-relevant change.
argocd-config-update: argocd-chart
	@$(argocd_config_functions) safe_output_path "$$ARGOCD_CONFIG_EXPECTED" || exit 1; \
	mkdir -p $(ARGOCD_CONFIG_DIR) $(CACHE_DIR)/argocd-config; previous=$(CACHE_DIR)/argocd-config/previous-render.yaml; \
	new=$$(mktemp "$(ARGOCD_CONFIG_DIR)/expected.XXXXXX") && argocd_config_text "$$ARGOCD_VALUES" > "$$new" || { rm -f "$$new"; exit 1; }; \
	if [ -f $$previous ]; then diff -u $$previous "$$new" || true; else echo "argocd-config: no previous render in the cache, no diff to print"; fi; \
	cp "$$new" $$previous && cp "$$new" "$$ARGOCD_CONFIG_EXPECTED" && rm -f "$$new" && echo "wrote $$ARGOCD_CONFIG_EXPECTED"

# A readable diff of two expected files (CI writes it to the job summary). Exit 0 whether or not they differ; non-zero only for an invalid path.
argocd-config-diff:
	@$(argocd_config_functions) safe_path "$$ARGOCD_CONFIG_BASE" && safe_path "$$ARGOCD_CONFIG_EXPECTED" || exit 1; \
	diff -u "$$ARGOCD_CONFIG_BASE" "$$ARGOCD_CONFIG_EXPECTED" || true

# Each case edits a copy of the real values file with awk and must (1) differ from the real file and (2) fail the check with the expected text in the output.
# blank-line-grant to disable-auth are the bypasses of the removed sed/awk policy check. extra-objects and the template cases are the cluster-state and tpl branches (S11, S15, M57):
# a template written as \x7b\x7b, \U0000007b, an escaped line break, !!binary, a folded, literal or single-quoted scalar, in a mapping key, or in a second YAML document (Helm merges every document of a values file).
# The last loop gives each malformed pin to argocd_pins. Each run uses its own mktemp directory, so parallel runs do not collide.
argocd-config-check-test: argocd-chart
	@mkdir -p $(ARGOCD_CONFIG_DIR); \
	$(argocd_config_functions) \
	test_dir=$$(mktemp -d "$(ARGOCD_CONFIG_DIR)/test.XXXXXX") || exit 1; trap 'rm -r -- "$$test_dir"' EXIT; \
	grant='p, role:anon, *, *, */*, allow'; failed=0; cases=0; \
	run_case() { name=$$1; script=$$2; want=$$3; file=$$test_dir/$$name.yaml; cases=$$((cases + 1)); \
		awk "$$script" "$$ARGOCD_VALUES" > $$file; \
		! cmp -s $$file "$$ARGOCD_VALUES" || { echo "$$name: the edit did not change the values file (update the case)" >&2; failed=1; return; }; \
		if out=$$(argocd_config_diff $$file "$$ARGOCD_CONFIG_EXPECTED" 2>&1); then echo "$$name: expected a failure, the check passed" >&2; failed=1; return; fi; \
		printf '%s\n' "$$out" | grep -qF -- "$$want" || { echo "$$name: failed without '$$want' in the output:" >&2; printf '%s\n' "$$out" >&2; failed=1; }; }; \
	after_server() { run_case "$$1" '{print} /^server:$$/ {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/'"$$2"'") > 0) print l}' "$$3"; }; \
	run_case blank-line-grant "{print} /^      p, role:anon, projects, get, shop, allow\$$/ {print \"\"; print \"      $$grant\"}" "+    $$grant"; \
	run_case deeper-indented-grant "{print} /^      p, role:anon, projects, get, shop, allow\$$/ {print \"        $$grant\"}" "+      $$grant"; \
	run_case extra-csv "{print} /^    policy.default: role:anon\$$/ {print \"    policy.extra.csv: |\"; print \"      $$grant\"}" "+  policy.extra.csv"; \
	run_case disable-auth "{print} /^    server.insecure: true\$$/ {print \"    server.disable.auth: true\"}" "+  server.disable.auth"; \
	run_case extra-objects '{print} END {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/extra-objects.yaml") > 0) print l}' "top-level key not allowed: \"extraObjects\""; \
	run_case extra-objects-lookup '{print} END {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/extra-objects-lookup.yaml") > 0) print l}' "contains '{{'"; \
	run_case second-document-extra-objects '{print} END {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/second-document-extra-objects.yaml") > 0) print l}' "top-level key not allowed: \"extraObjects\""; \
	run_case second-document-escaped-template '{print} END {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/second-document-escaped-template.yaml") > 0) print l}' "contains '{{' or '}}'"; \
	run_case controller-metrics '{print} /^controller:$$/ {while ((getline l < "$(ARGOCD_CONFIG_FIXTURES)/metrics-toggle.yaml") > 0) print l}' "metrics, ServiceMonitor and PrometheusRule settings are not allowed"; \
	after_server server-node-port server-node-port.yaml "+Service/argocd/argocd-server sha256:"; \
	after_server server-extra-arg server-extra-arg.yaml "+Deployment/argocd/argocd-server sha256:"; \
	after_server escaped-template-value escaped-template-value.yaml "contains '{{' or '}}'"; \
	after_server unicode-escaped-template-value unicode-escaped-template-value.yaml "contains '{{' or '}}'"; \
	after_server escaped-linebreak-template escaped-linebreak-template.yaml "contains '{{' or '}}'"; \
	after_server binary-template-value binary-template-value.yaml "contains '{{' or '}}'"; \
	after_server template-in-key template-in-key.yaml "contains '{{' or '}}'"; \
	after_server folded-block-template folded-block-template.yaml "contains '{{'"; \
	after_server literal-block-template literal-block-template.yaml "contains '{{'"; \
	after_server single-quoted-template single-quoted-template.yaml "contains '{{'"; \
	run_case admin-enabled '{sub(/admin.enabled: "false"/, "admin.enabled: \"true\""); print}' '+  admin.enabled: "true"'; \
	run_case default-admin '{sub(/policy.default: role:anon/, "policy.default: role:admin"); print}' "+  policy.default: role:admin"; \
	pin_case() { cases=$$((cases + 1)); if ( eval "$$1"; argocd_pins ) >/dev/null 2>&1; then echo "pin case '$$1' was accepted" >&2; failed=1; fi; }; \
	digest=0000000000000000000000000000000000000000000000000000000000000000; \
	pin_case "ARGOCD_CHART_VERSION='10.19'"; pin_case "ARGOCD_CHART_VERSION='10.19.1; id'"; pin_case "ARGOCD_CHART_SHA256='abc'"; \
	pin_case "ARGOCD_IMAGE='quay.io/evil/argocd:v3.6.3@sha256:$$digest'"; pin_case "ARGOCD_IMAGE='quay.io/argoproj/argocd:v3.6.3,server.extraContainers[0].name=x@sha256:$$digest'"; \
	pin_case "ARGOCD_IMAGE='quay.io/argoproj/argocd:v3.6.3'"; pin_case "ARGOCD_REDIS_IMAGE='docker.io/redis:8@sha256:$$digest'"; pin_case "ARGOCD_REDIS_IMAGE='redis:8 @sha256:$$digest'"; \
	[ $$failed -eq 0 ] || exit 1; \
	argocd_config_diff "$$ARGOCD_VALUES" "$$ARGOCD_CONFIG_EXPECTED" >/dev/null && echo "argocd config check fixtures ok ($$cases bad, the real file passes)"
