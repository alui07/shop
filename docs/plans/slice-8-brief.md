# Slice 8 implementation brief: demo sign-in

Branch: `slice-8-demo` (from `main`). Read first: `CLAUDE.md`, `launch-plan.md` (L7 to L11, L14), ADR 0006, 0008, 0009, 0011, 0013, `docs/threat-model.md`, `tests/README.md`. High-risk slice: two challengers and two reviewers (the second security-only).

Standing rules for every agent:

- Every tool runs in a container through the `Makefile`; install nothing on the host. If Docker fails with a permission error, prefix with `sg docker -c "..."`.
- No git commands except read-only `git status`, `git diff`, `git log`, `git show`.
- Coverage gates are 100% (API line and branch; web lines, branches, functions, statements). The only exclusions are `apps/web/src/routeTree.gen.ts` and `apps/web/src/components/ui/**`. Add no exclusion, ignore comment or lower threshold; stop and ask the owner.
- Never hand-edit `openapi.json`, `schema.d.ts` or `routeTree.gen.ts`; run `make generate`.
- Pins go in `deploy/versions.mk`; pnpm versions must be at least 7 days old. Reports go under `build/`. Files stay under 500 lines. No files in the repo root.
- The dev Postgres password in compose is the only secret that may be committed. The repo is public: no personal details, and `<domain>` for the owner's domain.
- Do not edit `deploy/k8s/base/network-policies*.yaml` or `deploy/k8s/base/gateway.yaml`, and do not run `make cluster-down`, `make clean` or `make gitops-up`.

## Goal

With `shop.demo.enabled=true`, a visitor clicks "Try the demo" and gets their own customer account for exactly 30 minutes, with no email and no Keycloak. An hour after it ends, its cart and orders are gone and its stock is back. Off by default everywhere. Buildable and testable with no server or domain.

Out of scope: the public overlay, server and TLS (slice 7), public registration (L12), a real payment provider, a nightly stock reset (L10), showing Mailpit to visitors, any demo admin. No new dependency.

## Facts checked in the code

| Item | Value today |
|---|---|
| Stock hold; late-payment window | 15 min; 30 min |
| Expiry job; event retry job | every 30 s; every 60 s, 48 attempts over about a day, then dead-letter |
| Fake payment page | open until hold end + 5 min, but needs a signed-in customer |
| Session re-check | after 5 min; a session without a refresh token is ended |
| Limits per customer | 3 unpaid orders, 10 held units per product, 10 per cart line, 20 lines. **Paid orders: no limit** |
| Seed stock | 10 to 50 units per product |

L9's timing holds: an order placed at minute 30 is held to 45, can be paid late until 75, and is deleted at 90, leaving 15 minutes. **One correction:** events can be retried for about a day, so they can outlive the deletion. Two listeners would then fail 48 times and raise `ShopEventsDeadLettered`; D9 fixes them.

There is **no customer table**. A customer is a `customer_subject` text on `cart`, `orders` and `idempotency_key`.

## Design

### D1. Endpoint

- `POST /api/demo/session`, no body, in the main security chain, in module `auth` with `@ConditionalOnProperty("shop.demo.enabled")`.
- CSRF applies as on every write, so another site cannot sign a visitor in to a demo.
- The security rule is `.anonymous()` and is added only when enabled. A signed-in caller (real or demo) gets 403 before anything is counted, and their session is untouched. Disabled: no bean, and `denyAll` answers as for any unknown path.
- No input chooses the role: the code sets the single role `customer`. Nothing in this path can produce `admin`.
- Rejected: reusing the loadtest minting endpoint (CSRF off, localhost-only, token header); real Keycloak users (needs an admin credential in the API, and clean-up in two systems); one shared demo account (L7).

### D2. Identity

The `OAuth2AuthenticationToken` over `DefaultOidcUser` that the loadtest endpoint builds. Extract its `startSession` body into a small package-private helper used by both; loadtest behaviour must not change.

| Claim | Value |
|---|---|
| `sub` | `demo-<uuid>`; cannot collide with a Keycloak UUID |
| `name` | `Demo customer` |
| `email`, `email_verified` | `demo-<uuid>@demo.invalid`, `true`, so the real email path runs into the private Mailpit |
| `roles` | `["customer"]` |
| `exp` | the demo's end |
| `iss`, `sid` | absent |

