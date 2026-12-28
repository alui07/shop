#!/bin/sh
# No container has restarted since the stack came up.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u

pods=$(kubectl get pods -A -l '!shop.dev/netpol-probe' -o json) || { echo "FAIL could not list pods"; exit 1; }
restarted=$(printf '%s' "$pods" | jq -r '
  if (.items | length) == 0 then "no pods found" else
    .items[] | "\(.metadata.namespace)/\(.metadata.name)" as $pod
    | (.status.initContainerStatuses // []) + (.status.containerStatuses // [])
    | .[] | select(.restartCount > 0) | "\($pod) container \(.name) restarted \(.restartCount) times"
  end
') || { echo "FAIL could not read the pod statuses"; exit 1; }
if [ -n "$restarted" ]; then
  printf 'FAIL %s\n' "$restarted"
  exit 1
fi
echo "ok: no container restarted"
