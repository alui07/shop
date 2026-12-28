#!/bin/sh
# The only way in from outside the cluster is ports 80 and 443 of the public Envoy: no other NodePort, LoadBalancer or externalIPs.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u

services=$(kubectl get services -A -o json) || { echo "FAIL could not list Services"; exit 1; }
problems=$(printf '%s' "$services" | jq -r '
  def public_envoy:
    .metadata.namespace == "envoy-gateway-system"
    and .metadata.labels["gateway.envoyproxy.io/owning-gateway-name"] == "shop"
    and .metadata.labels["gateway.envoyproxy.io/owning-gateway-namespace"] == "shop";
  def exposed:
    .spec.type == "NodePort" or .spec.type == "LoadBalancer" or ((.spec.externalIPs // []) | length > 0)
    or any(.spec.ports[]?; .nodePort != null);
  [.items[] | select(exposed)] as $exposed
  | ([$exposed[] | select(public_envoy)] | length) as $public
  | (if $public == 1 then empty else "expected one exposed public Envoy Service, found \($public)" end),
    ($exposed[] | "\(.metadata.namespace)/\(.metadata.name)" as $name
      | if public_envoy | not then "\($name) is exposed (type \(.spec.type))"
        else
          (if .spec.type == "NodePort" then empty else "\($name) has type \(.spec.type)" end),
          (if ((.spec.externalIPs // []) | length) == 0 then empty else "\($name) has externalIPs" end),
          (if .spec.externalTrafficPolicy == "Local" then empty else "\($name) lacks externalTrafficPolicy Local" end),
          (([.spec.ports[] | .nodePort] | sort) as $ports
            | if $ports == [80, 443] then empty else "\($name) has NodePorts \($ports)" end)
        end)
') || { echo "FAIL could not read the Services"; exit 1; }
if [ -n "$problems" ]; then
  printf 'FAIL %s\n' "$problems"
  exit 1
fi
echo "ok: only ports 80 and 443 of the public Envoy are exposed"
