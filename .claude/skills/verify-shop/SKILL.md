---
name: verify-shop
description: Launch the shop web app (React SPA + Spring API + Keycloak) in an isolated, throwaway compose stack built from the current images, drive it in a real Chromium with Playwright journeys as a customer, admin or visitor, and save screenshots, API and DB evidence. Use to prove a change works in the real app (catalog, cart, checkout, payment, admin, sign-in), not just in unit tests.
---

# verify-shop

The user-facing surface is the web app. This skill runs its own copy of the e2e stack
(`tests/e2e/compose.yaml`, compose project `shop-verify`): built images `shop/{api,web,keycloak}:dev`,
an nginx gateway as front door, Postgres and Keycloak on tmpfs (fresh seed data on every `up`),
Valkey and Mailpit. It publishes **no host ports**, so it never collides with `make dev` (5173, 8180,
8025, 5432), `make e2e` (project `shop-e2e`) or kind (8088). The browser runs in the pinned
Playwright container on the stack network and reaches the app as `http://localhost:8088` and Keycloak
as `http://localhost:8089` through Chromium host mappings, exactly like `make e2e`.

Everything goes through one helper: `.claude/skills/verify-shop/verify.sh` (run from anywhere).
If Docker answers with a permission error the helper retries under `sg docker`.

Do not drive the user's `make dev` stack or the kind cluster with this skill; they hold the user's
state. To verify on them, ask first.

## Launch

1. Build what you want to verify. The stack runs images, not source: after any change in
   `services/api`, `apps/web` or `deploy/keycloak`, run `make build` (several minutes; API image via
   Maven). Uncommitted edits are included.
2. `.claude/skills/verify-shop/verify.sh up`
   Runs `make secrets`, checks the three images exist, installs `tests/e2e/node_modules` if missing,
   `docker compose up --wait` (up to 240 s; Keycloak imports the realm, about 1 to 2 minutes), then
   runs doctor. Ready means the last line is `OK shop-verify is ready to drive`.

A second, parallel instance: `VERIFY_PROJECT=shop-verify-2 verify.sh up` (same for every command).
Names `shop` and `shop-e2e` are refused. Memory: Keycloak needs about 700 MB per stack; do not run
this alongside `make e2e` and kind at the same time.

## Doctor

`.claude/skills/verify-shop/verify.sh doctor` (read-only). Checks: Docker reachable, service
state and health, `/api/status` through the gateway, seeded catalog (`totalItems` > 0), the
Keycloak realm issuer `http://localhost:8089/realms/shop`. It prints when the API and web images
were built next to the last commit touching `services/api` or `apps/web`: an image older than your
change means you are verifying old code, so `make build`, `verify.sh down`, `verify.sh up`.
Run it first whenever anything looks off.

## Drive

`verify.sh run <journey> [name]` runs a Node (CommonJS) Playwright script in the runner container
(`--no-deps`, so it never restarts services). `<journey>` is a file in `drive/` (for example
`checkout-pay.cjs`) or a path to your own `.cjs` file anywhere (its folder is mounted
read-only at `/work`). Exit code 0 means the journey passed.

Shipped journeys (see `features/` for what each proves):

| Journey | Proves |
|---|---|
| `status.cjs` | Status page, customer sign-in through Keycloak, `/api/me` roles, sign-out |
| `catalog.cjs` | Anonymous catalog, search, product page, `Sign in to buy` |
| `checkout-pay.cjs` | Customer add to cart, checkout, fake payment, `Paid`, one confirmation mail |
| `admin-product.cjs` | Admin creates an active product, sets stock, sees it public and in the audit log |

Writing a new journey: copy a shipped one. Start with
`const { expect, journey, note, shot, signIn, apiGet, saveJson, waitForMail } = require('/drive/lib.cjs');`
and wrap the body in `journey('<name>', async ({ page, context, browser }) => { ... })`.
- `signIn(page, 'customer' | 'admin')` uses the header `Sign in` link and Keycloak's form; returns the email.
- Locators: use roles and labels as in `tests/e2e/specs/**` (`getByRole('heading', { level: 1, name })`,
  `getByLabel('Quantity')`, `getByRole('button', { name: 'Place order' })`). The e2e specs are the
  best catalogue of stable selectors for every screen; grep them before inventing one.