**What marks a demo** is the authorized-client registration id `demo` on the token. The end time is the ID token's `expiresAt`. Both live in the authentication, not in session attributes: a real login keeps session attributes (`changeSessionId`), so an attribute would let a real login inherit the demo's exemption. A public helper in `customer`, `DemoCustomer.endsAt(Authentication): Optional<Instant>`, is the only reader.

What follows for code that reads OIDC data:

- `/api/me`, cart, checkout, orders and the per-account rate limits work unchanged on `sub`, `email` and `roles`.
- Logout: no client registration is called `demo`, so Spring's OIDC logout handler falls back to the shop's home page and never calls Keycloak (checked in Spring Security 7.1.x source; `LogoutRedirectHandler` returns that URL as is).
- Back-channel logout: demo sessions are not in `ValkeyOidcSessionRegistry` and have no `sid`, so Keycloak can neither end nor match them.

### D3. Session

- Any earlier session is invalidated and a new id issued (fixation). The CSRF cookie is cleared, as after login; the next `/api/me` issues a new one.
- `RevalidationFilter.shouldNotFilter` is true for a demo. There is nothing at Keycloak to re-check, and the demo is short and has no admin role.
- `AbsoluteSessionTimeoutFilter` uses `DemoCustomer.endsAt` when present, else the existing 8 hours. Activity never extends a demo. The idle interval is set to the demo duration.
- Real logins keep every rule: both changes branch only on the `demo` registration id, which only this endpoint writes.

### D4. Limits, in Postgres

New module `demo` owns `demo_account`. `DemoAccounts.start(address)` runs one transaction:

1. Take `pg_advisory_xact_lock` on one fixed key, so starts run one at a time across pods.
2. Count rows with `ends_at > now`. At `max-active` or more: refuse, busy.
3. Count rows for this address created in the past hour. At the limit or more: refuse, limited.
4. Insert the row.

A refusal writes nothing, so failing one limit never uses up the other. All limits are exact across pods.

- The address is `request.getRemoteAddr()`, already resolved from the trusted proxy (ADR 0013).
- Signing out early does not free the slot; otherwise sign-out would bypass the cap.
- `duration + cleanup-delay` must be at least one hour, so rows outlive the window they are counted in.
- **Valkey down:** the controller pings Valkey before `start`. On failure the existing `ValkeyFailureFilter` answers 503 and no row is written. A failure between the ping and the session save wastes one slot for 30 minutes; accepted.
- **Postgres down:** 5xx, no session.
- Rejected: the existing Bucket4j limiter. It fails open, its limits are fixed in an enum, and a request passing one bucket and failing another must hand tokens back.

### D5. Clean-up

`DemoCleanupJob` in `demo`, conditional on `shop.demo.enabled`, scheduled every `cleanup-interval` (`SchedulingConfiguration` already turns schedules off in tests, which call the job directly). It lists all accounts with `ends_at + cleanup-delay <= now`, then handles each in its **own transaction** with its own catch, so one failure is logged and does not block the rest. It reads rows, never sessions, so the visitor need not return.

Each owning module exposes one small public method with `Propagation.MANDATORY`. `demo` calls them in this order, which follows the lock order of ADR 0008:

| Step | Owner | Action |
|---|---|---|
| 1 | `demo` | Lock the account row `FOR UPDATE SKIP LOCKED`; none: stop |
| 2 | `idempotency` | Delete keys for the subject |
| 3 | `cart` | Delete the cart (lines cascade) |
| 4 | `order` (`removal`) | Lock the subject's orders `FOR UPDATE`, ascending id; return the ids |
| 5 | `notification` | Delete `order_email` rows |
| 6 | `order` (`removal`) | Set `paid_payment_id` to null (`orders` and `payment` reference each other) |
| 7 | `payment` | Delete payments; return the ids |
| 8 | `fakepsp` | Delete `fake_psp_payment` by `merchant_reference` |
| 9 | `order` (`removal`) → `inventory::reservations` | Return stock; delete reservations, order lines, orders |
| 10 | `demo` | Delete the account row |

Stopping halfway rolls everything back and the next run starts again. A second run finds no row. Two pods skip each other's rows.

