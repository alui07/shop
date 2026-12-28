#!/bin/sh
# Everything on the cluster that Argo CD does not manage. Needs kubectl, helm and git on PATH and KUBECONFIG; on the server: sudo sh deploy/server/platform.sh ...
#   --local                      the local proof: self-signed certificate, any checkout
#   --issuer staging|production  the server: a Let's Encrypt certificate, a published checkout
#   --application                the server, last step: let Argo CD deploy overlays/public from main
#   --check                      compare what runs with this checkout; change nothing but one short-lived probe connection
# Safe to run again: a release is upgraded only when its inputs changed, an interrupted one is recovered, and a Secret is only ever created.
set -eu

die() { echo "platform.sh: $1" >&2; exit 1; }
usage() { die "usage: platform.sh --local | --issuer staging|production | --application | --check"; }

mode=${1:-}
issuer=
case $mode in
--local | --application | --check) [ $# -eq 1 ] || usage ;;
--issuer)
	[ $# -eq 2 ] || usage
	case $2 in staging | production) issuer=$2 ;; *) usage ;; esac
	;;
*) usage ;;
esac
[ "$mode" != --local ] || issuer=selfsigned

cd -- "$(dirname -- "$0")/../.."
[ -n "${KUBECONFIG:-}" ] || [ ! -r /etc/rancher/k3s/k3s.yaml ] || export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
# The server runs this as root on a clone that another user owns.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="$PWD"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# versions.mk is make code; it is read as data here and never evaluated.
pin() {
	value=$(sed -n "s/^$1 := //p" deploy/versions.mk)
	case $value in '' | *[!A-Za-z0-9._:/@+-]*) die "no usable pin $1 in deploy/versions.mk" ;; esac
	printf '%s\n' "$value"
}
apply() { kubectl apply --server-side --field-manager=shop-deploy "$@"; }
# The record of what this script applied, in the cluster.
recorded() { kubectl -n kube-system get configmap shop-platform --ignore-not-found -o "jsonpath={.data.$1}"; }
record() {
	[ -n "$(kubectl -n kube-system get configmap shop-platform --ignore-not-found -o name)" ] || kubectl -n kube-system create configmap shop-platform >/dev/null
	kubectl -n kube-system patch configmap shop-platform --type merge -p "{\"data\":{\"$1\":\"$2\"}}" >/dev/null
}
inputs_hash() {
	cat deploy/server/* deploy/gitops/* deploy/kind/envoy-gateway-values.yaml deploy/kind/cnpg-values.yaml deploy/kind/gatewayclass.yaml \
		deploy/k8s/base/namespace.yaml deploy/k8s/components/public/envoy-proxy.yaml | sha256sum | cut -d' ' -f1
}
hostname() { kubectl patch --local -f deploy/server/certificate.yaml --type merge -p '{}' -o 'jsonpath={.spec.dnsNames[0]}'; }
refuse_placeholder_host() {
	host=$(hostname) || die "could not read the hostname from deploy/server/certificate.yaml"
	case $host in
	'') die "deploy/server/certificate.yaml names no hostname" ;;
	example.com | *.example.com) die "the hostname is still a reserved example.com name; only --local accepts it" ;;
	esac
}
require_published_checkout() {
	dirty=$(git status --porcelain) || die "git status failed"
	[ -z "$dirty" ] || die "the checkout has uncommitted changes"
	git merge-base --is-ancestor HEAD origin/main || die "HEAD is not on origin/main (git fetch, then check out main)"
}

# $1 release, $2 namespace, $3 chart as helm list shows it, then the helm upgrade arguments (chart reference, values, --set).
release() {
	name=$1 namespace=$2 chart=$3
	shift 3
	# A killed Helm leaves its revision pending and refuses every later one. Only that record is deleted: uninstalling would
	# delete the chart's CRDs, and with them the databases.
	pending=$(kubectl -n "$namespace" get secrets -l "owner=helm,name=$name,status in (pending-install,pending-upgrade,pending-rollback)" -o name) ||
		die "could not look for an interrupted $name release"
	if [ -n "$pending" ]; then
		echo "$name: an earlier run was interrupted; dropping its pending revision and upgrading again"
		# shellcheck disable=SC2086
		kubectl -n "$namespace" delete $pending >/dev/null
	fi
	values=
	previous=
	for argument in "$@"; do
		[ "$previous" != -f ] || values="$values $argument"
		previous=$argument
	done
	# shellcheck disable=SC2086
	stamp=$({ printf '%s\n' "$chart" "$@" | sed "s|^$work/||"; cat $values; } | sha256sum | cut -d' ' -f1)
	if [ -z "$pending" ] && [ "$(recorded "release_$name")" = "$stamp" ] && helm list -n "$namespace" --deployed --filter "^$name\$" --no-headers | grep -qw -- "$chart"; then
		echo "$name: $chart already deployed with unchanged values"
		return
	fi
	helm upgrade --install "$name" "$@" -n "$namespace" --create-namespace --wait --timeout 10m
	record "release_$name" "$stamp"
}

# Downloads a chart and refuses it unless it has the pinned sha256. $1 name, $2 version, $3 sha256, then the chart reference for helm pull; prints the file.
chart_file() {
	file=$work/$1-$2.tgz version=$2 sha256=$3
	shift 3
	helm pull "$@" --version "$version" -d "$work" >/dev/null 2>&1 || die "could not download ${file##*/}"
	echo "$sha256  $file" | sha256sum -c - >/dev/null || die "${file##*/} does not match its pinned sha256; nothing installed from it"
	printf '%s\n' "$file"
}