- `shot(page, label)` saves a numbered full-page screenshot; `saveJson(name, value)`; `note(text)`
  appends to `steps.log`.
- `apiGet(page, '/api/...')` reads JSON with the page's session, for evidence only. Act through the UI.
- `waitForMail(query)` searches Mailpit (`http://mailpit:8025`, Mailpit search syntax such as
  `<order id prefix> to:<email>`).
- A second user at the same time: `const other = await (await browser.newContext({ baseURL: 'http://localhost:8088' })).newPage();`
  then `signIn(other, 'admin')`. The host mapping is a browser launch flag, so new contexts keep it.

Side effects outside the browser:
- `verify.sh psql "SELECT ..."` runs SQL in the stack's `shop` database (tables include `orders`,
  `order_line`, `reservation`, `payment`, `order_email`, `product`, `stock`, `cart_line`,
  `admin_audit_event`, `event_publication`; see
  `services/api/src/main/resources/db/migration`).
- `verify.sh logs [lines] [service]` prints stack logs (services: `api`, `web`, `gateway`,
  `keycloak`, `postgres`, `valkey`, `mailpit`).

## Evidence

Each run writes `build/verify/<UTC timestamp>-<name>/` (gitignored, owned by you):
`steps.log` (timestamped actions and the PASS/FAIL line), numbered screenshots, the JSON the journey
saved, `db-latest-orders.txt` (the five newest `orders` rows, written after every run), and on
failure `NN-failure.png` and `failure.txt`. Add `verify.sh logs 300 api > <run dir>/api.log` when a
failure points at the server.

Proof standards:
- Act through the real UI path a user takes (header links, forms, buttons). No test-only endpoints,
  no API writes standing in for a click, no setting state in the database.
- Capture the action and the resulting state: screenshot before and after, plus a reload where the
  state must persist.
- Check side effects next to what is visible: the order row in Postgres, the mail in Mailpit, the
  audit row, the API's JSON.
- The only mock is the fake payment provider, which is the app's own production boundary
  (`shop.payment.provider=fake`); it still sends a real signed webhook to the API.
- Never screenshot the Keycloak form after the password is filled, never save cookies, storage
  state or traces: they hold the session.

## Cleanup

`.claude/skills/verify-shop/verify.sh down` removes only this project's containers, network and
volumes (`docker compose -p shop-verify ... down --volumes`). It keeps `build/verify/`. Use the same
`VERIFY_PROJECT` you started with. Run it after every session and after a failed `up`. Never stop
containers by name pattern or touch `shop`/`shop-e2e`/kind.

## Helpers

```
verify.sh up                      # secrets, image check, compose up --wait, doctor
verify.sh doctor                  # read-only readiness check
verify.sh run <journey.cjs> [name] # drive; evidence in build/verify/<ts>-<name>/
verify.sh psql "<sql>"            # query the stack's shop database
verify.sh logs [lines] [service]  # stack logs
verify.sh down                    # remove the stack, keep evidence
VERIFY_PROJECT=<name> verify.sh … # a second, isolated instance
```

## Gotchas

- Every `up` starts from empty databases: seed catalog (Copper Kettle has 31 in stock), two users
  (`customer@example.test`, `admin@example.test`, both verified), no orders. State persists between
  runs until `down`, so repeated buys reduce stock and a customer can hold at most 3 unpaid orders.
- The access token lives 10 s in this stack (`SHOP_ACCESS_TOKEN_LIFESPAN`, as in e2e), so token
  refresh is exercised on any journey longer than that; that is intended.
- Client-IP rate limits (ADR 0013) apply. Many quick runs can return 429; wait or `down`/`up`.
- The Vite dev server does not enforce the CSP; this stack serves the built web image, which does.
  CSP violations show up as `browser console error` lines in `steps.log`.
- `docker` on this WSL host comes from Docker Desktop; if `docker info` fails with
  `Exec format error` or the socket is missing, Docker Desktop is not running. Ask the user to start
  it; do not install Docker.
