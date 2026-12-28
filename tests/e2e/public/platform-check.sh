#!/bin/sh
# What runs matches what the checkout pins, as the owner checks it on the server (A10). Changes nothing.
# Run from the repo root in the k8s tools container (kubectl, helm on PATH, KUBECONFIG set).
set -u
exec sh deploy/server/platform.sh --check
