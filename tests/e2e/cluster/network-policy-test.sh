#!/bin/sh
# Proves the NetworkPolicies enforce: 8 connections must work, 19 must be dropped in the shop namespace; 7 more must work and 13 more be dropped around the argocd namespace when it exists (M3); 7 more must work and 10 more be dropped around the obs namespace when it exists (R55).
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
# NETPOL_VARIANT=public is for the public overlay on k3s: a refused connection also counts as blocked, probes retry (a new pod
# has no policies, or is not yet in an allow list, for a moment), and a denied probe fails unless its target answered an allowed one.
set -u

variant=${NETPOL_VARIANT:-kind}
case $variant in
  kind | public) ;;
  *) echo "FAIL unknown NETPOL_VARIANT $variant"; exit 1 ;;
esac

probes=tests/e2e/cluster/network-policy-probes.yaml
failures=0
total=0
probes_argocd=tests/e2e/cluster/network-policy-probes-argocd.yaml
probes_obs=tests/e2e/cluster/network-policy-probes-obs.yaml
probes_public=tests/e2e/cluster/network-policy-probes-public.yaml
answered=' '
forward_pid=''
forward_log=''

cleanup() {
  stop_forward
  kubectl delete namespace netpol-probe --wait=false --ignore-not-found >/dev/null 2>&1
  kubectl delete pod -n shop -l shop.dev/netpol-probe=true --wait=false --ignore-not-found >/dev/null 2>&1
  kubectl delete pod -n argocd -l shop.dev/netpol-probe=true --wait=false --ignore-not-found >/dev/null 2>&1
  kubectl delete pod -n obs -l shop.dev/netpol-probe=true --wait=false --ignore-not-found >/dev/null 2>&1
  kubectl delete pod -n envoy-gateway-system -l shop.dev/netpol-probe=true --wait=false --ignore-not-found >/dev/null 2>&1
}
stop_forward() {
  [ -z "$forward_pid" ] || kill "$forward_pid" 2>/dev/null
  [ -z "$forward_log" ] || rm -f "$forward_log"
  forward_pid=''
  forward_log=''
}
trap cleanup EXIT
trap 'exit 130' INT TERM

report() {
  verdict=$1 label=$2 detail=$3
  total=$((total + 1))
  echo "$verdict $label ($detail)"
  [ "$verdict" = PASS ] || failures=$((failures + 1))
}

# Calico drops packets, so a blocked connection hangs until `timeout` kills it (exit 124).
# Any other failure (refused, no route, exec error) is not proof of a policy and fails the check.
check() {
  expectation=$1 namespace=$2 pod=$3 host=$4 port=$5
  label="$expectation $pod -> $host:$port"
  # Pod addresses (public variant) have no name to resolve.
  case $host in
    *[!0-9.]*)
      if ! kubectl exec -n "$namespace" "$pod" -- getent hosts "$host" >/dev/null 2>&1; then
        report FAIL "$label" "name does not resolve"
        return
      fi
      ;;
  esac
  if [ "$variant" = public ]; then
    check_with_retries
    return
  fi
  kubectl exec -n "$namespace" "$pod" -- timeout 5 bash -c "exec 3<>/dev/tcp/$host/$port" >/dev/null 2>&1
  code=$?
  if [ "$expectation" = allow ]; then
    if [ "$code" -eq 0 ]; then report PASS "$label" "exit 0"; else report FAIL "$label" "exit $code"; fi
  else
    if [ "$code" -eq 124 ]; then report PASS "$label" "timed out"; else report FAIL "$label" "exit $code, expected 124"; fi
  fi
}

target_key() {
  name=${1%.shop}
  echo "${name%.argocd}:$2"
}