**Stock follows the reservation row, not the order status.** One aggregated update per product, ascending product id:

| Reservation | Update |
|---|---|
| `ACTIVE` | `reserved -= q` |
| `CONSUMED` | `on_hand += q`, `version + 1` |
| `RELEASED` | none |

| Order status at clean-up | Stock effect |
|---|---|
| `PENDING_PAYMENT` (expiry job was down) | hold released |
| `PAID` | units returned |
| `PAID` after expiry | returned once: the `CONSUMED` rows count, the old `RELEASED` rows do not |
| `CANCELLED`, `EXPIRED`, `REFUND_PENDING`, `REFUNDED` | none, already released |

The `version` bump means an admin editing that stock gets the normal version conflict and does not overwrite the return.

Tables left alone: `admin_audit_event` (append-only triggers refuse deletion; a demo never writes there), `event_publication` (ids only; rows go on completion), `payment_webhook_event` and `payment_webhook_unmatched` (ids only; the 7-day purge covers them).

Rejected: `ON DELETE CASCADE` (one wrong delete could remove real orders); one SQL class in `demo` over other modules' tables (breaks module ownership); events (no foreign-key order, no single transaction).

### D6. Races

| Race | Outcome |
|---|---|
| Expiry job | It skips locked orders; whichever runs first, the hold is released once |
| Webhook waiting on the order lock | After the delete it fails once (500 if already past the payment lookup, else 404 and an unmatched row). The sender's retry finds no fake payment and completes |
| Refund between its two transactions | `complete` fails once; the retry finds no payment and completes |
| Email claim | The insert fails on the foreign key; the retry finds no order and completes |
| Checkouts by others on the same products | Both lock stock in ascending id: no deadlock |

### D7. Order email preview

- Extract sender, recipient, subject and text from `OrderConfirmationMailer` into one class that both the mailer and the preview use, so the preview is the text really sent.
- `GET /api/orders/{id}/confirmation-email` in `notification` (gains the `customer` dependency), conditional on `shop.demo.enabled`, `hasRole('CUSTOMER')`, owner-scoped. 404 for someone else's order or one that is not `PAID`.
- JSON with plain text. React renders it as text with `whitespace-pre-wrap`: no HTML, no `dangerouslySetInnerHTML`, no links made from it.
- It never reads Mailpit, so it says nothing about delivery. The heading is "Preview of the email we send", not "Email sent".

### D8. Cap on orders per customer (owner decision 1)

New `shop.checkout.max-orders-per-customer`, default `0` = no cap. Checked in `refuseWhenCustomerHoldsTooMuch`, under the cart lock that already serialises a customer's checkouts; counts every order of the subject in any state. Refusal: 409 `order-limit`.

### D9. Listeners after deletion

`WebhookSender` and `RefundProcessor` log at info and complete when their row is gone. `refundTarget` returns `Optional`. `OrderConfirmationMailer` already does this.

### D10. Web

- `/api/me` says at runtime whether demos are on, so one image serves every stack.
- Demos on and visitor signed out: the header and customer prompts show "Try the demo" **instead of** "Sign in". The `/admin` prompt keeps "Sign in" for the owner. Demos off: nothing changes.
- On click: refetch `/api/me` (fresh CSRF cookie, or finds an existing session), POST, then `queryClient.resetQueries()` so nothing from an earlier demo remains. The button is disabled while pending.
- Demo bar under the header: "Demo: 24 minutes left". Not a live region, so screen readers are not interrupted each minute.
- The browser clock only decides when to refetch. "Your demo has ended" with a "Start a new demo" button appears only when the server reports signed out after a demo was seen in this tab.
- Messages: busy "All demos are in use. Try again in about N minutes."; limit "You have started several demos from this connection. Try again in about N minutes."; N from `Retry-After`, rounded up. Other failures use `failureMessage`.
- The email preview is fetched only when `demoEndsAt` is set and the order is `PAID`.
- Footer line on every stack (wording: owner decision 3). `FakePspView` has no footer and already says no real payment is taken.
- The web app has no registration link; registration appears only on Keycloak's page, which D11 closes.

### D11. Registration switch

