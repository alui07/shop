#!/bin/sh
# Prints the command that opens the owner's tunnel, to run on the owner's machine:
#   ssh -t <user>@<server> sudo sh shop/deploy/server/admin-tunnel.sh <user>@<server>
# 8443 shop and admin (https), 8089 Keycloak (https), 8080 Argo CD (http), 8025 Mailpit (http). SSH connects to the Services itself:
# kubectl port-forward ends on a single reset connection, and Envoy resets one whenever a browser closes it.
set -eu

[ $# -eq 1 ] || { echo "usage: admin-tunnel.sh <user>@<server>" >&2; exit 2; }
[ -n "${KUBECONFIG:-}" ] || export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

# $1 is the namespace, $2 what is looked for, the rest selects its one Service.
address() {
	namespace=$1 wanted=$2
	shift 2
	found=$(kubectl -n "$namespace" get service "$@" -o 'jsonpath={.items[*].spec.clusterIP}')
	case $found in
	*[!0-9.]* | '') echo "admin-tunnel.sh: no single address for $wanted" >&2; exit 1 ;;
	esac
	echo "$found"
}
gateway=$(address envoy-gateway-system 'the Gateway shop-admin' -l gateway.envoyproxy.io/owning-gateway-name=shop-admin,gateway.envoyproxy.io/owning-gateway-namespace=shop)
argocd=$(address argocd 'Argo CD' --field-selector metadata.name=argocd-server)
mailpit=$(address shop 'Mailpit' --field-selector metadata.name=mailpit)

echo "ssh -N -L 127.0.0.1:8443:$gateway:443 -L 127.0.0.1:8089:$gateway:8089 -L 127.0.0.1:8080:$argocd:80 -L 127.0.0.1:8025:$mailpit:8025 $1"