check_with_retries() {
  key=$(target_key "$host" "$port")
  if [ "$expectation" = deny ]; then
    case $answered in
      *" $key "*) ;;
      *) report FAIL "$label" "no allowed probe reached $key, so a dead target could pass as blocked"; return ;;
    esac
  fi
  attempt=0
  while :; do
    error=$(kubectl exec -n "$namespace" "$pod" -- timeout 5 bash -c "exec 3<>/dev/tcp/$host/$port" 2>&1 >/dev/null)
    code=$?
    if [ "$expectation" = allow ] && [ "$code" -eq 0 ]; then
      answered="$answered$key "
      report PASS "$label" "exit 0"
      return
    fi
    if [ "$expectation" = deny ]; then
      if [ "$code" -eq 124 ]; then report PASS "$label" "timed out"; return; fi
      case $code:$error in
        1:*'Connection refused'*) report PASS "$label" "refused"; return ;;
      esac
    fi
    attempt=$((attempt + 1))
    [ "$attempt" -lt 5 ] || break
    sleep 1
  done
  report FAIL "$label" "exit $code after $attempt attempts"
}

# No pod may reach some targets, so their allowed probe is a port-forward, which connects from inside the target pod's network.
check_listening() {
  namespace=$1 resource=$2 host=$3 port=$4
  label="listening $resource -> $port"
  forward_log=$(mktemp) || exit 1
  kubectl port-forward -n "$namespace" "$resource" ":$port" >"$forward_log" 2>&1 &
  forward_pid=$!
  local_port=''
  attempt=0
  while [ -z "$local_port" ] && [ "$attempt" -lt 10 ]; do
    sleep 1
    attempt=$((attempt + 1))
    local_port=$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$forward_log")
  done
  if [ -n "$local_port" ]; then
    # The open connection makes kubectl connect to the pod; a closed port is logged while it is held.
    sleep 2 | nc 127.0.0.1 "$local_port" >/dev/null 2>&1
    sleep 1
  fi
  if grep -q '^Handling connection' "$forward_log" && ! grep -Eq 'connection refused|failed to connect|lost connection' "$forward_log"; then
    answered="$answered$(target_key "$host" "$port") "
    report PASS "$label" "answered"
  else
    report FAIL "$label" "no answer"
  fi
  stop_forward
}

image=$(kubectl get cluster.postgresql.cnpg.io shop-db -n shop -o jsonpath='{.spec.imageName}')
if [ -z "$image" ]; then
  echo "FAIL could not read the Postgres image from cluster shop-db"
  exit 1
fi

kubectl delete namespace netpol-probe --ignore-not-found >/dev/null || exit 1
kubectl delete pod -n shop -l shop.dev/netpol-probe=true --ignore-not-found >/dev/null || exit 1
sed "s#PROBE_IMAGE#$image#" "$probes" | kubectl apply -f - || exit 1
kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n shop --timeout=90s || exit 1
kubectl wait --for=condition=Ready pod/netpol-probe-outside -n netpol-probe --timeout=90s || exit 1

check allow shop netpol-probe-api shop-db-rw 5432
check allow shop netpol-probe-api valkey 6379
check allow shop netpol-probe-api keycloak 8080
check allow shop netpol-probe-keycloak api 8080
check allow shop netpol-probe-keycloak keycloak-db-rw 5432
check allow shop netpol-probe-api mailpit 1025
check allow shop netpol-probe-keycloak mailpit 1025
check allow netpol-probe netpol-probe-outside kube-dns.kube-system 53