restricted_namespace() {
	{
		printf 'apiVersion: v1\nkind: Namespace\nmetadata:\n  name: %s\n  labels:\n' "$1"
		for level in enforce audit warn; do
			printf '    pod-security.kubernetes.io/%s: restricted\n    pod-security.kubernetes.io/%s-version: v1.36\n' "$level" "$level"
		done
	} | apply -f - >/dev/null
}

# Created only when missing. The value goes to kubectl on stdin, so it is in no argument list, file or log.
ensure_secret() {
	found=$(kubectl -n shop get secret "$1" --ignore-not-found -o name) || die "could not look up Secret $1"
	[ -z "$found" ] || return 0
	value=$(head -c 96 /dev/urandom | base64 | tr -dc A-Za-z0-9 | cut -c1-40)
	[ ${#value} -ge 32 ] || die "could not generate a value for Secret $1"
	if ! error=$(printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\n  namespace: shop\ntype: Opaque\nstringData:\n  %s: %s\n' "$1" "$2" "$value" |
		kubectl create -f - 2>&1 >/dev/null); then
		case $error in *AlreadyExists*) ;; *) die "could not create Secret $1" ;; esac
	fi
	value=
	echo "secret $1: created"
}

# cert-manager keys its ACME client on the Issuer, so an order made right after a switch could still go to the old server.
await_acme_account() {
	server=$(kubectl patch --local -f "deploy/server/issuer-$issuer.yaml" --type merge -p '{}' -o 'jsonpath={.spec.acme.server}') ||
		die "could not read the ACME server of issuer-$issuer.yaml"
	[ -n "$server" ] || return 0
	authority=${server#https://}
	authority=${authority%%/*}
	attempt=0
	until case $(kubectl -n shop get issuer shop -o 'jsonpath={.status.acme.uri}') in "https://$authority/"*) true ;; *) false ;; esac; do
		attempt=$((attempt + 1))
		[ $attempt -lt 60 ] || die "the Issuer has no account at $authority after 5 minutes; run this again"
		sleep 5
	done
	kubectl -n shop wait --for=condition=Ready issuer/shop --timeout=300s
}

wait_for_cluster() {
	attempt=0
	until kubectl get nodes -o name 2>/dev/null | grep -q . && kubectl -n kube-system get deploy coredns >/dev/null 2>&1; do
		attempt=$((attempt + 1))
		[ $attempt -lt 90 ] || die "the cluster has no node or no CoreDNS after 3 minutes"
		sleep 2
	done
	kubectl wait --for=condition=Ready node --all --timeout=300s
	kubectl -n kube-system rollout status deploy/coredns --timeout=300s
}

install_platform() {
	# Two runs at once would take each other's pending release for an interrupted one.
	# /run is root's on the server; the local proof runs as an ordinary user.
	lock_dir=/run
	[ -w "$lock_dir" ] || lock_dir=/tmp
	exec 9>"$lock_dir/shop-platform.lock"
	flock -n 9 || die "another platform.sh is still running"
	wait_for_cluster
	previous_issuer=$(recorded issuer)
	if [ "$mode" = --local ]; then
		case $previous_issuer in staging | production) die "this cluster has a $previous_issuer certificate; --local is for the local proof" ;; esac
		commit=local
	else
		require_published_checkout
		refuse_placeholder_host
		commit=$(git rev-parse HEAD)
	fi

	apply -f deploy/k8s/base/namespace.yaml
	restricted_namespace cert-manager
	restricted_namespace argocd

	version=$(pin ENVOY_GATEWAY_CHART_VERSION)
	chart=$(chart_file gateway-helm "$version" "$(pin ENVOY_GATEWAY_CHART_SHA256)" oci://docker.io/envoyproxy/gateway-helm)
	release eg envoy-gateway-system "gateway-helm-$version" "$chart" \
		--set "global.images.envoyGateway.image=$(pin ENVOY_GATEWAY_IMAGE)" -f deploy/kind/envoy-gateway-values.yaml
	apply -f deploy/kind/gatewayclass.yaml
	kubectl wait --for=condition=Accepted gatewayclass/envoy-gateway --timeout=120s

	cnpg_image=$(pin CNPG_OPERATOR_IMAGE)
	version=$(pin CNPG_CHART_VERSION)
	chart=$(chart_file cloudnative-pg "$version" "$(pin CNPG_CHART_SHA256)" cloudnative-pg --repo https://cloudnative-pg.github.io/charts)
	release cnpg cnpg-system "cloudnative-pg-$version" "$chart" \
		--set "image.repository=${cnpg_image%%:*}" --set "image.tag=${cnpg_image#*:}" -f deploy/kind/cnpg-values.yaml

	version=$(pin CERT_MANAGER_CHART_VERSION)
	chart=$(chart_file cert-manager "$version" "$(pin CERT_MANAGER_CHART_SHA256)" cert-manager --repo https://charts.jetstack.io)
	set -- "$chart" -f deploy/server/cert-manager-values.yaml
	for component in CONTROLLER: WEBHOOK:webhook. CAINJECTOR:cainjector. ACMESOLVER:acmesolver. STARTUPAPICHECK:startupapicheck.; do
		image=$(pin "CERT_MANAGER_${component%%:*}_IMAGE")
		key=${component#*:}image
		tagged=${image#*:}
		set -- "$@" --set "$key.repository=${image%%:*}" --set "$key.tag=${tagged%@*}" --set "$key.digest=${tagged#*@}"
	done
	release cert-manager cert-manager "cert-manager-$version" "$@"

	ensure_secret shop-auth SHOP_AUTH_CLIENT_SECRET
	ensure_secret valkey-auth VALKEY_PASSWORD
	ensure_secret shop-payment SHOP_PAYMENT_WEBHOOK_SECRET
	ensure_secret keycloak-owner SHOP_OWNER_PASSWORD

	apply -f deploy/k8s/components/public/envoy-proxy.yaml -f deploy/server/envoy-proxy-admin.yaml -f deploy/server/network-policies-admin.yaml

	# cert-manager's webhook refuses requests for a moment after its pods are ready.
	attempt=0
	until apply -f "deploy/server/issuer-$issuer.yaml" -f deploy/server/certificate.yaml; do
		attempt=$((attempt + 1))
		[ $attempt -lt 30 ] || die "could not apply the issuer and certificate"
		sleep 5
	done
	# cert-manager keeps a certificate when only the issuer's settings change, so a switch drops it to have a new one issued.
	if [ -n "$previous_issuer" ] && [ "$previous_issuer" != "$issuer" ]; then
		await_acme_account
		kubectl -n shop delete secret shop-tls --ignore-not-found
	fi
	record issuer "$issuer"

	version=$(pin ARGOCD_CHART_VERSION)
	chart=$(chart_file argo-cd "$version" "$(pin ARGOCD_CHART_SHA256)" argo-cd --repo https://argoproj.github.io/argo-helm)
	argocd_image=$(pin ARGOCD_IMAGE)
	redis_image=$(pin ARGOCD_REDIS_IMAGE)
	release argocd argocd "argo-cd-$version" "$chart" -f deploy/gitops/argocd-values.yaml \
		--set "global.image.tag=${argocd_image#quay.io/argoproj/argocd:}" \
		--set "redis.image.repository=${redis_image%%:*}" --set "redis.image.tag=${redis_image#*:}"

	# server-from-gateway is left out: no route on the server leads to Argo CD.
	cp deploy/gitops/network-policies.yaml "$work/network-policies.yaml"
	cat >"$work/kustomization.yaml" <<'KUSTOMIZATION'
resources:
  - network-policies.yaml
patches:
  - patch: |-
      $patch: delete
      apiVersion: networking.k8s.io/v1
      kind: NetworkPolicy
      metadata:
        name: server-from-gateway
        namespace: argocd
KUSTOMIZATION
	kubectl kustomize "$work" | apply -f -
	apply -f deploy/gitops/project.yaml

	record commit "$commit"
	record inputs "$(inputs_hash)"
	echo "platform.sh: done (issuer $issuer, commit $commit)"
}

apply_application() {
	require_published_checkout
	refuse_placeholder_host
	case $(recorded issuer) in staging | production) ;; *) die "run platform.sh --issuer staging|production first" ;; esac
	kubectl patch --local -f deploy/gitops/application.yaml --type merge -p '{"spec":{"source":{"path":"deploy/k8s/overlays/public"}}}' -o yaml |
		apply -f -
}

failed=0
drift() {
	echo "DRIFT: $1" >&2
	failed=1
}
expect() { [ "$2" = "$3" ] || drift "$1 is '$2', the checkout pins '$3'"; }

check_releases_and_images() {
	image=$(pin K3S_IMAGE)
	tag=${image#*:}
	tag=${tag%@*}
	expect "k3s" "$(kubectl get nodes -o 'jsonpath={.items[0].status.nodeInfo.kubeletVersion}')" "${tag%-k3s*}+k3s${tag##*-k3s}"
	expect "helm" "$(helm version --template '{{.Version}}')" "$(pin HELM_VERSION)"
	for entry in "eg envoy-gateway-system gateway-helm-$(pin ENVOY_GATEWAY_CHART_VERSION)" "cnpg cnpg-system cloudnative-pg-$(pin CNPG_CHART_VERSION)" \
		"cert-manager cert-manager cert-manager-$(pin CERT_MANAGER_CHART_VERSION)" "argocd argocd argo-cd-$(pin ARGOCD_CHART_VERSION)"; do
		# shellcheck disable=SC2086
		set -- $entry
		helm list -n "$2" --deployed --filter "^$1\$" --no-headers | grep -qw -- "$3" || drift "release $1 is not chart $3"
	done
	for entry in "envoy-gateway-system ENVOY_GATEWAY_IMAGE" "cnpg-system CNPG_OPERATOR_IMAGE" "cert-manager CERT_MANAGER_CONTROLLER_IMAGE" \
		"cert-manager CERT_MANAGER_WEBHOOK_IMAGE" "cert-manager CERT_MANAGER_CAINJECTOR_IMAGE" "argocd ARGOCD_IMAGE" "argocd ARGOCD_REDIS_IMAGE"; do
		namespace=${entry% *}
		image=$(pin "${entry#* }")
		kubectl -n "$namespace" get pods -o 'jsonpath={range .items[*].spec.containers[*]}{.image}{"\n"}{end}' | grep -qxF -- "$image" ||
			drift "no container in $namespace runs $image"
	done
	for namespace in envoy-gateway-system cnpg-system cert-manager argocd; do
		tagged=$(kubectl -n "$namespace" get pods -o 'jsonpath={range .items[*].spec.containers[*]}{.image}{"\n"}{end}' | grep -v '@sha256:' || true)
		[ -z "$tagged" ] || drift "images in $namespace without a digest: $tagged"
	done
}

check_exposure() {
	public=$(kubectl -n envoy-gateway-system get service -l gateway.envoyproxy.io/owning-gateway-name=shop,gateway.envoyproxy.io/owning-gateway-namespace=shop \
		-o 'jsonpath={.items[*].metadata.name}')
	[ -n "$public" ] || drift "the public Gateway has no Service"
	exposed=$(kubectl get services -A -o go-template='{{range .items}}{{if or (eq .spec.type "NodePort") (eq .spec.type "LoadBalancer") .spec.externalIPs}}{{.metadata.namespace}}/{{.metadata.name}} {{.spec.type}}{{if .spec.externalIPs}} externalIPs{{end}}{{range .spec.ports}} {{.port}}:{{.nodePort}}{{end}}{{"\n"}}{{end}}{{end}}')
	allowed="envoy-gateway-system/$public NodePort"
	others=$(printf '%s\n' "$exposed" | grep -v -e '^$' -e "^$allowed 80:80 443:443\$" -e "^$allowed 443:443 80:80\$" || true)
	[ -z "$others" ] || drift "exposed beyond ports 80 and 443 of the public proxy: $others"
}

# One connection the policies allow (API to Valkey) and one they deny (API to web).
check_policies() {
	for deployment in api valkey web; do
		kubectl -n shop rollout status "deploy/$deployment" --timeout=10s >/dev/null 2>&1 || {
			drift "cannot probe the policies: deployment $deployment is not ready"
			return
		}
	done
	kubectl -n shop exec deploy/api -c api -- nc -z -w 5 valkey 6379 >/dev/null 2>&1 || drift "the API cannot reach Valkey"
	! kubectl -n shop exec deploy/api -c api -- nc -z -w 5 web 8080 >/dev/null 2>&1 || drift "the API can reach web: NetworkPolicies are not enforced"
}

case $mode in
--application) apply_application ;;
--check)
	check_releases_and_images
	[ "$(recorded inputs)" = "$(inputs_hash)" ] || drift "deploy/server, deploy/gitops or a values file changed since platform.sh last ran (commit $(recorded commit)); run it again"
	check_exposure
	check_policies
	[ $failed -eq 0 ] || exit 1
	echo "platform.sh: what runs matches the checkout (applied commit $(recorded commit))"
	;;
*) install_platform ;;
esac
