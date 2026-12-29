#!/bin/sh
# seed-stock.sh gave every seeded product 5,000 units (A31), counting those the demo spec has bought since. Products the specs create (slug e2e-*) are their own stock.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u

pod=$(kubectl get pod -n shop -l cnpg.io/cluster=shop-db,cnpg.io/instanceRole=primary -o jsonpath='{.items[0].metadata.name}') \
  || { echo "FAIL could not find the shop-db primary"; exit 1; }
[ -n "$pod" ] || { echo "FAIL shop-db has no primary pod"; exit 1; }
counts=$(kubectl exec -n shop "$pod" -c postgres -- psql -d shop -Atc "
  SELECT count(*), count(*) FILTER (WHERE s.on_hand + (
    SELECT coalesce(sum(r.quantity), 0) FROM reservation r WHERE r.product_id = p.id AND r.status = 'CONSUMED'
  ) IS DISTINCT FROM 5000)
  FROM product p LEFT JOIN stock s ON s.product_id = p.id
  WHERE p.slug NOT LIKE 'e2e-%'") || { echo "FAIL could not query the stock"; exit 1; }

products=${counts%|*}
other=${counts#*|}
if [ "$products" -le 0 ] || [ "$other" -ne 0 ]; then
  echo "FAIL $other of $products seeded products do not have 5000 units"
  exit 1
fi
echo "ok: all $products seeded products have 5000 units"
