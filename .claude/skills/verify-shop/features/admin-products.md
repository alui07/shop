# Admin products, stock and audit

## Sub-features
- `/admin`: product table with search and paging, inactive products included, stock column.
- `/admin/products/new`: create (Slug, Name, Description, Price (EUR), Category, Active).
- `/admin/products/$id`: edit (`Save changes`, optimistic version, 409 on stale) and stock (`On hand`, `Save stock`).
- `/admin/audit`: audit log, newest first (`product.created`, `product.updated`, `stock.set`).
- Access: anonymous sees a sign-in prompt, a customer sees "do not have access".

## How to get to it (user POV)
Sign in as admin, header `Admin` link, `New product`, then the product's edit page; `Audit log` link.

## Driving it with verify.sh
`verify.sh run admin-product.cjs`. Proof: `Product saved` and `Stock saved` screenshots, the admin
row with stock 5, the public product page with `€14.50`, audit rows for the product,
`api-admin-product.json`. Side effect: `verify.sh psql "SELECT action, entity_type, entity_id, actor_name FROM admin_audit_event ORDER BY id DESC LIMIT 5"`.

## Gotchas
- Admin writes return 503 when the last Keycloak check is older than 5 minutes; right after `up`
  this is fine.
- The journey leaves an active `Verify Lamp …` product; it changes catalog counts until `down`.