`deploy/keycloak/shop-realm.json`: `"registrationAllowed": "${SHOP_REGISTRATION_ALLOWED:true}"`. The default keeps today's behaviour. **Unverified:** that Keycloak's import turns the string into a boolean. The deploy task checks this first; `registration.spec.ts` proves `true`, and a manual import with `false` proves the other side. If it fails, stop and report. The realm is imported once, so the value must be right at first start.

## Contract

`POST /api/demo/session` → `201 {"endsAt": "<date-time>"}`, `Cache-Control: no-store`.

| Status | Type | When |
|---|---|---|
| 401 | existing | feature off |
| 403 | existing | no or wrong CSRF token, or already signed in |
| 429 | `tag:shop.dev,2026:demo-busy` | `max-active` reached; `Retry-After` = seconds to the earliest end |
| 429 | `tag:shop.dev,2026:demo-limit` | address limit; `Retry-After` = seconds until its oldest counted start is an hour old |
| 503 | existing | Valkey down |

When both limits are hit the answer is `demo-busy`. With `max-active=0` and no active demo, `Retry-After` is the demo duration.

`GET /api/me` gains two required fields: `demoAvailable: boolean` and `demoEndsAt: date-time | null`.

`GET /api/orders/{id}/confirmation-email` → `200 {"from", "to", "subject", "text"}`, no-store; 401, 403, 404 as for `GET /api/orders/{id}`.

`POST /api/checkout` gains 409 `tag:shop.dev,2026:order-limit`.

### Configuration

Explicit placeholders in `application.yaml`, because relaxed binding does not map these underscores to dashes.

| Key | Variable | Default |
|---|---|---|
| `shop.demo.enabled` | `SHOP_DEMO_ENABLED` | `false` |
| `shop.demo.duration` | `SHOP_DEMO_DURATION` | `30m` |
| `shop.demo.max-active` | `SHOP_DEMO_MAX_ACTIVE` | `100` (0 allowed: stops new demos) |
| `shop.demo.max-per-address-per-hour` | `SHOP_DEMO_MAX_PER_ADDRESS_PER_HOUR` | `10` |
| `shop.demo.cleanup-delay` | `SHOP_DEMO_CLEANUP_DELAY` | `60m` |
| `shop.demo.cleanup-interval` | none | `60s` |
| `shop.checkout.max-pending-orders` | `SHOP_CHECKOUT_MAX_PENDING_ORDERS` | `3` |
| `shop.checkout.max-reserved-per-product` | `SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT` | `10` |
| `shop.checkout.max-orders-per-customer` | `SHOP_CHECKOUT_MAX_ORDERS_PER_CUSTOMER` | `0` |

Startup fails when enabled and: `cleanup-delay` is not longer than reservation TTL + late-payment window (`order` exposes the sum through `removal`); `duration + cleanup-delay` is under one hour; or the provider is not `fake`. The checkout limits apply to every customer of that deployment, not only demos; revisit them when registration opens.

### Migration `V11__demo_account.sql`

`SET LOCAL lock_timeout = '5s'`, as in earlier migrations. Table `demo_account`: `subject text PRIMARY KEY`, `client_address text NOT NULL`, `created_at timestamptz NOT NULL`, `ends_at timestamptz NOT NULL CHECK (ends_at > created_at)`. Indexes on `(ends_at)` and `(client_address, created_at)`. New table only, so old pods are unaffected.

### Module dependencies

`auth` + `demo`; `notification` + `customer`; `demo` → `cart`, `idempotency`, `order::removal`, `payment`, `fakepsp`, `notification`, `web`. No cycle. The order lock stays inside `order`; `ModuleRulesTest` keeps `lockById` for `OrderPayments`, so `removal` uses its own query.

## What the public overlay (slice 7) must set

`slice-7-brief.md` did not exist when this was written; whoever finishes second checks the two against each other.

