# shop feature map

One file per user-facing feature: what it is, how a user reaches it, how to drive it with
`verify.sh run`, and what end state proves it. Routes and API are listed in the repo `README.md`
("What the app does"); stable selectors are in `tests/e2e/specs/**`.

| Feature | File | Journey | Last proven |
|---|---|---|---|
| Sign-in, session and status | [sign-in.md](sign-in.md) | `status.cjs` | 2026-12-19 |
| Catalog browse and search | [catalog.md](catalog.md) | `catalog.cjs` | 2026-12-19 |
| Cart, checkout and payment | [checkout-payment.md](checkout-payment.md) | `checkout-pay.cjs` | 2026-12-19 |
| Admin products, stock and audit | [admin-products.md](admin-products.md) | `admin-product.cjs` | 2026-12-19 |
| Registration with email verification | [registration.md](registration.md) | none yet | not yet |

Not mapped yet: order list and cancel (`/orders`, `Cancel order`), cart quantity edits and limits,
payment decline and late payment, outage states (`make api-stop` equivalent:
`docker compose -p shop-verify stop api`), observability, load tests and the kind cluster.