if [ "$variant" = public ]; then
  kubectl get namespace argocd >/dev/null || exit 1
  kubectl delete pod -n envoy-gateway-system -l shop.dev/netpol-probe=true --ignore-not-found >/dev/null || exit 1
  sed "s#PROBE_IMAGE#$image#" "$probes_argocd" | kubectl apply -f - || exit 1
  sed "s#PROBE_IMAGE#$image#" "$probes_public" | kubectl apply -f - || exit 1
  kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n envoy-gateway-system --timeout=90s || exit 1
  admin_envoy=$(kubectl get service -n envoy-gateway-system \
    -l gateway.envoyproxy.io/owning-gateway-name=shop-admin,gateway.envoyproxy.io/owning-gateway-namespace=shop \
    -o jsonpath='{.items[0].metadata.name}') || exit 1
  keycloak_pod_ip=$(kubectl get pod -n shop -l app.kubernetes.io/name=keycloak,app.kubernetes.io/part-of=shop \
    -o jsonpath='{.items[0].status.podIP}') || exit 1
  if [ -z "$admin_envoy" ] || [ -z "$keycloak_pod_ip" ]; then
    echo "FAIL could not find the shop-admin Envoy Service or the Keycloak pod"
    exit 1
  fi

  check allow envoy-gateway-system netpol-probe-envoy web.shop 8080
  check allow envoy-gateway-system netpol-probe-envoy api.shop 8080
  check allow envoy-gateway-system netpol-probe-envoy-admin web.shop 8080
  check allow envoy-gateway-system netpol-probe-envoy-admin api.shop 8080
  check allow envoy-gateway-system netpol-probe-envoy-admin keycloak.shop 8080
  check_listening shop service/mailpit mailpit 8025
  check_listening shop deployment/keycloak "$keycloak_pod_ip" 9000
  check_listening argocd service/argocd-server argocd-server 80
  check_listening envoy-gateway-system "service/$admin_envoy" "$admin_envoy.envoy-gateway-system" 443
  check_listening envoy-gateway-system "service/$admin_envoy" "$admin_envoy.envoy-gateway-system" 8089
fi

check deny shop netpol-probe-web shop-db-rw 5432
check deny shop netpol-probe-other shop-db-rw 5432
check deny shop netpol-probe-web api 8080
check deny shop netpol-probe-api web 8080
check deny netpol-probe netpol-probe-outside api.shop 8080
check deny netpol-probe netpol-probe-outside shop-db-rw.shop 5432
check deny netpol-probe netpol-probe-outside web.shop 8080
check deny shop netpol-probe-web valkey 6379
check deny shop netpol-probe-web keycloak 8080
check deny shop netpol-probe-other valkey 6379
check deny shop netpol-probe-keycloak shop-db-rw 5432
check deny shop netpol-probe-keycloak valkey 6379
check deny shop netpol-probe-api keycloak-db-rw 5432
if [ "$variant" = public ]; then
  check deny shop netpol-probe-api "$keycloak_pod_ip" 9000
else
  check deny shop netpol-probe-api keycloak 9000
fi
check deny netpol-probe netpol-probe-outside keycloak.shop 8080
check deny netpol-probe netpol-probe-outside valkey.shop 6379
check deny shop netpol-probe-web mailpit 1025
check deny shop netpol-probe-api mailpit 8025
check deny netpol-probe netpol-probe-outside mailpit.shop 1025

# The public Envoy reaches web and the API only, and no pod reaches the private Envoy.
if [ "$variant" = public ]; then
  check deny netpol-probe netpol-probe-outside mailpit.shop 8025
  check deny envoy-gateway-system netpol-probe-envoy keycloak.shop 8080
  check deny envoy-gateway-system netpol-probe-envoy "$keycloak_pod_ip" 9000
  check deny envoy-gateway-system netpol-probe-envoy mailpit.shop 8025
  check deny envoy-gateway-system netpol-probe-envoy-admin mailpit.shop 8025
  for port in 443 8089; do
    check deny envoy-gateway-system netpol-probe-envoy "$admin_envoy.envoy-gateway-system" "$port"
    check deny shop netpol-probe-other "$admin_envoy.envoy-gateway-system" "$port"
    check deny netpol-probe netpol-probe-outside "$admin_envoy.envoy-gateway-system" "$port"
    check deny netpol-probe netpol-probe-envoy-lookalike "$admin_envoy.envoy-gateway-system" "$port"
  done
fi

