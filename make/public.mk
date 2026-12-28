# The public server's proof on this machine and in CI: k3s in a container with deploy/server/k3s-config.yaml, then the server's own scripts. Included from the Makefile.
# Never touches the kind cluster or its files.

PUBLIC_NAME := shop-public
PUBLIC_DIR := $(CACHE_DIR)/public
PUBLIC_REPORT_DIR := build/reports/public-e2e
PUBLIC_WRAPPER_DIR := build/public-deploy
PUBLIC_IMAGES ?= local
PUBLIC_HTTP_PORT := 8480
PUBLIC_HTTPS_PORT := 8443
# The name in the certificate, so these targets do not repeat it.
PUBLIC_HOST = $(shell sed -n '/^  dnsNames:/{n;s/^ *- //p;}' deploy/server/certificate.yaml)

# kubectl, Helm and the server scripts run in the tools image on the proof's own network.
PUBLIC_FLAGS = --pull=never -i $(AS_HOST) --network $(PUBLIC_NAME) -e KUBECONFIG=/cache/public/kubeconfig \
	-v $(PUBLIC_DIR):/cache/public:ro -v $(CURDIR):/work:ro -v $(CURDIR)/$(PUBLIC_REPORT_DIR):/reports -w /work
PUBLIC_DOCKER = docker run --rm $(PUBLIC_FLAGS)
PUBLIC_RUN = $(PUBLIC_DOCKER) $(K8S_TOOLS_IMAGE)
PUBLIC_KUBECTL = $(PUBLIC_RUN) kubectl
# The shell checks also drive Docker (two client containers, k3s inside the node), so they get the socket.
PUBLIC_CHECK = $(PUBLIC_DOCKER) -v /var/run/docker.sock:/var/run/docker.sock \
	--group-add $(or $(DOCKER_SOCK_GID),$(error could not read the Docker socket GID; is Docker reachable?)) \
	-e E2E_PUBLIC_HOST=$(PUBLIC_HOST) -e E2E_PUBLIC_NODE=$(PUBLIC_NAME) -e PUBLIC_IMAGES=$(PUBLIC_IMAGES) $(K8S_TOOLS_IMAGE)

# host.sh is the only user of these hashes and CI never runs it, so a version bumped without its hash is caught here.
K3S_TAG = $(word 2,$(subst :, ,$(firstword $(subst @, ,$(K3S_IMAGE)))))
K3S_RELEASE_URL = https://github.com/k3s-io/k3s/releases/download/$(subst -k3s,%2Bk3s,$(K3S_TAG))
K3S_INSTALL_URL = https://raw.githubusercontent.com/k3s-io/k3s/$(subst -k3s,%2Bk3s,$(K3S_TAG))/install.sh

.PHONY: public-pins-check public-up public-deploy public-e2e public-down public-diagnostics

public-pins-check: k8s-tools ## Check the k3s and Helm hashes in deploy/versions.mk against their upstream releases
	@docker run --rm --pull=never $(K8S_TOOLS_IMAGE) sh -c ' \
		set -eu; \
		fetch() { for attempt in 1 2 3 4 5; do wget -q -O /tmp/file "$$1" && return 0; sleep 5; done; echo "public-pins-check: could not download $$1" >&2; exit 1; }; \
		same() { [ "$$2" = "$$3" ] || { echo "public-pins-check: $$1 is $$3 in deploy/versions.mk, upstream has $$2" >&2; exit 1; }; }; \
		listed() { awk -v name="$$1" "\$$2 == name { print \$$1 }" /tmp/file; }; \
		fetch "$(K3S_RELEASE_URL)/sha256sum-arm64.txt"; same K3S_ARM64_SHA256 "$$(listed k3s-arm64)" $(K3S_ARM64_SHA256); \
		fetch "$(K3S_RELEASE_URL)/sha256sum-amd64.txt"; same K3S_AMD64_SHA256 "$$(listed k3s)" $(K3S_AMD64_SHA256); \
		fetch "$(K3S_INSTALL_URL)"; same K3S_INSTALL_SHA256 "$$(sha256sum /tmp/file | cut -d" " -f1)" $(K3S_INSTALL_SHA256); \
		fetch https://get.helm.sh/helm-$(HELM_VERSION)-linux-arm64.tar.gz.sha256sum; same HELM_ARM64_SHA256 "$$(cut -d" " -f1 /tmp/file)" $(HELM_ARM64_SHA256); \
		fetch https://get.helm.sh/helm-$(HELM_VERSION)-linux-amd64.tar.gz.sha256sum; same HELM_AMD64_SHA256 "$$(cut -d" " -f1 /tmp/file)" $(HELM_AMD64_SHA256); \
		echo "public-pins-check: ok"'