| Setting | Value |
|---|---|
| `SHOP_DEMO_ENABLED` | `true`, and in no other overlay |
| `SHOP_PAYMENT_PROVIDER` | `fake` |
| `SHOP_REGISTRATION_ALLOWED` (realm import) | `false` |
| `SHOP_CHECKOUT_MAX_ORDERS_PER_CUSTOMER`, `SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT` | `3`, `3` (owner decision 1) |
| `SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES` | the server's pod range; the base value is kind's `10.244.0.0/16`, and k3s defaults to `10.42.0.0/16` |
| `SPRING_MAIL_HOST` | a private Mailpit with no public route |
| Client address | Envoy must see the real one (`externalTrafficPolicy: Local` or equivalent). If every visitor shares one address, 10 demos an hour becomes the limit for the whole site |
| Address family | IPv4 only, no AAAA record: one IPv6 user holds many addresses, and the base Envoy limits are IPv4 only |
| Envoy per-IP limit | `POST`, prefix `/api/demo`: 10 a minute, as an overlay policy. It protects the database lock; the API enforces the 10 an hour |
| Public routes | `/`, `/api`, `/logout`. Not public: `/api/admin`, `/oauth2/`, `/login/oauth2/`, Keycloak, Mailpit |
| Profiles | never `loadtest` |

To stop demos, set `SHOP_DEMO_MAX_ACTIVE=0` and wait 90 minutes before turning `enabled` off; the clean-up job runs only while enabled.

## Work split

The coordinator records the contract above as fixed, then:

| Task | Files | Runs |
|---|---|---|
| api-1: session, limits, `/api/me`, preview, order cap, contract | `services/api/**` except the clean-up | first; ends with `make generate` |
| api-2: clean-up, removal methods, listeners | the `demo` clean-up job, removal methods, D9 | after api-1 (same modules) |
| web | `apps/web/**` | after api-1's `make generate`, beside api-2 |
| deploy | `deploy/keycloak/shop-realm.json`, `deploy/compose/compose.yaml`, `make/cloud-env-lib.jq`, cloud guard fixtures and expected file | from the start |
| e2e | `tests/e2e/**` | scaffolding from the start, specs after web |
| docs | `docs/adr/0017-demo-sign-in.md`, `docs/threat-model.md`, `README.md`, `PRODUCT.md`, `DESIGN.md`, `tests/README.md` | from the start |

Deploy: the cloud guard lists every realm placeholder, so `SHOP_REGISTRATION_ALLOWED` needs a rule there; keep the cloud overlay's behaviour unchanged. Add a check that `SHOP_DEMO_ENABLED` appears in no existing overlay; it must read parsed YAML with jq, never raw text. No base gateway or network policy change.

E2e: turning demos on in the existing stack would hide "Sign in" and break its specs. Add a second API service `api-demo` (same image, demos on, `SHOP_PUBLIC_ORIGIN=http://localhost:8090`, high address limit, starts after `api` is healthy) and an nginx server on 8090. A Playwright project `demo` runs only when `E2E_DEMO_UPSTREAM` is set, so not in kind.

## Test plan

Shared ITs run with `shop.demo.enabled=true`, needed for the OpenAPI contract. No test waits in real time: `MutableClock` moves it.

| Test | Proves |
|---|---|
| `DemoDisabledIT` | Off: no endpoint, no job, no preview, `demoAvailable` false |
| `DemoStartIT` | 201, customer role only, new session id, earlier session dead, CSRF needed, 403 when signed in as customer, admin or demo with nothing counted, every admin route 403 |
| `DemoSessionLifetimeIT` | Alive at 6 and 29 min, over at 30 despite activity; a real login in a browser that had a demo is re-checked at 5 min and not ended at 30 |
| `DemoLogoutIT` | Goes home without Keycloak, frees no slot; back-channel logout leaves demos alone |
| `DemoLimitsIT` | Each limit, `Retry-After`, busy does not use the address limit and the reverse, `max-active=0`, the window sliding |
| `DemoStartRaceIT` | At 99 active, 10 parallel starts give exactly one; at 9 for one address, exactly one |
| `DemoValkeyOutageIT` | 503 and no row |
| `DemoPropertiesTest` | Each startup validation |
| `DemoCleanupIT` | Every order status, late-paid, abandoned cart, visitor never returns, second run is a no-op, not due is untouched, a real customer's rows and stock untouched, stock invariant after each |
| `DemoCleanupFailureIT` | A failure at a late step rolls everything back; one bad account does not block the next |
| `DemoCleanupRaceIT` | Against the expiry job, a webhook, a refund, an email claim, a second clean-up, and a crossed-product checkout (`@RepeatedTest(5)`, model: `PaymentRaceIT`) |
| `EventsAfterDeletionIT` | Webhook, refund and email events for deleted orders complete; no dead letters |
| `ConfirmationEmailIT` | Same text as the mail sent; 404 for another's order and unpaid; markup in a product name stays plain text |
| Extended | `AuthorizationMatrixIT`, `CsrfIT`, `MandatoryTransactionIT`, `ModuleRulesTest`, `OpenApiContractIT`, `CheckoutIT` (order cap, including two parallel checkouts), `LoadtestSessionsIT` unchanged; `CatalogFixtures.clear` gains `demo_account` |

