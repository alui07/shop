# E12: the pods of a kubectl get pods -A -o json List whose containers do not run by digest.
# Only what the repo installs must run by digest: Calico and metrics-server in kube-system, all of envoy-gateway-system and cnpg-system,
# and in shop the CNPG instances, Valkey and Mailpit. kind's own control-plane pods and the shop :dev images are out of scope.
# Prints one line per container and init container of those pods whose image is not name@sha256:<64 hex>.
# Run with jq -r -f by make cluster-pins-check.
.items[] | .metadata as $meta
| select(($meta.namespace == "kube-system" and ($meta.name | test("^(calico-|metrics-server)")))
    or $meta.namespace == "envoy-gateway-system" or $meta.namespace == "cnpg-system"
    or ($meta.namespace == "shop" and ($meta.name | test("^(shop-db|keycloak-db|valkey|mailpit)-"))))
| ((.spec.initContainers // []) + .spec.containers)[]
| select(.image | test("@sha256:[0-9a-f]{64}$") | not)
| "\($meta.namespace)/\($meta.name) \(.name) runs \(.image)"