public-up: cache-dirs k8s-tools public-pins-check ## Start k3s in a container (2 CPUs, 8 GB) and install the public server's platform on it
	@mkdir -p $(PUBLIC_DIR) $(PUBLIC_REPORT_DIR)
	@docker network inspect $(PUBLIC_NAME) >/dev/null 2>&1 || docker network create $(PUBLIC_NAME) >/dev/null
	@if [ -z "$$(docker ps -aq --filter 'name=^$(PUBLIC_NAME)$$')" ]; then \
		cgroup=$$(docker info --format '{{.CgroupVersion}}'); \
		extra=; [ "$$cgroup" != 1 ] || extra=--kubelet-arg=fail-cgroupv1=false; \
		docker run -d --name $(PUBLIC_NAME) --hostname $(PUBLIC_NAME) --network $(PUBLIC_NAME) --privileged --cpus 2 --memory 8g --memory-swap 8g \
			--tmpfs /run --tmpfs /var/run -v $(CURDIR)/deploy/server/k3s-config.yaml:/etc/rancher/k3s/config.yaml:ro \
			-p 127.0.0.1:$(PUBLIC_HTTP_PORT):80 -p 127.0.0.1:$(PUBLIC_HTTPS_PORT):443 $(K3S_IMAGE) server --tls-san $(PUBLIC_NAME) $$extra >/dev/null; \
	else \
		docker start $(PUBLIC_NAME) >/dev/null; \
	fi
	@for attempt in $$(seq 90); do docker exec $(PUBLIC_NAME) kubectl get --raw /readyz >/dev/null 2>&1 && exit 0; sleep 2; done; \
		echo "k3s did not become ready; see docker logs $(PUBLIC_NAME)" >&2; exit 1
	@( umask 077; docker exec $(PUBLIC_NAME) cat /etc/rancher/k3s/k3s.yaml | sed 's/127\.0\.0\.1/$(PUBLIC_NAME)/' > $(PUBLIC_DIR)/kubeconfig )
	$(PUBLIC_RUN) sh deploy/server/platform.sh --local

# local: the committed overlay through a wrapper under build/ that swaps in the images built here. published: the committed overlay, pulled from GHCR.
public-deploy: $(if $(filter local,$(PUBLIC_IMAGES)),build) cache-dirs k8s-tools ## Apply overlays/public to the k3s proof; PUBLIC_IMAGES=local (default, the :dev images) or published
	@case '$(PUBLIC_IMAGES)' in local|published) ;; *) echo "PUBLIC_IMAGES must be local or published" >&2; exit 1;; esac
	@mkdir -p $(PUBLIC_REPORT_DIR)
ifeq ($(PUBLIC_IMAGES),local)
	docker save $(API_IMAGE) $(WEB_IMAGE) $(KEYCLOAK_DEV_IMAGE) | docker exec -i $(PUBLIC_NAME) ctr -n k8s.io images import -
	@mkdir -p $(PUBLIC_WRAPPER_DIR)
	@{ printf 'resources:\n  - ../../deploy/k8s/overlays/public\nimages:\n'; \
		for image in api:$(API_IMAGE) web:$(WEB_IMAGE) keycloak:$(KEYCLOAK_DEV_IMAGE); do \
			dev=$${image#*:}; printf '  - name: $(PROD_GHCR_REPO)/%s\n    newName: %s\n    newTag: %s\n' "$${image%%:*}" "$${dev%:*}" "$${dev##*:}"; \
		done; } > $(PUBLIC_WRAPPER_DIR)/kustomization.yaml
	@# The image IDs in the pod templates roll a rebuilt :dev image exactly once, as make deploy does.
	$(PUBLIC_DOCKER) -e API_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(API_IMAGE)) -e WEB_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(WEB_IMAGE)) \
		-e KEYCLOAK_IMAGE_ID=$$(docker image inspect -f '{{.Id}}' $(KEYCLOAK_DEV_IMAGE)) $(K8S_TOOLS_IMAGE) sh -c ' \
		set -eo pipefail; kubectl kustomize $(PUBLIC_WRAPPER_DIR) \
			| sed -e "s/api-image-id-placeholder/$$API_IMAGE_ID/" -e "s/web-image-id-placeholder/$$WEB_IMAGE_ID/" -e "s/keycloak-image-id-placeholder/$$KEYCLOAK_IMAGE_ID/" \
			| kubectl apply --server-side --field-manager=shop-deploy -f -'
else
	$(PUBLIC_RUN) sh -c 'set -eo pipefail; kubectl kustomize deploy/k8s/overlays/public | kubectl apply --server-side --field-manager=shop-deploy -f -'
endif
	@$(PUBLIC_KUBECTL) wait --for=condition=Ready cluster.postgresql.cnpg.io/shop-db cluster.postgresql.cnpg.io/keycloak-db -n shop --timeout=600s \
		&& for deployment in valkey mailpit keycloak api web; do $(PUBLIC_KUBECTL) -n shop rollout status deploy/$$deployment --timeout=900s || exit 1; done \
		&& $(PUBLIC_KUBECTL) -n shop wait --for=condition=Programmed gateway/shop gateway/shop-admin --timeout=300s \
		&& $(PUBLIC_KUBECTL) -n shop wait --for=condition=Ready certificate/shop --timeout=300s \
		&& $(PUBLIC_RUN) sh deploy/server/seed-stock.sh \
		|| { $(MAKE) --no-print-directory public-diagnostics; exit 1; }
	@echo "https://$(PUBLIC_HOST) on 127.0.0.1:$(PUBLIC_HTTPS_PORT) (self-signed; map the name to 127.0.0.1)"