Hard-to-reach branches, without exclusions: `SKIP LOCKED` finding nothing (a second connection holds the row); the per-account catch (a removal bean that throws once); the refund gap (delete the order inside a stubbed provider call); the Valkey ping (the existing outage support); the expired-demo filter path (`MutableClock`).

Web (Vitest): both `/api/me` shapes, pending, busy, limit, generic failure, already signed in, bar at 1 minute and at zero with the server still signed in, ended then restarted, cache cleared between demos, preview shown and hidden, `/admin` prompt unchanged.

E2e `demo.spec.ts`: start, buy, pay, see the preview; admin refused; sign out; the ended state by deleting the session cookie and moving `page.clock`; accessibility check of the bar and messages; no CSP violation.

```
make generate                              # after the contract change
make lint test                             # each implementer
make e2e E2E_ARGS=specs/demo.spec.ts       # the demo flow
make -k ci                                 # integration
make cluster-up deploy cluster-e2e         # demos stay off in kind
make dev                                   # with SHOP_DEMO_ENABLED unset, then true
```

`make dev` needs `SHOP_DEMO_ENABLED: ${SHOP_DEMO_ENABLED:-false}` in the dev compose file; the deploy task adds it.

## Threats added or changed

The docs task gives these numbers from R109 on.

| Threat | Answer |
|---|---|
| Anonymous visitors can create accounts and orders | Off by default; exact limits; Envoy limit; short life; clean-up |
| Filling all 100 demos to lock others out | 10 an hour per address, so it takes 10 addresses; ends by itself in 30 minutes. Accepted |
| Buying out the stock | Order and quantity caps, stock back after 90 minutes. Someone with several demos can still empty a product. Accepted |
| A demo reaching admin | Fixed role; admin rule unchanged; admin not public (L13) |
| A real login skipping re-checks | The marker lives in the authentication, not the session; `DemoSessionLifetimeIT` |
| Login CSRF, session fixation | CSRF token, signed-in callers refused, new session id |
| Clean-up deleting a real customer's data | Subjects come only from `demo_account`; no cascades; IT with a real customer beside a demo |
| Spoofed client address | Trusted-proxy range (ADR 0013); must be right for the server |
| Visitor address stored | Kept about 90 minutes, deleted with the demo, never logged by this feature |

## Risks

- A wrong proxy range or client-address setting makes the address limit either global or useless. Slice 7 must test it from two addresses.
- Visitors behind one office or mobile network share 10 demos an hour. Adjustable without a code change.
- A second API container makes `make e2e` slower and heavier; the stack must still start within its 120 s wait. Unmeasured.
- The clean-up touches six modules. The race and failure ITs are the main guard; reviewers should start there.

## Owner decisions

1. **Limit how much one demo can buy?** Today a demo can place any number of paid orders, and a product has only 10 to 50 units, so one visitor could empty the shop for over an hour. Recommended: 3 orders per demo and 3 units of a product at a time, on the public server only, plus higher stock there, set once through the admin pages.
2. **Store the visitor's IP address for about 90 minutes?** The limit of 10 an hour per address needs it somewhere. Recommended: yes, in the database, deleted with the demo, and mentioned on the site if a privacy note is added.
3. **Footer wording.** Recommended: "Pell & Marsh is a portfolio demo. It takes no real orders or payments." It shows in every stack, so no setting is needed.

## Not verified

- Keycloak accepting a placeholder for `registrationAllowed` (D11).
- `lock_timeout` covering advisory-lock waits: the Postgres 18 docs do not say. The 5 s `statement_timeout` limits the wait either way.
- `.anonymous()` on a request whose session expired in that same request: by filter order it counts as anonymous; `DemoSessionLifetimeIT` must cover it.
- k3s's default pod range and Envoy behaviour there, for slice 7 to check.

