#!/bin/sh
# CPU requests on the one node stay at or under 1700m, which leaves room for the 250m a rolling API update adds on 2 CPUs.
# Counted as the scheduler does: per unfinished pod, containers plus sidecars or the largest init step, plus overhead.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u

limit=1700
pods=$(kubectl get pods -A -l '!shop.dev/netpol-probe' -o json) || { echo "FAIL could not list pods"; exit 1; }
total=$(printf '%s' "$pods" | jq '
  def millis:
    if . == null then 0
    elif endswith("m") then .[:-1] | tonumber
    else tonumber * 1000 end;
  def cpu: .resources.requests.cpu | millis;
  def pod_cpu:
    .spec as $spec
    | (reduce ($spec.initContainers // [])[] as $init
        ({sidecars: 0, peak: 0};
          if $init.restartPolicy == "Always"
          then .sidecars += ($init | cpu) | .peak = ([.peak, .sidecars] | max)
          else .peak = ([.peak, .sidecars + ($init | cpu)] | max) end)) as $inits
    | ([([$spec.containers[] | cpu] | add) + $inits.sidecars, $inits.peak] | max)
      + ($spec.overhead.cpu | millis);
  [.items[] | select(.status.phase != "Succeeded" and .status.phase != "Failed") | pod_cpu] | add // 0
') || { echo "FAIL could not sum the CPU requests"; exit 1; }

if [ "$total" -le 0 ] || [ "$total" -gt "$limit" ]; then
  echo "FAIL CPU requests are ${total}m, expected more than 0 and at most ${limit}m"
  exit 1
fi
echo "ok: CPU requests are ${total}m (limit ${limit}m)"
