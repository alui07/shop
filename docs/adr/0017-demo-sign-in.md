# ADR 0017: Demo sign-in

Status: accepted (slice 8, 2026-12-28). Checked against the implemented code. Design and amendments B1 to B26: `docs/plans/slice-8-brief.md`. Threats: "Demo sign-in" in `docs/threat-model.md`.

## Context

The public server offers no sign-in (ADR 0018): registration is closed and the only realm user is the owner. A visitor must still be able to fill a cart, check out and pay, with no email address and no Keycloak page. Anyone on the internet may then create accounts and orders against a few gigabytes of memory and limited stock, so demos need hard limits and must leave nothing behind.

## Decisions

**One endpoint, off by default.** `POST /api/demo/session` takes no body and answers `201 {"endsAt"}` with a signed-in session. It exists only with `shop.demo.enabled=true`; off, `anyRequest().denyAll()` answers as for any unknown path (401 to anonymous callers). CSRF applies, so another site cannot sign a visitor in. Only anonymous callers pass: a signed-in one gets 403 before anything is counted. The role is always `customer`; nothing in the request chooses anything.

**A demo is a login session without Keycloak.** It is the same kind of authentication the load-test mint builds (ADR 0011, sharing `SessionStarter`): subject `demo-<uuid>`, name `Demo customer`, email `demo-<uuid>@demo.invalid` marked verified, so the real order email path runs. Cart, checkout, orders, `/api/me` and the per-account rate limits work unchanged. Any earlier session is invalidated, so the session id is new, and the CSRF cookie is expired as after a login.

**The mark is the authentication's registration id, `demo`.** `DemoCustomer.endsAt` reads it and the ID token's expiry. A session attribute was not used: a real login in the same browser keeps session attributes, and would inherit the demo's exemptions.

**Exactly 30 minutes.** The absolute timeout filter ends a demo at its end time, however active it is. Activity never extends it, and startup fails when the duration exceeds `absolute-session-timeout`. A demo skips the Keycloak refresh in `RevalidationFilter`, since Keycloak knows nothing about it, but not the admin-write check, which is never refreshed for it. A request on a session that ends in that same request gets a CSRF 403; the web app refetches `/api/me` and retries once.

**Sign-out and back-channel logout need no change.** No client registration is called `demo`, so `POST /logout` answers with the shop's home page and never calls Keycloak. Demo sessions have no `sid`, so Keycloak cannot end or match them. Signing out early does not free the demo's slot.

**Limits in Postgres.** `demo_account` (migration `V11`) holds one row per demo. A start takes an advisory lock in its transaction, then counts demos that have not ended (at most `max-active`, 100) and demos this address started in the past hour (at most `max-per-address-per-hour`, 10), then inserts. Both counts also run before the lock, so a refused start never queues for it. A refusal writes nothing and answers 429 `demo-busy` or `demo-limit` with `Retry-After`; busy wins when both apply. A lock timeout is a 503. The controller pings Valkey first, so an outage answers 503 without using up a slot.

**The order email is shown, not sent to the visitor.** The mail goes to the private Mailpit. `GET /api/orders/{id}/confirmation-email` returns sender, recipient, subject and plain text for the caller's own `PAID` order, built by the same class as the sent mail. It does not read Mailpit, so it says nothing about delivery. The endpoint exists only with demos on; the web app asks for it only in a demo.

**Caps on what a demo can buy.** A demo account may hold at most `shop.checkout.max-orders-per-demo` (3) orders, in any state, cancelled ones included (409 `order-limit`). Logins have no such cap. The other checkout limits apply to every customer; the public overlay lowers the units of one product held in unpaid orders to 3.

**Clean-up.** `DemoCleanupJob` runs every 60 s in every stack, demos on or off, so switching demos off strands nothing. Each run first clears the client address of rows older than one hour. It then removes accounts that ended more than `cleanup-delay` (60 minutes) ago, each in its own transaction: idempotency keys, cart, order emails, payments, the fake provider's sessions, stock, reservations, order lines, orders, and the account row. Stock follows the reservation rows: an active hold is released, sold units go back on the shelf (with a new stock version, so an admin's open form cannot overwrite them), released ones change nothing. A run handles at most 50 accounts or 20 s, because it shares the scheduler thread with stock expiry and event retries, and goes on after a failed account. The append-only audit log is not touched: a demo cannot write to it.

**Each module deletes its own rows.** The `*Removal` classes require the caller's transaction, and `ModuleRulesTest` lets only `demo` use them.

**Events can outlive the order.** Event publications are retried for about a day. The fake webhook sender completes quietly when its payment is gone; the refund listener does so only when the order is gone too, so a refund that lost its payment record still fails and alerts.

**Startup checks.** Always, because the clean-up always runs: `cleanup-delay` is longer than the reservation hold plus the late-payment window (45 minutes). Only with demos on: `duration` plus `cleanup-delay` is at least one hour, so rows outlive the window they are counted in; the payment provider is `fake`.

**Registration is a realm placeholder.** `registrationAllowed` is `${SHOP_REGISTRATION_ALLOWED:true}`. The public overlay sets `false`, which its guard requires; Keycloak 26.8.4 turns the value into a boolean on import.

**Guards.** `k8s-loadtest-guard`, which renders every overlay, refuses the demo switch, `spring.config.*` and `spring.application.json` anywhere but `overlays/public`; it does not check a file mounted where Spring looks by default. `k8s-public-guard` requires `SHOP_DEMO_ENABLED=true` and `SHOP_REGISTRATION_ALLOWED=false` even after its expected file is regenerated.

## Rejected

- Reusing the load-test mint: no CSRF, localhost only, needs a token.
- Real Keycloak users per visitor: the API would hold an admin credential, and clean-up would span two systems.
- One shared demo account: visitors would see and change each other's carts.
- The Bucket4j limiter for the demo limits: it fails open, its rules are fixed, and a request passing one limit and failing another would have to hand tokens back.
- `ON DELETE CASCADE`: one wrong delete could remove real orders.
- One SQL class in `demo` over other modules' tables: breaks module ownership.
- Events for the removal: no foreign-key order and no single transaction.
- Showing Mailpit to visitors: it holds everyone's mail.

## Consequences

- The limits are exact across replicas, and demo starts run one at a time. Envoy limits `POST /api/demo` to 10 a minute per address (ADR 0013).
- A visitor's IP address is stored in Postgres for about an hour. Envoy's access log keeps it longer (`docs/server-runbook.md`).
- About 20 addresses can keep all 100 demos in use for as long as they like. Lowering the per-address limit is the answer (R121).
- Visitors behind one office or mobile network share 10 demos an hour.
- At most about 400 accounts wait for clean-up, each with at most 9 units of a product on the public server (3 orders of 3), so 5,000 units per product cannot be sold out by demos. Raising `max-active`, `duration`, `cleanup-delay` or a cap changes that sum.
- A demo cannot be ended or removed early. Turning demos off stops new ones; running ones stay signed in until they end.
- A failing clean-up is only logged; there is no metric or alert (R125).