## Amendments (challenges 2026-12-26, `build/reports/slice-8/challenge-1.md` and `challenge-2-security.md`)

Both challengers call the design sound, with no blocker. All findings are accepted. These override the body.

**Settled:** Keycloak 26.8.2 accepts the `registrationAllowed` placeholder (repeat after the Keycloak upgrade); `lock_timeout` covers advisory locks; demo logout goes to the home page; the server uses kind's pod range.

**Start and session**

- **B1.** Advisory lock: a key other than `EventRetryJob`'s `7_340_011`, taken in its own statement, and the clock is read after it is granted. Both counts also run once before the lock, so a refused start never queues for it. A lock timeout answers 503 with neutral wording, not "The product is busy".
- **B2.** A start on a session that expires in that same request gets a CSRF 403. `DemoSessionLifetimeIT` expects 403, then 201 after `GET /api/me`. The web retries once after refetching `/api/me`.
- **B3.** The end time is read with `getIdToken().getExpiresAt()`. A demo token without one counts as expired. `DemoCustomer.endsAt` and the session checks do not depend on `shop.demo.enabled`.
- **B4.** A demo skips only the Keycloak refresh in `RevalidationFilter`, not the admin-write check. Startup fails when the duration exceeds the absolute session timeout; a demo ends at the earlier of the two.
- **B5.** The CSRF repository is not a bean. Clear the token through whatever `SecurityConfiguration` can share with the controller without changing login; the implementer reports the choice.
- **B6.** A failed Valkey ping is answered by `ApiExceptionHandler`, still 503 and still without a row.

**Clean-up**

- **B7 (major).** The clean-up job runs in every stack; `enabled` gates only the endpoint, `demoAvailable` and the preview. Otherwise switching demos off leaves stock, orders and addresses behind. Each run first clears `client_address` (nullable) on rows older than one hour, in its own statement. `DemoDisabledIT` proves that leftovers are still cleaned. The "wait 90 minutes" instruction is dropped.
- **B8.** A run handles at most 50 accounts or 20 s, oldest first, and moves past failed accounts, because it shares one scheduler thread with stock expiry and event retries.
- **B9.** `V11` adds `CHECK (subject LIKE 'demo-%')`. A `ModuleRulesTest` rule lets only `demo` call the removal methods.
- **B10.** `RefundProcessor` completes quietly only when the order is gone too, logged at warn. A missing payment on an existing order keeps failing, so a real lost refund still raises the alert.

**Limits**

- **B11 (major).** Stock: at most about 400 uncleaned demos exist, each holding at most 9 units of a product, so 3,600 units. With 3 orders, 3 units and **5,000 units per product** demos cannot sell anything out; today one address could empty the shop. Slice 7 sets the 5,000 in its seed step and checks it. Raising `max-active`, `duration`, `cleanup-delay` or a cap changes the sum.
- **B12.** The order cap (D8) applies to demo accounts only, so it never locks out the owner's account. Default 3. It counts orders in every state, cancelled ones included, and is checked after the unpaid cap. The loser of two parallel checkouts gets `cart-changed`; the test asserts "never a fourth order".
- **B13 (major).** The Envoy rule goes in `deploy/k8s/base/limits.yaml` (not a protected file), because the rate-limit guard refuses overlay policies. The deploy task also owns its raised copy in `components/loadtest/kustomization.yaml`, a regenerated `make/cloud-render.expected.json` and a case in the cluster `limits-test.js`.
- **B14.** Threat row: about 20 addresses can keep all 100 demos busy for as long as they like. Accepted; the answer is to lower the per-address limit.
- **B15.** "About 90 minutes" for the visitor's address is true of the database only. Envoy's access log may keep it longer; the runbook of slice 7 states how long.

**Work split**

