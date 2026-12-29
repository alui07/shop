# shop

Spring Boot API (`services/api`) and React web app (`apps/web`) for a demo store called Pell & Marsh. Visitors can browse a seeded product catalog: search, filter by category, sort, page through results and open a product page. Users sign in through Keycloak; customers register, fill a cart, check out, pay on a fake payment page and get a confirmation email; admins manage products and stock and read an audit log. With demo sign-in on, a visitor can instead get a customer account for 30 minutes without registering. Every tool runs in a pinned container; `make` is the only entry point, locally and in CI.

## Prerequisites

- Docker (29.x) with Compose v5
- GNU make
- Your user in the `docker` group (or equivalent access to the Docker socket)

No Java or Node is needed on the host.

## Quick start

```
make secrets  # once per checkout; make dev, e2e and deploy also run it
make dev      # Postgres, Valkey, Keycloak and its database, Mailpit, API, web dev server
make logs     # follow startup; the first API start downloads Maven dependencies and is slow
make down
```

- Web: http://localhost:5173 (proxies `/api` to the API container)
- Keycloak: http://localhost:8180 (realm `shop`; the admin console is available there with user `admin` and `KC_BOOTSTRAP_ADMIN_PASSWORD` from `.cache/secrets/shop.env`)
- Mailpit UI: http://localhost:8025
- Postgres: `localhost:5432`, database and user `shop`, password `dev-only-postgres-password` (local dev only)
- With `make dev OBS=1` the stack also runs `grafana/otel-lgtm` and the API exports traces, metrics and logs to it: Grafana on http://localhost:3000 (anonymous Viewer; sign in as `admin`, otel-lgtm's built-in login, to use Explore; dashboard "Shop API"). `make obs-check-dev` checks that every dashboard metric arrived. `make down` removes the extra container. Without `OBS=1` nothing is exported.

The web app shows an error until the API has finished starting. Keycloak imports the realm on every start, so sign-in works a minute or so after the stack is up. `make dev` runs the API with the Spring profiles `dev` and `seed`.

## Sign in

Use "Sign in" in the header. Keycloak shows its own login form on its own origin: `http://localhost:8180` in `make dev`, `http://localhost:8089` in the e2e stack and kind. The browser holds only an HttpOnly `__Host-SESSION` cookie; tokens stay in the API and Valkey (`docs/adr/0006-authentication-bff-keycloak.md`).

| User | Role | Password |
|---|---|---|
| `customer@example.test` | customer | `SHOP_TEST_CUSTOMER_PASSWORD` in `.cache/secrets/shop.env` |
| `admin@example.test` | admin | `SHOP_TEST_ADMIN_PASSWORD` in the same file |

`make secrets` generates `.cache/secrets/shop.env` (mode 600) for this checkout: client secret, Valkey and Keycloak database passwords, the Keycloak bootstrap admin password, the two test-user passwords and the payment webhook secret (`SHOP_PAYMENT_WEBHOOK_SECRET`). On a checkout that existed before slice 4b, run `make secrets` once to add the new key; `make dev`, `make e2e` and `make deploy` also run it. It is idempotent, adds missing keys and keeps existing ones, and the file is gitignored. Never commit it or paste its contents anywhere. The test users exist only in a local overlay file, never in the Keycloak image. Sessions last 30 minutes idle and 8 hours absolute.

### Register

