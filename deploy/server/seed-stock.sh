#!/bin/sh
# Gives the public demo enough stock. Only rows that were never changed (version 0), so sales and admin edits stay. Run after the first deployment; safe to run again.
set -eu

[ -n "${KUBECONFIG:-}" ] || export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

primary=$(kubectl -n shop get pods -l cnpg.io/cluster=shop-db,cnpg.io/instanceRole=primary -o name)
[ -n "$primary" ] || { echo "seed-stock.sh: no primary pod of shop-db" >&2; exit 1; }
kubectl -n shop exec "$primary" -c postgres -- psql -v ON_ERROR_STOP=1 -d shop -c 'UPDATE stock SET on_hand = 5000 WHERE version = 0'
