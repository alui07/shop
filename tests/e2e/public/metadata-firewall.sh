#!/bin/sh
# A4: a pod reaches nothing in 169.254.0.0/16 but UDP and TCP 53 on 169.254.169.254, with and without a NetworkPolicy.
# A39: on the node itself a pod reaches only the API server's port; the kubelet's port answers once the rules' jumps are removed.
# The addresses are stand-ins held by a peer of the node, and every one answers once the rule's jump is removed, so a
# missing listener cannot pass as blocked. Ends with the rules of deploy/server/host-firewall.sh loaded.
# Needs the Docker CLI and socket and kubectl, from the repo root.
set -u

node=${E2E_PUBLIC_NODE:-shop-public}
peer=$node-metadata
peer_image=shop/k8s-tools:dev
namespace=firewall-probe
resolver=169.254.169.254
other=169.254.0.2
# protocol address port, and what the rules leave of it
targets="tcp $resolver 53 open
udp $resolver 53 open
tcp $resolver 80 blocked
udp $resolver 80 blocked
tcp $other 53 blocked
udp $other 53 blocked
tcp $other 3260 blocked"
failures=0

fail() {
  echo "FAIL $1"
  exit 1
}

# The extra port is the one public-e2e opens for the tool containers.
load_rules() {
  docker exec -i -e SHOP_FIREWALL_EXTRA_TCP_PORTS=6443 "$node" sh <deploy/server/host-firewall.sh
}

cleanup() {
  load_rules || echo "FAIL could not reload the firewall rules on $node"
  for address in $resolver $other; do
    docker exec "$node" ip route del "$address/32" >/dev/null 2>&1
  done
  docker rm -f "$peer" >/dev/null 2>&1
  kubectl delete namespace $namespace --wait=false --ignore-not-found >/dev/null 2>&1
}
trap cleanup EXIT
trap 'exit 130' INT TERM

start_stand_ins() {
  docker rm -f "$peer" >/dev/null 2>&1
  docker run -d --pull=never --name "$peer" --network "$node" --user 0 --cap-add NET_ADMIN -e TARGETS="$targets" \
    "$peer_image" sh -c '
      for address in $(echo "$TARGETS" | cut -d" " -f2 | sort -u); do ip addr add "$address/32" dev eth0; done
      echo "$TARGETS" | {
        while read -r protocol address port _; do
          if [ "$protocol" = tcp ]; then
            nc -lk -s "$address" -p "$port" -e /bin/echo ok &
          else
            (while :; do nc -u -l -s "$address" -p "$port" -e /bin/echo ok; done) &
          fi
        done
        wait
      }' >/dev/null || fail "could not start the stand-in listeners"
  peer_address=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$node\").IPAddress}}" "$peer")
  [ -n "$peer_address" ] || fail "the stand-in container has no address on $node"
  for address in $resolver $other; do
    docker exec "$node" ip route replace "$address/32" via "$peer_address" || fail "could not route $address to the stand-in"
  done
}

start_probe_pods() {
  image=$(kubectl get deploy valkey -n shop -o jsonpath='{.spec.template.spec.containers[0].image}') || fail "could not read the probe image"
  [ -n "$image" ] || fail "deployment valkey has no image"
  kubectl delete namespace $namespace --ignore-not-found >/dev/null || fail "could not delete an old $namespace"
  {
    cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: $namespace
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/enforce-version: v1.36
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-all-egress
  namespace: $namespace
spec:
  podSelector:
    matchLabels:
      shop.dev/firewall-probe: policy
  policyTypes: [Egress]
  egress:
    - {}
YAML
    for pod in plain policy; do
      cat <<YAML
---
apiVersion: v1
kind: Pod
metadata:
  name: $pod
  namespace: $namespace
  labels:
    shop.dev/netpol-probe: 'true'
    shop.dev/firewall-probe: $pod
spec:
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 1
  securityContext:
    runAsNonRoot: true
    runAsUser: 999
    runAsGroup: 999
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: probe
      image: $image
      command: ['sleep', '600']
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: [ALL]
      resources:
        requests: {cpu: 10m, memory: 16Mi}
        limits: {cpu: 100m, memory: 64Mi}
YAML
    done
  } | kubectl apply -f - >/dev/null || fail "could not create the probe pods"
  kubectl wait --for=condition=Ready pod --all -n $namespace --timeout=90s >/dev/null || fail "the probe pods are not ready"
}