Unless registration is off (below), anyone can register from the sign-in page (`Register`) with a username, an email address, a first and a last name. There is no password field on that form: Keycloak 26.8 hides it while email verification is on, so the new user gets an email, follows its link and sets the password there, and is then signed in. Until then the account cannot sign in. New accounts get the `customer` role. In `make dev` the email is in Mailpit (http://localhost:8025); in the cluster it is in Mailpit on http://localhost:8026. Order mail goes only to a verified address. The realm variable `SHOP_REGISTRATION_ALLOWED` (default `true`) switches the page off; the public server sets `false`. Why: `docs/adr/0009-payments-webhook-and-outbox.md`.

### Demo sign-in

Off by default. Try it in the dev stack with `SHOP_DEMO_ENABLED=true make dev`. Signed-out visitors then see `Try the demo` instead of `Sign in` (the admin area keeps `Sign in`). One click gives a customer account for 30 minutes, with no email and no Keycloak. A bar under the header shows the time left, and a paid order shows a preview of the confirmation email. An hour after the demo ends, its cart and orders are deleted and its stock is returned. It needs the fake payment provider. Why: `docs/adr/0017-demo-sign-in.md`.

API settings:

| Variable | Default | Meaning |
|---|---|---|
| `SHOP_DEMO_ENABLED` | `false` | Turns demo sign-in on. |
| `SHOP_DEMO_DURATION` | `30m` | How long a demo lasts; at most the 8 hour session limit |
| `SHOP_DEMO_MAX_ACTIVE` | `100` | Demos not yet ended, across all replicas; `0` stops new ones |
| `SHOP_DEMO_MAX_PER_ADDRESS_PER_HOUR` | `10` | Demo starts per client address; at least 1 |
| `SHOP_DEMO_CLEANUP_DELAY` | `60m` | Time from a demo's end to its removal |
| `SHOP_CHECKOUT_MAX_ORDERS_PER_DEMO` | `3` | Orders one demo may place, in any state; logins have no such limit |
| `SHOP_CHECKOUT_MAX_PENDING_ORDERS` | `3` | Unpaid orders per customer |
| `SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT` | `10` | Units of one product in a customer's unpaid orders (public server: 3) |

The clean-up job runs every 60 s whether demos are on or off, so startup always fails unless the clean-up delay is longer than 45 minutes (hold time plus late-payment window). With demos on, duration plus delay must also be at least an hour and the payment provider `fake`.

## Run on Kubernetes (kind)

```
make cluster-up deploy   # kind cluster, Calico, Envoy Gateway, Postgres operator, then the app
make cluster-e2e         # front-door smoke check, Playwright suite, NetworkPolicy test, limits test
make kubectl ARGS="-n shop get pods"
make cluster-down
```

Open http://localhost:8088 for the seeded catalog; Keycloak is on http://localhost:8089 and Mailpit on http://localhost:8026. An existing cluster lacks the 8089 and 8026 mappings: run `make cluster-down cluster-up` once (the first recreate wipes the kind database; `make cluster-up` on an old cluster prints a warning when the Mailpit mapping is missing). Keycloak imports its realm in an init container (about 90 s) and is ready 2 to 3 minutes after its pod starts, so the first `make deploy` takes a few minutes longer. Running `make deploy` again with nothing changed restarts no pods. The first run downloads about 1.5 GB of images. With everything running the cluster node uses about 3.5 GiB (was 2.5 before Keycloak, its database and Valkey; measured with `docker stats shop-control-plane --no-stream`). Keycloak alone needs 600 to 750 MB per instance; `make dev`, `make e2e` and the cluster together approach the 8 GB mark, so do not run all three at once. Why it is built this way: `docs/adr/0005-local-kubernetes-on-kind.md`.

Since slice 5a the API runs under a HorizontalPodAutoscaler (2 to 4 replicas, 60% CPU) and the web app runs 2 replicas; both have a PodDisruptionBudget (`maxUnavailable: 1`). `make cluster-up` installs metrics-server, so `make kubectl ARGS="-n shop top pods"` works; a new pod shows `<unknown>` CPU for about 45 s, which is normal. `make deploy` waits for two ready API pods. `make cluster-e2e` also writes an HPA replica summary (`build/reports/cluster-e2e/hpa.log`) and runs the PDB eviction check (`pdb.log`). The HPA owns `replicas`: if you switch this cluster back to a branch from before 5a, `make deploy` fails with a field conflict, so recreate it with `make cluster-down cluster-up deploy`.

### Observability in kind

```
make obs-up                # Prometheus, Loki, Tempo, an OpenTelemetry Collector and Grafana in namespace obs
make deploy OVERLAY=obs    # the app with OTLP export on (plain make deploy exports nothing)
make obs-check             # every metric the dashboard and the alert rules use is in Prometheus
make obs-alerts            # alerts the Prometheus rules are evaluating (state, name, since)
make prom-lint             # promtool: check and unit-test deploy/observability/alerts (also in make lint)
make obs-down
```

Grafana is at http://grafana.localhost:8088 (anonymous Viewer, who cannot use Explore; sign in as `admin` with `GRAFANA_ADMIN_PASSWORD` from `.cache/secrets/shop.env`; after changing it, `make obs-up` rolls the Grafana pod through a checksum annotation), through the same Gateway as the shop; `http://localhost:8088` still serves the shop. No new port mapping or cluster recreate is needed. `obs-up` fails if the memory requests in `obs` exceed 1 GiB (observed: 816 MiB requested; at idle Grafana uses about 330 MiB and the rest 30 to 120 MiB each). Run `make obs-down` when done; an API deployed with `OVERLAY=obs` logs export errors while `obs` is gone until you run `make deploy`, which also removes the obs-only NetworkPolicy. Design and numbers: `docs/adr/0010-observability.md`.

Host facts for the numbers in these docs (2026-11-21): 15.6 GiB, 12 CPUs, cgroup v1, no `.wslconfig` (WSL's default of half the host memory applies). In kind the node used 3.7 GiB with two API pods before obs; in compose `otel-lgtm` used 1.07 GiB. CI is cgroup v2 and runs no obs stack.

## Public server

`deploy/k8s/overlays/public` and `deploy/server` run the shop on one small public server with k3s. Only the storefront and a listed set of API paths are public. Visitors use demo sign-in; Keycloak sign-in, admin, Argo CD and Mailpit are reached through an SSH tunnel. There is no server or domain yet, and the hostname in the repository is the reserved `pellandmarsh.example.com`.

The same files run locally on a k3s container, apart from the kind cluster:

```
make public-up                              # k3s in a container (2 CPUs, 8 GB), then deploy/server/platform.sh --local
make public-deploy PUBLIC_IMAGES=local      # the :dev images; PUBLIC_IMAGES=published pulls the committed digests
make public-e2e PUBLIC_IMAGES=local         # Playwright and shell checks; reports in build/reports/public-e2e
make public-down
```

It binds `127.0.0.1:8480` and `127.0.0.1:8443`. Steps for the real server: `docs/server-runbook.md`. Why: `docs/adr/0018-public-server-and-overlay.md`.

## What the app does

Web routes:

| Route | Shows |
|---|---|
| `/` | Product catalog. Search, category, sort and page live in the URL (`?q=&category=&sort=&page=`), so views can be bookmarked and shared. `page` is 1-based in the URL |
| `/products/$slug` | One product |
| `/status` | API status and version |
| `/cart` | Customer: cart lines with pictures, quantity, line totals and availability |
| `/checkout` | Customer: review the cart and place the order |
| `/orders` | Customer: own orders as a list with status, item count and total, newest first, paged |
| `/orders/$id` | Customer: one order with a status badge, `Reserved until`, `Pay now`, `Cancel order`, snapshot unit price and line totals |
| `/admin` | Admin area. Anonymous visitors get a sign-in prompt, customers a "no access" panel, admins the product table (search and paging, inactive products included) with a link per product to its edit page |
| `/admin/products/new` | Admin only: create a product |
| `/admin/products/$id` | Admin only: edit a product (name, description, price, category, active) and set its stock |
| `/admin/audit` | Admin only: the audit log, newest first |

Sign-in and sign-out are not SPA routes: `/oauth2/authorization/keycloak` starts sign-in, `/login/oauth2/code/keycloak` is the callback and `POST /logout` ends the session. These paths, and `/login/oauth2/`, `/oauth2/` and exact `/logout`, are routed to the API. `/login` is an SPA path. Failed sign-in lands on `/?login=failed`.

API endpoints (all under `/api`, errors are RFC 9457 Problem Details):

| Endpoint | Purpose |
|---|---|
| `GET /api/categories` | All categories, ordered by name |
| `GET /api/products?q=&category=&sort=&page=&size=` | One page of products. `sort` is `relevance`, `name`, `price_asc` or `price_desc`; `page` is 0-based; `size` is 1 to 48 (default 12) |
| `GET /api/products/{slug}` | One product, or 404 |
| `GET /api/status` | Status and version |
| `GET /api/me` | Public. `{authenticated, demoAvailable, demoEndsAt, ...}` with name, email and roles when signed in; `demoEndsAt` is null outside a demo |
| `POST /api/demo/session` | Anonymous only, with demos on, CSRF token required: 201 `{endsAt}` and a demo session. 401 when demos are off, 403 when already signed in, 429 `demo-busy` or `demo-limit` with `Retry-After`, 503 when Valkey or the database lock is unavailable |
| `GET /api/admin/products?q=&page=&size=` | Admin only: products including inactive, sorted by name, each with `stock {onHand, reserved, version}` |
| `POST /api/admin/products` | Admin only: create a product (201, stock starts at 0) |
| `GET /api/admin/products/{id}`, `PUT /api/admin/products/{id}` | Admin only: read or update a product. The body carries the `version` you read; a stale one gets 409. The slug cannot change; `active` is part of the body |
| `PUT /api/admin/products/{id}/stock` | Admin only: set `onHand` (with the stock `version`); never below `reserved` |
| `GET /api/admin/audit?page=&size=` | Admin only: audit events, newest first |
| `GET /api/cart` | Customer: the cart (an absent cart is version 0 and empty) |
| `POST /api/cart/lines/{slug}/additions` | Customer: add `quantity` (1 to 10) to a line, creating it if absent; the line never holds more than 10 (409 `line-quantity-limit` with `quantityInCart` and `maxQuantity`, nothing changes; 409 `cart-full` for a 21st line; 404 for an unknown or inactive product). Needs an `Idempotency-Key` UUID header (missing or empty is 400, not a UUID is 400 `validation`); 200 with the cart, a repeated key returns the cart's current state with `Idempotency-Replayed: true`; another body with that key is 422 |
| `PUT /api/cart/lines/{slug}`, `DELETE /api/cart/lines/{slug}` | Customer: set a line's quantity (1 to 10, at most 20 lines; 404 for an unknown or inactive product) or remove it (always 200) |
| `POST /api/checkout` | Customer: needs an `Idempotency-Key` UUID header and `{cartVersion, expectedTotalMinor}`. 201 with the order and `Location`; a repeated key returns the order's current state with `Idempotency-Replayed: true` |
| `GET /api/orders?page=&size=`, `GET /api/orders/{id}` | Customer: own orders only (another customer's id is 404); `size` is 1 to 50 |
| `POST /api/orders/{id}/cancel` | Customer: cancel an unpaid order and release its stock |
| `GET /api/orders/{id}/confirmation-email` | Customer, with demos on: `{from, to, subject, text}` of the confirmation email of an own `PAID` order, else 404 |
| `POST /logout` | Signed-in users, CSRF token required. Ends the session and answers `{"redirectUrl"}` for Keycloak's end-session page |

Unsafe requests (POST, PUT, PATCH, DELETE) need the `X-XSRF-TOKEN` header matching the `__Host-XSRF-TOKEN` cookie, otherwise 403. Everything not listed is denied: an unknown `/api` path returns 401 to anonymous callers and 403 to signed-in ones (it used to be 404), and `/actuator/env` and `/actuator/info` on the management port return 401. Admin endpoints answer 401 to anonymous callers and 403 to customers, and send `Cache-Control: no-store`. Validation errors are 400 and conflicts 409 with `application/problem+json` and an `errors` array; a row lock held longer than 3 s gives 503 with `Retry-After: 3`. Admin writes also give 503 when the last successful check with Keycloak is older than 5 minutes (a demoted admin cannot keep writing while Keycloak is down), with `Retry-After: 300`; writes can stay at 503 for up to 5 minutes after Keycloak recovers.

Rate-limited requests get 429 `tag:shop.dev,2026:rate-limited` with `Retry-After` (whole seconds); a statement that runs past `statement_timeout` (5 s) gets 503 with `Retry-After: 5`. The API's per-account limiter is `shop.rate-limit.enabled` (default true) and `shop.rate-limit.scale` (env `SHOP_RATE_LIMIT_SCALE`, multiplies every capacity; only the load-test overlay raises it). Rules, values and why: `docs/adr/0013-client-ip-rate-limits-and-request-bounds.md`.

The contract is committed as `services/api/openapi/openapi.json`; the design is in `docs/adr/0003-catalog-data-and-api.md`.

### Cart, checkout and orders

A signed-in customer (role `customer`) sets product quantities in a cart stored in Postgres (`Add to cart` on a product page adds to what is already in the cart, up to 10 of a product: the page shows `In your cart: N`, offers 1 to 10 minus N, and at 10 shows that this is the most allowed; after a failure it cannot confirm it tells the customer to check the cart; the cart page sets quantities, links each available product and, while a line is unavailable, says why `Checkout` is off (checkout does the same for `Place order`); an empty cart or checkout offers `Browse products` instead of a total and button; changing the quantity or `Remove` greys out and ignores further input while a change is pending, and after `Remove` focus moves to the `Cart` heading). Checkout re-prices the cart under locks, reserves stock for 15 minutes and creates an order in `PENDING_PAYMENT`, shown as `Awaiting payment`. The customer can pay (see below), cancel (`Cancelled`) or let the hold run out, after which a background job releases the stock (`Expired`). Unsafe cart and order calls need the CSRF header like all others. Anonymous visitors see `Sign in to buy` on product pages, or `Try the demo` with demos on.

Rules and settings (`shop.checkout.*`, defaults in `CheckoutProperties`): hold time `reservation-ttl` 15 minutes; at most 3 unpaid orders per customer (`max-pending-orders`); at most 10 of one product reserved across a customer's unpaid orders (`max-reserved-per-product`); at most 3 orders per demo account (`max-orders-per-demo`); the expiry job runs every 30 s in batches of 50. Idempotency (`shop.idempotency.*`, `IdempotencyProperties`; shared by checkout and cart additions): keys live 24 hours (`ttl`) and an hourly job (`maintenance-interval`) deletes expired keys in batches of 1000 (`maintenance-batch-size`). Conflicts are 409 problems with an `errors` array: `cart-changed`, `price-changed`, `out-of-stock`, `cart-full`, `too-many-pending-orders`, `order-limit`, `reservation-limit`, `order-state`, `line-quantity-limit`, `idempotency-in-progress` (with `Retry-After: 1`); a reused key with another body is 422 `idempotency-key-reused`. Customer request bodies on `/api/**` are capped at 16 KiB (413 `body-too-large`), and a body that is not `application/json` gets 415 `unsupported-media-type` before it is read; the cap applies to routes that read a body, so a body sent to cancel or `DELETE` of a cart line is discarded by Tomcat rather than refused. Bad parameter types give a fixed 400 message that names only the parameter. Design and lock order: `docs/adr/0008-checkout-and-stock-reservation.md`.

### Payment and confirmation email

`Pay now` on an order in `Awaiting payment` calls `POST /api/orders/{id}/payment` and goes to the provider's page. The only provider is a fake that lives inside the API (`shop.payment.provider=fake`, set in compose and in the local overlay; startup fails when it is unset; the API logs a warning that no money is taken). Its page is the web route `/fake-psp/<token>`, deliberately plain and unlike the store: the test notice comes first, then the amount, the merchant reference and when the session ends, with `Pay` and `Decline`. `Pay` makes the fake send a signed webhook to the API's own `POST /api/payments/webhook` (header `Shop-Signature: t=<unix seconds>,v1=<hex HMAC-SHA256 over t.body>`, 300 s window, secret `SHOP_PAYMENT_WEBHOOK_SECRET`). The order page then shows `Payment is being confirmed.` for up to 20 s and turns to `Paid`. `Decline` leaves the order awaiting payment so the customer can try again. If the session has expired or the payment is already completed, the page says which (it refetches after a 409) and links back to the order. A payment that arrives after the hold ended is still taken when the stock is free and the order is within `shop.checkout.late-payment-window` (30 minutes; the order shows a late note); otherwise the order shows `Refund pending` and then `Refunded`. A second payment for a paid order and a payment with the wrong amount are refunded and leave the order unchanged; refunds go to the fake provider. A paid order triggers one confirmation email, sent by a listener on the Spring Modulith event registry; a failed send is retried by `EventRetryJob` with a growing backoff (1 minute up to 30). Mailpit shows the mail: http://localhost:8025 in `make dev`, http://localhost:8026 in kind, internal only in the e2e stack. Design, state table and failure handling: `docs/adr/0009-payments-webhook-and-outbox.md`.

Failed events that stay failed for 48 attempts (about a day) move to `event_publication_dead_letter`. Resubmit one by hand with `psql` in the `shop` database (dev: `docker compose` Postgres on `localhost:5432`):

```sql
WITH back AS (DELETE FROM event_publication_dead_letter WHERE id = '<publication id>' RETURNING *)
INSERT INTO event_publication (id, listener_id, event_type, serialized_event, publication_date, completion_date,
                               status, completion_attempts, last_resubmission_date)
SELECT id, listener_id, event_type, serialized_event, publication_date, completion_date, status, 0, NULL FROM back;
```

`EventRetryJob` picks the row up on its next run (every 60 s).

### Load tests in kind

```
make loadtest             # flash sale, checkout and browse under k6, with the HPA gate (SCENARIO=browse|checkout|flash-sale runs one)
make loadtest-cache       # browse with the catalog cache off and on, three runs each on two pinned API replicas
make loadtest-lint        # k6 inspect on every scenario (part of make lint; needs no cluster)
```

Both load targets need `make cluster-up`, install `obs` (Grafana at http://grafana.localhost:8088 shows the run live) and refuse to start while `make dev` is running. k6 runs in a container on the `kind` network. It gets customer sessions from a mint endpoint that exists only under the `loadtest` Spring profile, on a separate NodePort (30090, no host port), with the token `SHOP_LOADTEST_TOKEN` from `.cache/secrets/shop.env` (made by `make secrets`). The front door answers 404 for it: `make cluster-e2e` asserts Envoy's 404 on the mint path and its variants, and `make loadtest` probes it first. Every run ends by redeploying `OVERLAY=obs` from an exit trap. The cleanup ignores further INT, TERM, HUP and PIPE in the shell and runs the closing deploy in its own session (`setsid -w`, which the host needs) with its output in `restore-obs.log` in the run directory, so a terminal Ctrl-C, a dead `| tee` pipe or a closed terminal cannot abort it. A SIGKILL or a host shutdown cannot be handled. If the restore fails, the run prints that the endpoint is still live and how to remove it (`make deploy OVERLAY=obs`) and writes `RESTORE-FAILED` in the run directory and in `build/reports/loadtest/`. A successful `make deploy` of any non-`loadtest*` overlay (the recovery, `make deploy OVERLAY=obs`) removes the fixed marker; the run-directory copy stays as a record. `make cluster-e2e` fails while that marker, the `loadtest` HTTPRoute or a Service on NodePort 30090 exists. On every exit (success, failure or interrupt) the run also fails if a report holds a session cookie or XSRF token (`__Host-SESSION`, `XSRF-TOKEN` or `"xsrf"` in cookie, JSON, header or URL-encoded form, any case; the run directory only, not k6 console output). Reports (k6 summaries, `hpa.csv`, `flash-verify.txt`, `probe.txt`, database counters) go to `build/reports/loadtest/<RUN_ID>/`. Run `make cluster-e2e` afterwards to confirm the cluster is clean: test products are deactivated, not deleted, and the `loadtest` category stays in the category list. Measured numbers and method: `docs/performance.md`. Scenarios and scripts: `loadtest/README.md`. Why: `docs/adr/0011-loadtest-session-minting.md`, `docs/adr/0012-catalog-cache.md`.

### Admin writes locally

Sign in as `admin@example.test` at http://localhost:5173 (`make dev`) and open Admin. "New product" creates a product (unchecked `Active` keeps it hidden from the public catalog); a product's edit page changes its fields and, in a separate form, its stock. The Audit link lists every create, edit and stock change with the admin's display name and time (the API also returns the actor's `sub`; the table does not show it yet). Each form saves with the version it loaded, so two admins editing the same product get a conflict message instead of overwriting each other. Design and rules: `docs/adr/0007-admin-product-and-stock.md`.

### Spring profiles

| Profile | Effect |
|---|---|
| none (production defaults) | JSON logs, no demo data, `/v3/api-docs` off |
| `dev` | Readable console logs, `/v3/api-docs` on |
| `seed` | Loads the demo catalog (about 60 products, 6 categories) with stock quantities |
| `loadtest` | Adds `POST /api/loadtest/sessions`, which mints customer sessions for k6. Only `overlays/loadtest*` enable it; it refuses to start unless `shop.auth.public-origin` is on `localhost` or `127.0.0.1`, and lint fails if any non-`loadtest*` overlay or a compose file mentions it, or if an overlay loses the front door's `/api/loadtest` 404 rule (ADR 0011) |

## Targets

Run `make help` for the list. `make ci` is exactly what the PR workflow runs: `lint test build scan e2e`.

| Target | Purpose |
|---|---|
| `dev`, `down`, `logs` | Local stack; `make dev OBS=1` adds Grafana and OTLP export |
| `api-stop`, `api-start` | Stop and start the API in the local stack, to see the unavailable state |
| `lint` | Spotless, Oxlint (`@cloudflare/oxlint-config`), `tsc`, Prettier (API, web and `tests/e2e`), `k8s-lint`, checks that the generated API client and route tree are up to date, Playwright version lock, hadolint, actionlint, zizmor, `compose config` |
| `test` | `mvn verify` (unit and Testcontainers tests) and `vitest run --coverage`; both fail below 100% coverage |
| `build` | Images `shop/api:dev`, `shop/web:dev` and `shop/keycloak:dev` |
| `e2e` | Playwright tests in Chromium against the built images behind a test-only gateway; reports in `build/reports/e2e`. Pass Playwright arguments with `E2E_ARGS`, e.g. `make e2e E2E_ARGS=specs/catalog.spec.ts` |
| `cluster-up`, `cluster-down` | Create the kind cluster `shop` with its add-ons (idempotent), and remove it with its kubeconfig |
| `deploy` | Build, load `shop/api:dev` and `shop/web:dev` into the cluster and apply `deploy/k8s/overlays/local` (it refuses `OVERLAY=gitops`, `cloud` and `public`); `OVERLAY=obs` also exports telemetry; `loadtest`, `loadtest-pinned` and `loadtest-nocache` are for the load targets (below) |
| `cluster-e2e` | The Playwright suite against Envoy in the cluster, plus the NetworkPolicy test, the PDB eviction check, an HPA replica report and the limits test (`limits-test.js`: per-IP limits, spoofed `X-Forwarded-For`, Envoy's 413; then an access-log check); reports in `build/reports/cluster-e2e`. `E2E_ARGS` works as for `e2e` |
| `cluster-smoke`, `cluster-diagnostics`, `cluster-traffic` | Check `127.0.0.1:8088`, collect pod state and logs, and send steady traffic (used to watch a rollout) |
| `loadtest` | k6 flash sale, checkout and browse against kind with the HPA gate; `SCENARIO=browse\|checkout\|flash-sale` runs one, `RATE` and `DURATION` tune browse, `FLASH_HOLD_RATE` the flash-sale hold; reports in `build/reports/loadtest/<RUN_ID>` (needs `cluster-up`) |
| `loadtest-cache` | Browse with the catalog cache off and on, three runs each on two pinned replicas (needs `cluster-up`) |
| `loadtest-lint` | `k6 inspect` on every scenario in `loadtest/scenarios` (part of `lint`) |
| `obs-up`, `obs-down` | Install or remove the observability stack in kind (needs `cluster-up`); Grafana at http://grafana.localhost:8088 |
| `prom-lint` | `promtool check rules` and `promtool test rules` on `deploy/observability/alerts` (part of `lint`) |
| `obs-alerts` | Print the alerts the kind Prometheus is evaluating (state, name, since; after `obs-up`) |
| `obs-check`, `obs-check-dev` | Fail when a metric the dashboard queries is missing in the kind Prometheus (after `make deploy OVERLAY=obs`) or in the compose `otel-lgtm` (after `make dev OBS=1`) |
| `obs-memory` | Fail when the memory requests in `obs` exceed 1 GiB (run by `obs-up`) |
| `kubectl` | Run kubectl in the tools container: `make kubectl ARGS="-n shop get pods"` |
| `k8s-lint`, `k8s-tools` | Render and validate the manifests with kubeconform (part of `lint`); build the kind, Helm and kubectl tools image |
| `generate` | Regenerate everything derived from code, in order: `api-spec`, `web-api-client`, then the route tree. Run it after changing the API contract or routes, and commit the results |
| `api-spec` | Rewrite `services/api/openapi/openapi.json` by running only `OpenApiContractIT` (needs the Docker socket like `make test`) |
| `web-api-client` | Regenerate `apps/web/src/api/schema.d.ts` from the committed OpenAPI document |
| `scan` | Trivy on the repo and the images; fails on fixable HIGH and CRITICAL findings (Keycloak too, since slice 6a) |
| `scan-gate-test` | The severity gate that ends every `scan` (`make/scan-gate.mk`), run on small Trivy reports: a CRITICAL or HIGH finding must fail it, a MEDIUM one must pass (part of `lint`) |
| `publish-needed`, `publish`, `publish-index`, `sbom`, `sign`, `verify-images` | Supply chain (slices 6a and 7a-1, `make/supply-chain.mk`, ADR 0014). `publish` pushes the three `shop/*:dev` images, built for `PUBLISH_ARCH=amd64` or `arm64`, to `ghcr.io/alui07/shop/<n>:sha-<commit>-<arch>` (`PUBLISH_TAG=sha-<commit>`) and writes `build/publish/platform-digests-<arch>.env`; `sbom` makes SPDX 2.3 JSON with Syft, and `sbom.sha256`; `publish-index` (`PUBLISH_TAG`) reads both platform files, creates one image index per image as `sha-<commit>` and writes `build/publish/digests.env` with the index digests; `sign` signs each digest keylessly (only works on GitHub, with OIDC); `verify-images` checks signature, provenance and SBOM attestations (one per platform) against the exact workflow identity (`OVERLAY_FILE=<repo-relative overlay file>` [`BASE_OVERLAY_FILE`] or `DIGESTS_ENV`). `publish-needed` says whether a push needs a new publish. Only the `publish` and `index` jobs on `main` push, and only `index` signs; locally use the dry run and `verify-images` |
| `gitops-bump` | Write digests from `DIGESTS_ENV` into one overlay file, by default `deploy/k8s/overlays/gitops/kustomization.yaml`; the digest pull request writes `overlays/public` too (runs in the tools image; only the three `digest:` lines and `source-commit` change; used by the `bump-digests` job). `OVERLAY_FILE` paths are relative to the repository root |
| `publish-dry-run` | Local rehearsal of publish, sbom, publish-index, sign, verify and bump with a throwaway registry and key pair under `build/publish-dry-run/`; the second platform of each index is a stand-in (the arm64 child of `ALPINE_IMAGE`) (part of the `ci` job; needs `make build` first) |
| `supply-chain-test`, `gitops-guard-test`, `gitops-project-test`, `gitops-application-test`, `gitops-route-test`, `argocd-config-check-test` | Fixture tests (all part of `lint`): the bump, index and verify checks, `k8s-gitops-guard` (6 good, 131 bad; cases in `deploy/k8s/testdata/gitops-guard/cases/*.json`, one file per rule group), the AppProject check (2 good, 35 bad), the Application check (1 good, 22 bad), the Argo CD route check (6 good, 55 bad, plus trust-check cases; the jq program pins the 17 allowed forwarding matches, a route may use a subset) and the Argo CD settings check (29 bad cases) |
| `public-up`, `public-deploy`, `public-e2e`, `public-down`, `public-diagnostics` | The public server's proof on a k3s container (`make/public.mk`, ADR 0018); `public-deploy` and `public-e2e` take `PUBLIC_IMAGES=local\|published`; `public-diagnostics` writes state and logs to `build/reports/public-e2e` |
| `k8s-public-guard`, `public-guard-test`, `public-guard-expected-update` | Check `overlays/public` and `deploy/server` against fixed rules and `make/public-render.expected.json` (part of `k8s-lint`); run its fixtures (4 good, 117 bad; part of `lint`); rewrite the expected file (review the diff) |
| `argocd-chart`, `argocd-config-check`, `argocd-config-update`, `argocd-config-diff` | `argocd-chart` downloads the pinned Argo CD chart (`ARGOCD_CHART_SHA256`, from the argo-helm index's release-asset URL) into the cache and verifies the digest; `gitops-up` installs from that file. `argocd-config-check` renders it with `deploy/gitops/argocd-values.yaml` (which may not contain `{{` or `}}` anywhere, and is read with Helm's own loader) and compares with `deploy/gitops/argocd-config.expected.yaml` (render sha256, the data of `argocd-rbac-cm`, `argocd-cm` and `argocd-cmd-params-cm`, one `kind/namespace/name sha256:` line per object); `-update` rewrites that file and prints the render diff; `-diff` prints the base-to-head diff that `gitops-verify` puts in the job summary. Part of `lint`; `gitops-up` and `gitops-verify` run the check too. `make gitops-trust-check GITOPS_TRUST_SRC=<dir> GITOPS_TRUST_OUT=<dir>` parses `project.yaml`, `application.yaml`, `argocd-route.yaml` and `argocd-values.yaml` with Helm and checks the JSON with jq; `gitops-up` applies only that checked JSON (`helm upgrade -f values.json`, with the chart digest re-checked in the same container). One pull request per change: edit `argocd-values.yaml` or the pins (chart version and digest, `ARGOCD_IMAGE`, `ARGOCD_REDIS_IMAGE`, the Helm version in `k8s-tools`), run `make argocd-config-update`, review the diff, commit both. The reviewed diff is the control (code-owner review) |
| `k8s-gitops-guard` | Static and render checks on `overlays/gitops`, its kustomizations and the kustomize render, all parsed first and checked with jq (the two comment markers stay a text check): no placeholders, every image by digest from `ghcr.io/alui07/shop/`, each image bound to its own workload, Valkey and Mailpit digests equal `versions.mk`, no remote bases, no Secrets; since slice 6b also the AppProject whitelist, the Application's two delete patches, no extra files in the overlay folder, one Argo CD annotation, no `helm.sh/` keys, a strict AppProject (no globs or flow-style lists), the Application's `syncPolicy` pinned, no external Service or CNPG `backup` (part of `k8s-lint`) |
| `k8s-cloud-guard`, `cloud-guard-test` | Slice 6c (`make/cloud-guard.mk`, ADR 0015). `k8s-cloud-guard` stages `overlays/cloud`, adds the gitops overlay's shop digests in a stage-only wrapper, renders it and checks the render on parsed YAML with jq: no `Secret` (every Secret name is produced by one `ExternalSecret`), every object equal to `make/cloud-render.expected.json` but for image and env, an env allow-list, only the three signed shop images, no dev leftovers, `SHOP_PAYMENT_PROVIDER` exactly `real`, HTTPS-only listeners with HSTS, the expected `EnvoyProxy`, egress allow-lists without broad CIDRs. It writes the checked render to `build/cloud-guard/cloud.yaml` (only when run on the real tree; part of `k8s-lint`; `CLOUD_DEPLOY_DIR` points it at a copy). `cloud-guard-test` runs the fixtures in `deploy/k8s/testdata/cloud-guard/` (part of `lint`) |
| `cloud-guard-expected-update` | Rewrites `make/cloud-render.expected.json` (every object of the cloud render except the Deployments' image and env and the EnvoyProxy, which keeps its hand-maintained `make/cloud-envoyproxy.expected.json`) and `make/keycloak-dockerfile.expected` from the current tree; review the diff |
| `versions-lint`, `versions-lint-test` | `deploy/versions.mk` holds only blank lines, comments without a backslash and `NAME_(IMAGE\|VERSION\|REF\|SHA256) := <pin>` lines, each name once (slice 6c E41, E42; part of `k8s-lint`; the cloud guard runs it on its input too). `versions-lint-test` runs the cases (part of `lint`) |
| `calico-pins-check`, `cluster-pins-check` | Slice 6c. `calico-pins-check` (part of `k8s-lint`) checks the parsed `deploy/kind/calico/kustomization.yaml` with `make/yaml-check.sh` and `make/calico-pins.jq`: three images, equal `newTag`, 64-hex digests. `cluster-pins-check` (run by `cluster-e2e`) fails when a container in `kube-system` (Calico, metrics-server), `envoy-gateway-system`, `cnpg-system` or the `shop` CNPG, Valkey and Mailpit pods runs without `@sha256:` (`make/cluster-pins.jq`) |
| `gitops-up`, `gitops-down` | Slice 6b (`make/gitops.mk`, ADR 0014): install Argo CD in kind and let it deploy `overlays/gitops` from `main` (needs a fresh `cluster-up`; refuses over a `make deploy` or `deploy-gitops` stack and while `obs` is installed unless `ALLOW_BOTH=1`; refuses uncommitted changes in `deploy/gitops/`, the shop Namespace and the EnvoyProxy (`GITOPS_ALLOW_DIRTY=1` skips that refusal before slice 6b merges and warns), runs `gitops-trust-check` (Helm parses, jq checks) and `argocd-config-check` before it applies, then applies only the checked JSON, and fails closed on kubectl errors; UI at http://argocd.localhost:8088, anonymous and read-only); `gitops-down` removes it and keeps the CNPG Clusters. After those files change on `main`, run `gitops-up` again. `make deploy` refuses while Argo CD is installed |
| `gitops-status`, `gitops-sync`, `gitops-memory` | Sync status, health and revision, and whether each shop Deployment (compared by name and image) runs the images Argo CD rendered with rollouts complete (exit 1 otherwise); refresh the Application now; fail when the `argocd` namespace requests more than 640 MiB |
| `deploy-gitops` | Apply `overlays/gitops` without Argo CD, pulling the GHCR digests (what CI runs on digest pull requests; refuses when Argo CD is installed) |
| `k8s-loadtest-guard`, `loadtest-guard-test` | Check the render of every overlay (`make/loadtest-guard.jq`): no overlay but `loadtest*` may enable session minting, and none but `public` may set `SHOP_DEMO_ENABLED` (part of `k8s-lint`); run its fixtures (8 good, 21 bad; part of `lint`) |
| `migration-lint`, `migration-lint-test` | Flyway expand-and-contract rules against `MIGRATION_BASE` (default `origin/main`) and the 82 fixture cases (both part of `lint`; `docs/release-and-rollback.md`) |
| `admission-up`, `admission-check`, `admission-down`, `admission-memory` | Optional sigstore policy-controller in kind (`make/admission.mk`, `deploy/admission/`; needs `gitops-up`, which labels namespace `shop`; 192 MiB request gate): a pod in `shop` needs the supply-chain workflow's attestation, or must be a pinned third-party image whose exact digest is on a pass list generated from `versions.mk` and the base `imageName` fields. `admission-check` probes it with server-side dry-run pods; `admission-down` is the break-glass (webhook off first, then the chart, leases, namespace, CRDs and policy finalizers; about 3 min) |
| `fmt` | Apply Spotless and Prettier (API, web, `tests/e2e`) |
| `clean` | Remove stack volumes and build outputs (keeps `.cache`) |
| `renovate-validate` | Validate `renovate.json` (large image, not part of `ci`) |

Scan reports (JSON and SARIF) are written to `build/reports/trivy/`, end-to-end reports to `build/reports/e2e/`, coverage to `services/api/target/site/jacoco/` and `apps/web/coverage/`.

## Layout

```
Makefile                    entry point
deploy/versions.mk          every image and tool version, updated by Renovate
deploy/compose/compose.yaml local dev stack
deploy/keycloak/            Keycloak image and the realm definition (realm as code)
services/api/               Spring Boot API
services/api/openapi/       committed OpenAPI document (generated, see make generate)
apps/web/                   React app
deploy/k8s/                 Kustomize base and local overlay for the app
deploy/k8s/overlays/local/  base plus component kind, with the images built here
deploy/k8s/components/mailpit/ Mailpit and its NetworkPolicies, shared by component kind and overlays/public; never in `base`
deploy/k8s/components/kind/ shared by the kind overlays: component mailpit and its route, EnvoyProxy, mail listener, users ConfigMap (users JSON in `keycloak/shop-users-0.json`)
deploy/k8s/components/public/ the public and private Gateways and routes, policies and settings of the public server
deploy/k8s/overlays/public/ the public server's app, same digests as overlays/gitops; synced by Argo CD there (ADR 0018)
deploy/server/              the server's k3s config, host, firewall, platform, tunnel and stock scripts, certificate and issuers
make/public.mk              public-up, public-deploy, public-e2e, public-down, public-diagnostics
deploy/k8s/overlays/gitops/ the same app with GHCR images by digest, bumped by the digest pull request (ADR 0014); not applied by `make deploy`
deploy/k8s/overlays/cloud/  template for a managed cluster: External Secrets, cert-manager, HTTPS-only Gateway, L4 load balancer, egress allow-lists (ADR 0015); never applied, checked by `make k8s-cloud-guard`
make/cloud-guard.mk         k8s-cloud-guard and cloud-guard-test (logic in `make/cloud-guard.sh`, `make/cloud-yaml-tools.sh`, `make/cloud-render.jq` and its `make/cloud-*-lib.jq` modules, `make/cloud-kustomization.jq`, `make/k8s-render-lib.jq`; expected files `make/cloud-render.expected.json`, `make/cloud-envoyproxy.expected.json`, `make/keycloak-dockerfile.expected`)
make/versions-lint.mk       versions-lint and versions-lint-test: the grammar of `deploy/versions.mk` (`make/versions-lint.sh`, cases in `deploy/testdata/versions-lint/cases.tsv`)
make/scan-gate.mk           the severity gate of the Trivy scans and scan-gate-test (cases in `deploy/testdata/scan-gate/`)
make/yaml-lib.sh            shared parse helpers (Helm probe chart, kyaml cross-check, `---` check) sourced by the gitops, cloud and generic YAML checks; `make/tools-run.sh` runs them in k8s-tools with `--network none`; `make/yaml-check.sh` checks one single-document file with a jq program
docs/cloud-guide.md         how to run the shop in the cloud, the template values to replace and the first-run checks
make/supply-chain.mk        publish, publish-index, sbom, sign, verify-images, gitops-bump, publish-dry-run, supply-chain-test
make/gitops-guard.mk        k8s-gitops-guard, gitops-trust-check, the route, project and application checks and their fixture tests (logic in `make/gitops-guard.sh`, `make/gitops-yaml.sh`, the `make/gitops-*.jq` programs, the `make/yaml-probe` and `make/values-probe` charts, `make/render-json.sh` and the shared fixture runner `make/run-fixtures.sh`; the guard fixtures are the `cases/*.json` group files (long bodies in `files/`) built by `make/gitops-guard-test.sh` in `deploy/k8s/testdata/gitops-guard/`, the others are flat files in `gitops-project/`, `gitops-application/` and `gitops-route/`)
make/gitops.mk              gitops-up, gitops-down, gitops-status, gitops-sync, gitops-memory, deploy-gitops and the Argo CD exclusivity check
deploy/gitops/              Argo CD values, AppProject, Application, NetworkPolicies and the UI route; applied by `make gitops-up`, never synced from Git
make/migration-lint.mk      migration-lint and its test (`migration-lint.sh`, `migration-lint-contract.awk`)
docs/release-and-rollback.md release, rollback, Flyway expand-and-contract, secret rotation in gitops mode
.github/CODEOWNERS          code owner for every path (the owner's review is a repository ruleset setting)
deploy/kind/                kind cluster config, Calico, Helm values (incl. metrics-server), GatewayClass
deploy/observability/       Helm values for the obs stack, the Grafana route, the dashboards (`dashboards/shop-api.json` and `dashboards/shop-limits.json`, shared by both stacks) and `check-metrics.sh`
deploy/k8s/components/otel/ OTLP export environment and its NetworkPolicy; `overlays/obs` applies it
deploy/k8s/components/loadtest/ the `loadtest` profile, token, mint listener and route; overlays `loadtest`, `loadtest-pinned` (HPA fixed at 2) and `loadtest-nocache` (cache off) build on `obs`
make/loadtest.mk            load test targets and the guards that keep session minting and demo sign-in out of other stacks
loadtest/                   k6 scenarios, helper scripts and SQL (`loadtest/README.md`)
docs/performance.md         load test method, thresholds and results
make/obs.mk                 observability targets
deploy/k8s-tools/           Dockerfile for the kind, Helm, kubectl, git and jq tools image, `bump-gitops-digests.sh` and the supply-chain fixtures
tests/e2e/                  Playwright project and its Compose stack
tests/e2e/cluster/          NetworkPolicy test and its probe pods
tests/e2e/public/           Playwright specs and shell checks of the public server's proof
tests/manual/               checklist of checks that cannot be automated
tests/README.md             map of all test kinds
docs/adr/                   architecture decisions
docs/plans/                 plan, per-slice briefs and status
.cache/                     gitignored Maven, pnpm, Trivy and HOME caches
build/                      gitignored reports
```

## Where things are

- `docs/plans/`: the master plan, the brief for each slice and `STATUS.md`. Start with `docs/plans/README.md` to see where the work stands and how to resume it.
- `tests/`: every kind of test, what it proves and how to run it, how the end-to-end stack works and how to debug it (`tests/README.md`). Unit and integration tests live next to the code in each app.
- `docs/adr/`: why the tooling, testing, catalog API, web security headers, local Kubernetes cluster, authentication, admin writes, demo sign-in (ADR 0017), checkout with stock reservation, payment with the webhook, outbox and registration, observability, session minting for load tests, the catalog cache, client IP, rate limits and request bounds, the supply chain and GitOps loop (ADR 0014), the cloud overlay and its guard (ADR 0015), and the public server and overlay (ADR 0018) are set up this way. `docs/cloud-guide.md` is how to run the shop on a managed cluster. `docs/server-runbook.md` is how to run the public server. `docs/release-and-rollback.md` is the release and rollback process.
- `docs/threat-model.md`: assets, trust boundaries, threats and residual risks of the supply chain and delivery (slices 6a and 6b), sign-in, sessions, admin writes, checkout, payment with the webhook, the observability stack, load-test session minting, the catalog cache channel, the rate limits and request bounds, the public server, and demo sign-in.

## Manual steps

Some things cannot be automated: first-time Docker group setup, checking the first run on a GitHub runner, Renovate and branch protection settings, screen-reader and non-Chromium checks. They are listed with exact steps in `tests/manual/README.md`.

## Known limits

- Kubernetes (kind): on a cgroup v1 Docker Desktop (this laptop's) the cluster sets `failCgroupV1: false` for kubelet 1.36, which is a stopgap; CI is cgroup v2. The HPA owns the API's `replicas`, so returning to a pre-5a branch needs `make cluster-down cluster-up deploy`. `make cluster-up` reapplies a Helm release only when its chart version or values change. No TLS or HSTS on localhost; one node and one Postgres instance, with data lost on `make cluster-down`; `make deploy` uses local `:dev` images (registry and digests come in slice 6); after a Docker Desktop restart the cluster may not recover, so run `make cluster-down cluster-up deploy`; port 8088 must be free; `make cluster-e2e` reaches the cluster through the node hostname with a browser host mapping, not through your host's localhost.
- GitHub code scanning (SARIF upload and the CodeQL workflow) needs a public repository or GitHub Advanced Security. The workflows check `github.event.repository.visibility == 'public'`: SARIF uploads and CodeQL are skipped on private repositories, and SARIF uploads are also skipped on fork pull requests.
- CodeQL may warn about TypeScript 7 support.
- Two TypeScript versions are installed in `apps/web`. `openapi-typescript` needs the TypeScript JS API, so the `typescript` package is aliased to `@typescript/typescript6`; `tsc` (type check and build) comes from the `typescript7` alias, which is TypeScript 7. `tests/e2e` has only TypeScript 7. Oxlint's type-aware rules use `tsrs`, and `tsc` stays the type check.
- The web and API runtime images run `apk upgrade` because their pinned base images (nginx, Temurin JRE) lagged Alpine security fixes. Remove each when Renovate brings a base image that passes the scan without it.
- Catalog search matches whole words only: no prefixes and no typo tolerance (`docs/adr/0003-catalog-data-and-api.md`).
- Product pictures ship with the web app, matched by slug (`docs/adr/0016-storefront-pictures.md`). A product without files, such as one created in Admin, shows a placeholder. The pictures are free photos and nine drawings, so some differ from the product description.
- The Vite dev server does not enforce the Content Security Policy; only the built web image does (`docs/adr/0004-web-security-headers.md`).
- Payment (slice 4b) uses a fake provider inside the API: no money moves, the fake signs with the same key the API verifies with (`docs/threat-model.md`, R47), and rotating the webhook secret needs a deploy (R39). Mailpit is local only (never in `base`) and unauthenticated: anyone who can reach it reads every mailbox, including verification links (R38). The first `make cluster-down cluster-up` after 4b wipes the kind database. Registered users in kind are lost when Keycloak restarts. A crash between sending the confirmation and recording it can send the mail twice. Two to four API replicas since slice 5a (R14). The checkout limits (3 unpaid orders, 10 of a product, 20 lines) are per account, checkouts are rate limited since slice 5c (R36), and cancel-and-reorder churn grows the order tables without retention (`docs/threat-model.md`, R37). Hot stock rows can answer 503 under heavy contention (R43). `available` on a cart line lets a customer learn exact free stock when it is 10 or less (R44). The expiry job is the only bulk path that returns stock from overdue orders and has dashboard panels and alerts (slice 5c; R50); an overdue order keeps its stock for up to 30 s after it stops counting toward the caps. `orders.email` stores the verified email at checkout as personal data (R45). A customer disabled in Keycloak can keep using cart and checkout for up to about 5 minutes (R42).
- Spring Security now sets the API's security headers; HSTS is set only on the cloud Gateway (there is no TLS locally). Keycloak runs with `sslRequired: external` in kind and compose, so it accepts plain http only from localhost and private addresses; the realm default is `all` and the cloud template requires it (`docs/cloud-guide.md`).
- Cookies are not port-scoped: `__Host-SESSION` and `__Host-XSRF-TOKEN` from `localhost:8088` are also sent to Keycloak on `localhost:8089`, and the XSRF cookie is script-readable there. Separation needs distinct hostnames (`docs/threat-model.md`, R4).
- Rate limits (slice 5c, ADR 0013): in kind Envoy limits each client IP (login start and login actions 125 a minute, checkout 30 a minute, webhook 20 a second, 200 a second on API paths, 150 a second on Keycloak) and the API limits each account (checkout 30 a minute and 100 an hour, order actions 30 a minute, cart writes 60 a minute, admin writes 60 a minute and 600 an hour). Envoy's limits are per replica, reset on restart and are shared by everyone behind one NAT; the API limiter fails open while its Valkey path fails (counter and alert `ShopRateLimitBackendFailing`); compose has no per-IP limits (R65 to R72). Keycloak's lockout still sees only the gateway address, so one IP can lock out any account in well under a minute (R3, R67).
- Valkey keeps no data: a restart signs everyone out. Keycloak in kind re-creates the realm on every restart (new signing keys, SSO sessions lost; the cloud template imports with `--override false` instead, so realm changes there go through the admin API, `docs/cloud-guide.md`); the Deployment uses `Recreate`. Compose Keycloak databases are tmpfs, so the realm is imported fresh on each start.
- With Valkey down, the public catalog keeps working (also for an API pod that starts meanwhile: the catalog-cache subscription retries after readiness) but a request carrying a session cookie gets 503. With Keycloak down, sign-in fails and signed-in sessions continue until the 15-minute revalidation grace ends. Role changes and disabled users take effect within about 5 minutes. A refused revalidation ends the session and clears its CSRF token; a refresh without an ID token counts as Keycloak being unavailable.
- In kind, Valkey's image version is pinned only in `deploy/versions.mk`, and a secrets hash annotation restarts `api` and `keycloak` when `.cache/secrets/shop.env` changes.
- The client IP: in kind Envoy removes incoming `X-Forwarded-For` and related headers and Tomcat trusts only the pod CIDR `10.244.0.0/16` (R20, ADR 0013); a cloud gateway must do the same and set `server.tomcat.remoteip.internal-proxies` to its range. Envoy's own 429 and 413 carry no security headers and a constant `Retry-After: 60` (R74).
- Observability (slice 5a): the `obs` namespace has NetworkPolicies since slice 6c (R55; tested locally only, CI runs no obs stack) and Grafana allows anonymous Viewer on loopback (R56); a client-supplied `traceparent` sets its request's trace id (R57); export failures only drop telemetry (R58). Slice 5c added Envoy's 64 KiB body cap, a 32 KiB cap on admin bodies, `statement_timeout=5s` (it bounds duration, not concurrency, R34; a migration that needs longer starts with `SET LOCAL statement_timeout`) and five alert rules in the kind Prometheus (`make prom-lint`; `make obs-alerts` prints the alerts, `no pending or firing alerts` when none, and fails if Prometheus cannot be read); Alertmanager is off, so an alert is only visible in Prometheus and Grafana (R50, R53). Load tests and the catalog cache are slice 5b (next bullet).
- Load tests and the catalog cache (slice 5b): the numbers are one-host numbers (one kind node, the cluster, k6 and `obs` share 12 CPUs and 15.6 GiB; cgroup v1 locally, CI is cgroup v2 and runs no load tests) and were taken without rate limits (slice 5c re-runs with limits scaled, R70) and without Keycloak on the path (`docs/performance.md`). The `loadtest` profile's classes ship in the production image but are inert without the profile (R59). While a load run is deployed, anyone on the `kind` Docker network who holds the token can mint customer sessions through NodePort 30090 (R60). The mint limiter is per pod (R61). Catalog reads can be up to 30 s old on any pod after an admin write (R62, R63; ADR 0012), and the `productPage` cache key space is bounded only by `maximumSize` (R64). `make loadtest` and `loadtest-cache` leave test orders, carts and the `loadtest` category in the kind database until `make cluster-down`. `loadtest/README.md` lists the script limits.
- Keycloak's image scan gates fixable HIGH and CRITICAL since slice 6a; exceptions need an expiry. Five exist in `deploy/keycloak/.trivyignore.yaml` (ADR 0014): CVE-2026-102554 (guava 33.6.0-jre bundled in Keycloak 26.8.2) until 2027-02-20; and, added 2026-12-22 until 2027-01-21, CVE-2026-146838 (glibc) and CVE-2026-154739 and CVE-2026-154740 (sqlite-libs), checked as not reachable (no published Keycloak image fixed sqlite on 2026-12-22); and, added 2026-12-23 until 2027-01-22, CVE-2026-149235 (nss and nspr), also checked as not reachable. Keycloak 26.8.4-2 (built 2026-12-23) fixes all five; the upgrade waits until that build is 7 days old.
- Cloud (slice 6c, ADR 0015): `deploy/k8s/overlays/cloud` is a template that nothing applies; `make k8s-cloud-guard` checks its render, so drift from real operators, balancers and managed services is invisible until you run it (R101). Apply `build/cloud-guard/cloud.yaml`, not the overlay alone. The payment provider is `real` and no real provider exists, so the API fails at startup in that render. Calico and the Envoy Gateway controller are pinned by digest; Calico is bumped by hand.
- Supply chain (slices 6a and 6b, ADR 0014): `make publish-dry-run` covers the scripts but not OIDC, Sigstore, attestations, the GitHub App or GHCR permissions; those run only on `main`. Published images are `linux/amd64` and `linux/arm64`; `cluster-e2e` runs on x86 and `public-e2e` on Arm, and digests published before slice 7a-1 are x86 only. The published images are tested by `cluster-e2e` in `gitops` mode on digest pull requests only (code pull requests keep `local` mode). Argo CD runs only in the local kind cluster, polls `main` about every 60 s, and its UI is anonymous and read-only on loopback, and its gateway route forwards only the UI's read-only endpoints (everything else is 404; some UI pages, such as manifest and diff, may show errors; anyone who can port-forward to `argocd-server` bypasses the route); `make deploy` and Argo CD exclude each other, and `gitops-up` and `obs-up` exclude each other for memory (`ALLOW_BOTH=1` overrides). `make gitops-up` applies the Namespace, EnvoyProxy, Secrets, AppProject and Application itself; Argo CD never syncs them, so re-run it after they change on `main`. Argo CD's controller is cluster-admin and the AppProject whitelist is the boundary (`docs/threat-model.md`, R87). `make migration-lint` guards against mistakes, not malice (R94). Branch protection and the GitHub App are owner settings (`tests/manual/README.md`); without them signatures prove origin, not intent (R78 to R97). With admission up (`make admission-up`), new pods running `shop` images are denied while GHCR, Rekor or TUF are unreachable, and Argo CD shows `ComparisonError` until egress returns; running pods stay (`failurePolicy: Fail`).
- Public server (slice 7a-2, ADR 0018): not deployed, because there is no server or domain yet. `host.sh`, the SSH tunnel, Let's Encrypt and real client addresses are unproven. The server has one node, no backups, no admission control, no public Keycloak sign-in (visitors use demo sign-in), no Keycloak admin console and no IPv6. The approved connection limit on the gateway is not made yet. Platform parts are upgraded by hand (`sudo sh deploy/server/platform.sh --check` reports drift).
- Demo sign-in (ADR 0017): about 20 addresses can keep all 100 demos busy (R121), visitors behind one address share 10 an hour, a demo cannot be ended early, and a failing clean-up is only logged (R125). The visitor's address is stored for about an hour in the database and longer in Envoy's access log (R122). Outside the public overlay, the default checkout limits and seed stock let demos empty a product (R124).
- The web image runs nginx mainline (1.31.x) since 2026-12-07: the stable 1.30.6 image carried HIGH nginx CVEs and no fixed 1.30.x image was published.
- `git` and `jq` in the tools image are pinned by `GIT_APK_VERSION` and `JQ_APK_VERSION` in `deploy/versions.mk` (hadolint needs apk pins); Renovate does not track them, so bump them by hand when the Alpine package index moves.
- Playwright traces from failed e2e runs record typed test passwords (`tests/README.md`). On GitHub Actions (`GITHUB_ACTIONS=true`) `trace` and `video` are off and no `.zip`, `.webm` or HTML report is uploaded; local `make e2e` keeps traces.
- Admin writes: the slug cannot change after create; a product is hidden by clearing `Active`, never deleted. Admins set `onHand`; `reserved` belongs to checkout (slice 4a). There is no audit filter or export; writes are limited to 60 a minute and 600 an hour per account (slice 5c). The audit log is append-only by database triggers, but the database owner role can disable them (`docs/threat-model.md`, R21).
- A demoted admin can still write for up to 5 minutes while Keycloak is up. With Keycloak down, admin writes get 503 once the last success is older than 5 minutes, while reads continue to the 15-minute grace.
- On dev and kind, changing the seed file re-activates a seed product an admin deactivated and overwrites an admin-created product with the same slug. Stock rows an admin edited are kept.
- The first `make dev` is slow while Maven downloads dependencies into `.cache/m2`.
- `trivy convert` cannot filter unfixed vulnerabilities, so `--ignore-unfixed` is applied at scan time and also narrows the SARIF output.
- `make test` mounts the Docker socket into the Maven container, which is root-equivalent on the host. See `docs/adr/0001-containerised-tooling.md`. The kind container in `cluster-up`, `deploy` and `cluster-diagnostics` gets it too (`docs/adr/0005-local-kubernetes-on-kind.md`); kubectl and Helm do not.
