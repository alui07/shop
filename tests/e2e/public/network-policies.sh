#!/bin/sh
# The NetworkPolicy checks in their variant for the public overlay on k3s.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u
NETPOL_VARIANT=public exec sh tests/e2e/cluster/network-policy-test.sh