# $(1) is the Playwright project, $(2) the network it runs in. SHOP_OWNER_PASSWORD and E2E_TUNNEL come from the environment.
PUBLIC_PLAYWRIGHT = docker run --rm --init --shm-size 1g --network $(2) --user $(HOST_UID):$(HOST_GID) -e HOME=/cache/home -e CI=true -e GITHUB_ACTIONS \
	-e E2E_PUBLIC_HOST=$(PUBLIC_HOST) -e E2E_PUBLIC_NODE=$(PUBLIC_NAME) -e E2E_REPORT_DIR=/reports/$(1) -e SHOP_OWNER_PASSWORD -e E2E_TUNNEL \
	-e NODE_EXTRA_CA_CERTS=/reports/shop-tls.crt \
	-v $(CURDIR)/tests/e2e:/e2e:ro -v $(CACHE_DIR)/home:/cache/home -v $(CURDIR)/$(PUBLIC_REPORT_DIR):/reports -w /e2e \
	$(PLAYWRIGHT_IMAGE) ./node_modules/.bin/playwright test -c public/playwright.config.ts --project=$(1) $(if $(E2E_ARGS),--pass-with-no-tests) $(E2E_ARGS)

# The private project runs in the node's own network, where sshd would connect from, on the addresses admin-tunnel.sh prints.
public-e2e: e2e-deps k8s-tools cache-dirs ## Playwright and shell checks of the k3s proof (run make public-up public-deploy first, with the same PUBLIC_IMAGES)
	rm -rf $(PUBLIC_REPORT_DIR)
	mkdir -p $(PUBLIC_REPORT_DIR)
	@# The proof's certificate is self-signed: Node trusts it on top of its built-in roots, so the raw client keeps validating.
	@$(PUBLIC_KUBECTL) -n shop get secret shop-tls -o 'go-template={{index .data "tls.crt" | base64decode}}' > $(PUBLIC_REPORT_DIR)/shop-tls.crt
	@# The server's firewall rules, with the API port left open for the tool containers (A4).
	docker exec -i -e SHOP_FIREWALL_EXTRA_TCP_PORTS=6443 $(PUBLIC_NAME) sh < deploy/server/host-firewall.sh
	@status=0; \
	E2E_TUNNEL=$$($(PUBLIC_RUN) sh deploy/server/admin-tunnel.sh owner@server) || exit 1; export E2E_TUNNEL; echo "$$E2E_TUNNEL"; \
	$(call PUBLIC_PLAYWRIGHT,public,$(PUBLIC_NAME)) || status=1; \
	SHOP_OWNER_PASSWORD=$$($(PUBLIC_KUBECTL) -n shop get secret keycloak-owner -o 'go-template={{.data.SHOP_OWNER_PASSWORD | base64decode}}'); export SHOP_OWNER_PASSWORD; \
	$(call PUBLIC_PLAYWRIGHT,private,container:$(PUBLIC_NAME)) || status=1; \
	for check in $(wildcard tests/e2e/public/*.sh); do \
		name=$$(basename $$check .sh); echo "== $$name"; \
		{ $(PUBLIC_CHECK) sh $$check 2>&1 | tee $(PUBLIC_REPORT_DIR)/$$name.log; } || status=1; \
	done; \
	if [ $$status -ne 0 ]; then $(MAKE) --no-print-directory public-diagnostics; fi; \
	exit $$status

public-diagnostics: cache-dirs ## Write the k3s proof's state and logs to build/reports/public-e2e
	@mkdir -p $(PUBLIC_REPORT_DIR)/diagnostics
	@$(PUBLIC_RUN) sh deploy/k8s-tools/diagnostics.sh || true
	@$(PUBLIC_RUN) sh -c 'for namespace in cert-manager argocd; do for pod in $$(kubectl get pods -n $$namespace -o name); do \
		kubectl logs -n $$namespace $$pod --all-containers --prefix --tail=2000 > /reports/diagnostics/logs/$$namespace-$${pod#pod/}.log 2>&1; done; done' || true
	@docker logs $(PUBLIC_NAME) > $(PUBLIC_REPORT_DIR)/diagnostics/k3s.log 2>&1 || true

public-down: ## Remove the k3s proof: its containers, their volumes, the network and the kubeconfig
	@docker rm -f -v $(PUBLIC_NAME) >/dev/null 2>&1 || true
	@docker network rm $(PUBLIC_NAME) >/dev/null 2>&1 || true
	rm -f $(PUBLIC_DIR)/kubeconfig $(PUBLIC_WRAPPER_DIR)/kustomization.yaml