if kubectl get namespace argocd >/dev/null 2>&1; then
  sed "s#PROBE_IMAGE#$image#" "$probes_argocd" | kubectl apply -f - || exit 1
  kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n argocd --timeout=90s || exit 1
  kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n envoy-gateway-system --timeout=90s || exit 1
  kubectl wait --for=condition=Ready pod/netpol-probe-envoy-lookalike pod/netpol-probe-argocd-lookalike -n netpol-probe --timeout=90s || exit 1

  check allow argocd netpol-probe-argocd-controller argocd-repo-server 8081
  check allow argocd netpol-probe-argocd-controller argocd-redis 6379
  check allow argocd netpol-probe-argocd-server argocd-repo-server 8081
  check allow argocd netpol-probe-argocd-server argocd-redis 6379
  check allow argocd netpol-probe-argocd-repo-server argocd-redis 6379
  check allow argocd netpol-probe-argocd-repo-server github.com 443
  if [ "$variant" = public ]; then
    check allow argocd netpol-probe-argocd-controller kubernetes.default 443
    check deny envoy-gateway-system netpol-probe-envoy argocd-server.argocd 80
    check deny envoy-gateway-system netpol-probe-envoy-admin argocd-server.argocd 80
    check deny envoy-gateway-system netpol-probe-envoy argocd-repo-server.argocd 8081
    check deny envoy-gateway-system netpol-probe-envoy argocd-redis.argocd 6379
  else
    check allow envoy-gateway-system netpol-probe-envoy argocd-server.argocd 80
  fi

  for target in "argocd-repo-server.argocd 8081" "argocd-redis.argocd 6379"; do
    # shellcheck disable=SC2086
    set -- $target
    check deny shop netpol-probe-other "$1" "$2"
    check deny netpol-probe netpol-probe-outside "$1" "$2"
    check deny netpol-probe netpol-probe-envoy-lookalike "$1" "$2"
    check deny netpol-probe netpol-probe-argocd-lookalike "$1" "$2"
  done
  check deny netpol-probe netpol-probe-outside argocd-server.argocd 80
  check deny netpol-probe netpol-probe-envoy-lookalike argocd-server.argocd 80
  check deny argocd netpol-probe-argocd-repo-server kubernetes.default 443
  check deny argocd netpol-probe-argocd-controller github.com 443
  check deny argocd netpol-probe-argocd-server github.com 443
fi

# Prometheus is reached on its Service port 80 (container port 9090); the policy sees 9090 after translation, so the probes use the Service name and port.
if kubectl get namespace obs >/dev/null 2>&1; then
  sed "s#PROBE_IMAGE#$image#" "$probes_obs" | kubectl apply -f - || exit 1
  kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n obs --timeout=90s || exit 1
  kubectl wait --for=condition=Ready pod -l shop.dev/netpol-probe=true -n envoy-gateway-system --timeout=90s || exit 1
  kubectl wait --for=condition=Ready pod/netpol-probe-obs-envoy-lookalike -n netpol-probe --timeout=90s || exit 1

  check allow obs netpol-probe-obs-collector tempo 4317
  check allow obs netpol-probe-obs-collector loki 3100
  check allow obs netpol-probe-obs-collector prometheus-server 80
  check allow obs netpol-probe-obs-grafana loki 3100
  check allow obs netpol-probe-obs-grafana tempo 3200
  check allow obs netpol-probe-obs-grafana prometheus-server 80
  check allow envoy-gateway-system netpol-probe-obs-envoy grafana.obs 80

  for target in "otel-collector.obs 4318" "loki.obs 3100" "tempo.obs 4317" "tempo.obs 3200" "prometheus-server.obs 80" "grafana.obs 80"; do
    # shellcheck disable=SC2086
    set -- $target
    check deny netpol-probe netpol-probe-outside "$1" "$2"
  done
  check deny shop netpol-probe-web otel-collector.obs 4318
  check deny shop netpol-probe-web loki.obs 3100
  check deny netpol-probe netpol-probe-obs-envoy-lookalike grafana.obs 80
  check deny obs netpol-probe-obs-collector github.com 443
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures of $total NetworkPolicy checks failed"
  exit 1
fi
echo "all $total NetworkPolicy checks passed"
