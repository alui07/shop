#!/bin/sh
# Running platform.sh again leaves the application Secrets as they were. Compares identity and revision only, never the data.
# Run from the repo root in the k8s tools container (kubectl, helm and git on PATH, KUBECONFIG set).
set -u

revisions() {
  for name in shop-auth valkey-auth shop-payment keycloak-owner; do
    kubectl get secret "$name" -n shop -o jsonpath='{.metadata.name} {.metadata.uid} {.metadata.resourceVersion}{"\n"}' || return 1
  done
}

before=$(revisions) || { echo "FAIL could not read the Secrets before the second run"; exit 1; }
sh deploy/server/platform.sh --local || { echo "FAIL the second platform.sh run failed"; exit 1; }
after=$(revisions) || { echo "FAIL could not read the Secrets after the second run"; exit 1; }
if [ "$before" != "$after" ]; then
  echo "FAIL the second platform.sh run changed a Secret"
  exit 1
fi
echo "ok: a second platform.sh run changed no Secret"