- **B16 (major).** api-1 creates `order::removal` with only the method its startup check needs; api-2 adds the removal methods and `DemoDisabledIT`'s clean-up part.
- **B17 (major).** The deploy task also owns `deploy/k8s/overlays/cloud/kustomization.yaml` (`SHOP_REGISTRATION_ALLOWED`, guard rule E36). "`SHOP_DEMO_ENABLED` in no overlay but `public`" becomes a jq rule in the existing `loadtest-guard`, which already reads every overlay's render, with fixtures.
- **B18.** The email preview uses a new query scoped to the owner and to `PAID`.
- **B19.** Web: refetch `/api/me` and remove only the customer queries, never `resetQueries()` without a filter. "Demo seen" lives in memory; the ended message takes the place of the demo bar; one refetch at the end time, then at most every 30 s. The checkout page handles `order-limit`. Every "Sign in" prompt outside `/admin` changes, including "Sign in to buy" in `ProductDetailView.tsx`.
- **B20.** `demo.spec.ts` is excluded from the `chromium` project, runs after `payment`, and `localhost:8090` is mapped for the browser.

**With slice 7:** its public route allow-list, plus `/api/demo`, replaces `/api` in the table above. Whichever slice merges second takes the next free threat numbers. In Kubernetes the realm is imported at every pod start, not once.

**Decided by the owner 2026-12-26:** all three recommendations accepted: 3 orders per demo, 3 units of a product at a time and 5,000 units of each product on the public server; the visitor's address is stored and cleared after about an hour (B7); the footer reads "Pell & Marsh is a portfolio demo. It takes no real orders or payments."

**With slice 7 as merged (orchestrator, 2026-12-28, PR #49)**

- **B21.** Slice 8 merges second, so it makes the public overlay's edits; they join the deploy task: `deploy/k8s/components/public/public-route.yaml` (`PathPrefix /api/demo` in the allow-list), `components/public/kustomization.yaml` (`SHOP_DEMO_ENABLED: 'true'` on `api`, `SHOP_REGISTRATION_ALLOWED: 'false'` on Keycloak's `import` container), a regenerated `make/public-render.expected.json`, and fixtures in `deploy/k8s/testdata/public-guard/cases/`. Mailpit, the fake provider, `SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT=3`, the pod range, `Local` traffic policy and the 5,000 units are already there.
- **B22.** Two fixed rules in `make/public-render.jq` that hold after the expected file is regenerated: `SHOP_DEMO_ENABLED` is exactly `true` on `api`, and `SHOP_REGISTRATION_ALLOWED` is exactly `false` on `import` (both through `env_is`).
- **B23.** After B12 the order cap concerns demos only, so its name says so: `shop.checkout.max-orders-per-demo`, `SHOP_CHECKOUT_MAX_ORDERS_PER_DEMO`, default `3`, at least 1. This replaces `max-orders-per-customer` everywhere above. The public overlay keeps the default.
- **B24.** The e2e task also owns `tests/e2e/public/**`: a visitor on the public listener starts a demo, buys, pays, sees the email preview, and is refused by `/api/admin`; the registration page is closed on the private side; `private.spec.ts` signs the owner in through the `/admin` prompt, because the header now offers the demo. A run starts at most two demos, since the 10 an hour per address also applies to repeated local runs. The proof keeps the committed limits.
- **B25.** New threat rows start at R121. ADR 0017 is still free. The docs task also updates ADR 0018, `docs/server-runbook.md` and the README where they say that sign-in or demos wait for slice 8.
- **B26.** Order: api-1 and deploy first, in parallel; then api-2 and web; then e2e and docs, which describe and test finished behaviour.

**From review round 1 (2026-12-28)**

- **B27.** The public guard closes the environment variable names of the api and both Keycloak containers to exact lists; no Keycloak value may hold a quote or backslash, because Keycloak substitutes values into the realm file before parsing it. The adjustable demo and checkout limits are on the api's list although unused today: `gitops-verify` runs `main`'s guard, so stopping demos in an incident must not need a guard change first.
- **B28.** `k8s-loadtest-guard` refuses `spring.config.*` and `spring.application.json` in every overlay but `public`, beside the demo switch. A file mounted where Spring looks by default is not checked.
- **B29.** `cleanup-delay` is validated whether or not demos are on, because the clean-up always runs.
- **B30** (round 2). The public guard allows only plain `httpGet` probes on the api and Keycloak containers, because an `exec` probe runs any command there, and the api's settings only as plain values without `$(` or `${` or from their listed Secret keys (Keycloak's too).