# Sets `state` to open or blocked. A probe that did not run at all is an error, not a block.
probe() {
  pod=$1 protocol=$2 address=$3 port=$4
  if [ "$protocol" = tcp ]; then
    command="nc -w 3 $address $port </dev/null"
  else
    command="echo ping | timeout 4 nc -u -w 3 $address $port"
  fi
  answer=$(kubectl exec -n $namespace "$pod" -- sh -c "exec 2>/dev/null; reply=\$($command); echo \"probe:\$reply\"") \
    || fail "could not run a probe in pod $pod"
  case $answer in
    probe:ok) state=open ;;
    probe:) state=blocked ;;
    *) fail "unexpected probe output from pod $pod: $answer" ;;
  esac
}

# $1 is the phase: `control` expects every target to answer, `rules` expects what the target list says.
check_targets() {
  phase=$1
  for pod in plain policy; do
    while read -r protocol address port expected <&3; do
      [ "$phase" = rules ] || expected=open
      attempt=1
      probe "$pod" "$protocol" "$address" "$port"
      while [ "$expected" = open ] && [ "$state" != open ] && [ "$attempt" -lt 5 ]; do
        sleep 1
        attempt=$((attempt + 1))
        probe "$pod" "$protocol" "$address" "$port"
      done
      label="$phase: pod $pod, $protocol $address:$port $state"
      if [ "$state" = "$expected" ]; then
        echo "PASS $label"
      else
        echo "FAIL $label, expected $expected"
        failures=$((failures + 1))
      fi
    done 3<<TARGETS
$targets
TARGETS
  done
}

# $1 is the phase, $2 what the kubelet's port must be in it. The API server's port is open in both.
check_node_ports() {
  for pod in plain policy; do
    for target in "6443 open" "10250 $2"; do
      port=${target% *} expected=${target#* }
      answer=$(kubectl exec -n $namespace "$pod" -- sh -c "if nc -z -w 3 $node_address $port 2>/dev/null; then echo open; else echo blocked; fi") \
        || fail "could not run a probe in pod $pod"
      if [ "$answer" = "$expected" ]; then
        echo "PASS $1: pod $pod, node port $port $answer"
      else
        echo "FAIL $1: pod $pod, node port $port $answer, expected $expected"
        failures=$((failures + 1))
      fi
    done
  done
}

start_stand_ins
start_probe_pods
node_address=$(kubectl get nodes -o 'jsonpath={.items[0].status.addresses[?(@.type=="InternalIP")].address}')
[ -n "$node_address" ] || fail "the node has no internal address"

# Loaded first so that the check also runs on its own; then only the jumps are taken out.
load_rules || fail "could not load host-firewall.sh"
docker exec "$node" iptables -w -t raw -D PREROUTING -s 10.244.0.0/16 -d 169.254.0.0/16 -j SHOP-METADATA \
  || fail "the jump host-firewall.sh adds to raw PREROUTING is not there"
docker exec "$node" iptables -w -t mangle -D INPUT -s 10.244.0.0/16 -j SHOP-PODS || fail "the jump host-firewall.sh adds to mangle INPUT is not there"
docker exec "$node" iptables -w -D INPUT -j SHOP-INPUT || fail "the jump host-firewall.sh adds to filter INPUT is not there"
check_targets control
check_node_ports control open
[ "$failures" -eq 0 ] || fail "a stand-in does not answer without the rules, so nothing below would be proved"

load_rules || fail "could not load host-firewall.sh"
check_targets rules
check_node_ports rules blocked
# No IPv6 client exists here, so this proves only that the reject is loaded first in INPUT.
if docker exec "$node" ip6tables -w -S INPUT >/dev/null 2>&1; then
  if [ "$(docker exec "$node" ip6tables -w -S INPUT 1)" = '-A INPUT -j SHOP-INPUT' ] \
    && docker exec "$node" ip6tables -w -S SHOP-INPUT | tail -n 1 | grep -q -- '-j REJECT'; then
    echo "PASS rules: inbound IPv6 ends in a reject"
  else
    echo "FAIL rules: the IPv6 reject is not loaded first in INPUT"
    failures=$((failures + 1))
  fi
else
  echo "SKIP ip6tables does not work in $node"
fi

[ "$failures" -eq 0 ] || fail "$failures firewall checks failed"
echo "ok: the firewall rules leave pods only port 53 on $resolver and port 6443 on the node"
