# Manual checks

Checks that cannot be automated here. Each has the reason, the steps, the expected result and a box to tick. Copy the list into an issue or tick it in place on a branch.

## One-time local setup

- [ ] **Docker group login**
  - Why manual: it depends on your login session, which no script in the repo can change.
  - Steps: add your user to the group (`sudo usermod -aG docker $USER`), log out and in (on WSL, run `wsl --shutdown` from Windows), then run `docker ps` and `make help`.
  - Expected: `docker ps` works without `sudo` or `sg docker`.

- [ ] **First `make dev` smoke test with hot reload**
  - Why manual: it needs a browser and a person watching a file change.
  - Steps: run `make dev`, then `make logs` until the API reports it started (the first start downloads Maven dependencies and is slow). Open http://localhost:5173. The catalog should list products. Edit a visible text in a file under `apps/web/src` and save, then revert the edit (unit and e2e tests assert the text).
  - Expected: the catalog shows seeded products, `/status` shows status `ok` and a version, and the edited text appears without a manual reload. Mailpit opens at http://localhost:8025. `make down` stops everything.

- [ ] **IDE setup (optional)**
  - Why manual: the host has no JDK or Node by design, so an IDE cannot resolve dependencies on its own.
  - Steps: give the IDE its own JDK 25 and Node 26 with pnpm 12, or open the repo in a dev container. Point the IDE at `services/api/pom.xml` and `apps/web/package.json`. Run `make web-deps` and `make e2e-deps` first so `apps/web/node_modules` and `tests/e2e/node_modules` exist.
  - Expected: the IDE shows no unresolved imports. Use `make` for building and testing; the IDE is for editing.

- [ ] **`make e2e` on WSL with Docker Desktop**
  - Why manual: CI runs the suite on Linux only, and Docker Desktop networking differs (the Testcontainers host override exists for the same reason).
  - Steps: run `make e2e` locally, once with a cold cache and once again.
  - Expected: both runs pass and `docker ps` shows no leftover `shop-e2e` containers afterwards.

## Kubernetes (kind)

- [ ] **Cluster smoke, rollouts, policies and cleanup (after changes under `deploy/`)**
  - Why manual: it needs a person watching a browser, rollouts and timing.
  - Steps:
    1. `make cluster-up deploy`. Browse http://localhost:8088: catalog, a product, `/status`. The browser console shows no CSP violations.
    2. Run `make deploy` again with nothing changed. Pod ages stay the same (`make kubectl ARGS="-n shop get pods"`). Change a visible string in the web app and run `make deploy`: only `web` rolls. Revert the change.
    3. Zero-drop rollout: in terminal A run `make cluster-traffic`. In terminal B run `make kubectl ARGS="-n shop rollout restart deploy/api"`, then `make kubectl ARGS="-n shop rollout status deploy/api"`. Terminal A must print no `FAIL`. Repeat for `web`.
    4. Database outage: `make kubectl ARGS="-n shop delete pod shop-db-1"`. `/status` shows the API unavailable, then recovers without a reload once CNPG restarts the instance.
    5. Pod Security: `make kubectl ARGS="-n shop run pss-check --image=busybox --restart=Never -- id"` is rejected by `restricted`.
    6. `make kubectl ARGS="-n shop get networkpolicy"` lists the nineteen policies (sixteen in `base`, three for Mailpit in the local overlay). `make kubectl ARGS="get pods -A"` shows Calico, Envoy Gateway and CNPG running.
    7. Memory: `docker stats shop-control-plane --no-stream`; compare with the figure in `README.md` (about 3.5 GiB with Keycloak).
    8. `make cluster-down`. `docker ps` shows no `shop-control-plane`.
  - Expected: every step behaves as described.

- [ ] **`cluster-e2e` job passes on the first pull request**
  - Why manual: the job has never run on a GitHub runner.
  - Steps: open the pull request and watch the `cluster-e2e` job next to `ci`.
  - Expected: both pass. Record the job's duration in `docs/plans/STATUS.md`.

## Authentication (slice 3a)

Run these on `make dev` (Keycloak on http://localhost:8180) unless a step says kind. Passwords for `customer@example.test` and `admin@example.test` are in `.cache/secrets/shop.env`; read them from the file, do not paste them into notes or issues.

- [ ] **Back-channel logout from the account console**
  - Why manual: it needs a person in the Keycloak account console; e2e covers the IdP-initiated logout endpoint only.
  - Steps: sign in as the customer at http://localhost:5173. In another tab open http://localhost:8180/realms/shop/account, go to Device activity (Signed in devices), and choose "Sign out all devices". Reload the shop tab.
  - Expected: the shop shows you signed out (`/api/me` answers `authenticated: false`) without any action in that tab.

- [ ] **Keycloak restart, then sign out (C3)**
  - Why manual: it needs a restart mid-session and a person watching the browser.
  - Steps: on kind (`make cluster-up deploy`, http://localhost:8088), sign in. Run `make kubectl ARGS="-n shop rollout restart deploy/keycloak"` and wait for `rollout status` (2 to 3 minutes). Click Sign out in the shop.
  - Expected: the app session ends before the redirect; Keycloak may show an error page at the end of logout, and the SPA tolerates it. Reloading the shop shows you signed out. The restart re-created the realm, so signing in again needs the form.

- [ ] **Valkey restart signs everyone out**
  - Why manual: it needs a person to restart a dependency and watch the browser.
  - Steps: sign in on `make dev`. Run `docker compose -f deploy/compose/compose.yaml --env-file .cache/secrets/shop.env restart valkey` (or on kind `make kubectl ARGS="-n shop rollout restart deploy/valkey"`). Reload.
  - Expected: you are signed out; the catalog works throughout. While Valkey is down, a reload with the stale cookie may show an error and the anonymous catalog without a cookie stays up.

- [ ] **Keycloak down**
  - Why manual: it needs a person to stop a dependency and watch several states over time.
  - Steps: sign in on `make dev`. Run `docker compose -f deploy/compose/compose.yaml --env-file .cache/secrets/shop.env stop keycloak`. Browse the catalog, then open a private window and press Sign in. In the signed-in window keep using the site (admin page for the admin). Start Keycloak again afterwards.
  - Expected: the catalog works; sign-in cannot reach Keycloak (the browser shows a connection error; if the API cannot validate the token the home page shows the failed-login alert); the existing session keeps working until the revalidation grace (15 minutes after the last successful check) ends, then the next request signs you out.

- [ ] **Absolute session timeout**
  - Why manual: it takes 8 hours of wall clock; the automated test moves a fake clock.
  - Steps: sign in and keep the tab active at least every 20 minutes (idle timeout is 30). After 8 hours, make any request, for example open `/admin` as the admin.
  - Expected: the session has ended: signed out, no admin data. `SessionTimeoutIT` proves the rule with a fake clock.

**Expired `id_token_hint` on kind (C23): not testable by hand**
  - Why there is no manual check: the revalidation filter runs before the logout filter, so after more than 5 minutes `POST /logout` first refreshes the ID token and the hint is fresh again. An expired hint reaches Keycloak only while Keycloak is down and the 15-minute grace applies, which cannot end in a working logout redirect anyway.
  - Proof instead: the compose e2e spec `logout.spec.ts` (10 second token lifespan) shows Keycloak 26.8 accepts an expired hint; it skips on kind. No fallback is built.

- [ ] **Memory reading with Keycloak**
  - Why manual: the numbers depend on the machine.
  - Steps: with `make cluster-up deploy` finished and the app signed in once, run `docker stats shop-control-plane --no-stream`. Separately, with `make dev` up, run `docker stats --no-stream`.
  - Expected: the kind node is near 3.5 GiB (README); Keycloak is 600 to 750 MB per instance. Do not run `make dev`, `make e2e` and the cluster together; they approach the 12 GB WSL limit. If the numbers drift, update `README.md`.

- [ ] **Sign-in and admin page by keyboard and screen reader**
  - Why manual: axe does not judge focus order or announcements.
  - Steps: with `make dev`, use only the keyboard to open Sign in, complete the Keycloak form, reach the user menu, open Admin, search and page the table, then sign out. Repeat with a screen reader.
  - Expected: logical, visible focus; the sign-in prompt, "no access" panel and failed-login alert are announced.

## Admin writes (slice 3b)

Run these on `make dev` (http://localhost:5173) as `admin@example.test` unless a step says otherwise. Read passwords from `.cache/secrets/shop.env`; do not paste them into notes or issues.

- [ ] **Create, edit, stock change and audit in the dev stack**
  - Why manual: it checks the dev stack end to end with a person reading the screens; e2e covers the same flow on the built images.
  - Steps: open Admin, then "New product". Create a product with `Active` unchecked and note that the public catalog does not list it. Open its edit page, tick `Active`, save, and look for it in the public catalog. Set its stock and save. Open the Audit log.
  - Expected: each save shows a success message and the next save works without reloading; the audit log shows `product.created`, `product.updated` and `stock.set` for the product, newest first, with your display name and the changed fields. Deactivate the product afterwards.

- [ ] **Two tabs edit the same product (conflict)**
  - Why manual: e2e simulates the second tab with a stale request; this checks what a person sees.
  - Steps: open the same product's edit page in two tabs. Save a change in the first, then a different change in the second.
  - Expected: the second tab shows a conflict alert, nothing is overwritten, and reloading the form shows the first tab's values. The same holds for the stock form.

- [ ] **A busy product answers "try again" (lock timeout)**
  - Why manual: e2e does not hold a database lock for 3 seconds.
  - Steps: in `psql` (command in the audit check below), run `begin; select * from product where slug = 'oak-desk' for update;` and leave it open. In the shop, edit Oak Desk and save. Then `rollback;` and save again.
  - Expected: after about 3 seconds the form shows "The product is busy; try again shortly" and nothing changes; after the rollback the save works.

- [ ] **A demoted admin cannot write during a Keycloak outage (E5)**
  - Why manual: it needs a role change in the Keycloak console, a stopped dependency and about 5 minutes of waiting; the automated test moves a fake clock.
  - Steps: sign in as the admin and open a product's edit page. In the Keycloak admin console (http://localhost:8180, realm `shop`) remove the admin role from `admin@example.test`. Stop Keycloak: `docker compose -f deploy/compose/compose.yaml --env-file .cache/secrets/shop.env stop keycloak`. Wait more than 5 minutes after your last successful request to the API, then save the product. Start Keycloak again afterwards.
  - Expected: the form shows the message "Your access cannot be confirmed right now" (HTTP 503 with `Retry-After: 300`) and nothing changes; the audit log has no row for it. Reads of the admin table still work until the 15-minute grace ends. With Keycloak up, the demotion takes effect within about 5 minutes: a save then gets 403 or the session ends.

- [ ] **Audit log after a demotion**
  - Why manual: it needs a person to judge what the log shows; the log records the stable `sub`, and the table shows the display name.
  - Steps: make a change as the admin, demote the user in Keycloak as above, then sign in as another admin if you have one, or read the rows with `docker compose -f deploy/compose/compose.yaml --env-file .cache/secrets/shop.env exec postgres psql -U shop -c "select actor_subject, actor_name, action from admin_audit_event order by id desc limit 5"`.
  - Expected: earlier rows are still present and unchanged with the actor's `sub`; `UPDATE` or `DELETE` on the table is refused by the trigger.

- [ ] **Admin forms by keyboard and screen reader**
  - Why manual: axe does not judge focus order, announcements or error wording.
  - Steps: using only the keyboard, create a product, submit it empty and with a bad slug, fix the fields, save, then set stock. Repeat with a screen reader.
  - Expected: logical, visible focus; each field error is announced with its field and moved to when submitting; saved and conflict messages are announced; the audit table has readable headers.

- [ ] **Migrations V3 to V5 on an existing kind database**
  - Why manual: it needs a cluster that ran 3a first, which a fresh `make cluster-up` does not give.
  - Steps: on a cluster deployed from the 3a branch (`make cluster-up deploy`), switch to this branch and run `make deploy`. Check `make kubectl ARGS="-n shop logs deploy/api"` for Flyway.
  - Expected: Flyway applies V3, V4 and V5 without waiting on a lock (each begins with a 5 s lock timeout), every product has a stock row, and the catalog still works.

## Cart and checkout (slice 4a)

Run these on `make dev` (http://localhost:5173) as `customer@example.test` unless a step says otherwise. Read passwords from `.cache/secrets/shop.env`; do not paste them into notes or issues. The reservation lasts 15 minutes; to watch it expire sooner, add `SHOP_CHECKOUT_RESERVATIONTTL: 1m` (Spring drops the dash in `reservation-ttl`) to the `api` service environment in `deploy/compose/compose.yaml` and restart the stack (the expiry job runs every 30 s); revert the edit afterwards. Payment is covered in the next section.

- [ ] **Cart, checkout and orders by keyboard and screen reader**
  - Why manual: axe does not judge focus order, announcements or wording.
  - Steps: using only the keyboard, open a product, pick a quantity, add it to the cart, open the cart, change a quantity, remove a line, add again, check out, open the order from the list. Repeat with a screen reader, and once at a phone width.
  - Expected: logical, visible focus on every step; each quantity select is announced as `Quantity of <name>` and each remove button as `Remove <name>`; the cart count in the header, the `Not available in this quantity` marker, the reason `Checkout` or `Place order` is off, the totals, success and error messages are announced; the order page announces its status (`Status: ...`) and `Reserved until` time; the orders list links make sense out of context (`View order <time>`) and the focus outline surrounds the whole row; on a wide screen the summary panel stays in view while a long cart scrolls.

- [ ] **Reservation expiry observed in the UI**
  - Why manual: it needs real time to pass and a person watching the screen.
  - Steps: with the shortened hold above, place an order and keep the order page open. Note the stock of the product as an admin (Admin, edit page) before and after.
  - Expected: when the time shown in `Reserved until` passes, the page changes to `Expired` and `Cancel order` disappears without a reload; within about 30 s the admin view shows `reserved` back to its earlier value; cancelling in another tab after expiry shows `This order can no longer be cancelled.`

- [ ] **Cancel an order**
  - Why manual: it checks what a person sees; e2e covers the API effects.
  - Steps: place an order for two units of a product with little stock, then cancel it on the order page. Open the product as an admin.
  - Expected: the status becomes `Cancelled`, the button disappears, the reserved quantity drops back, and the cart is empty. A second tab still showing the old order gets the cancel conflict message when it cancels again.

- [ ] **Reservation-limit alert**
  - Why manual: it needs several orders in a row and a read of the wording.
  - Steps: place orders (cancel none) until the customer holds 10 units of one product in total, then try to check out one more unit of it. Then, with three orders awaiting payment, try a fourth.
  - Expected: the first refusal says which product cannot be reserved until unpaid orders are paid or cancelled; the fourth order is refused with the pending-orders message; the alerts are announced and keep the cart intact. Cancel the orders afterwards.

## Payment, email and registration (slice 4b)

Run these on `make dev` (http://localhost:5173, Mailpit on http://localhost:8025) unless a step says otherwise. Read passwords from `.cache/secrets/shop.env`; do not paste them into notes or issues.

- [ ] **Pay and decline on the fake provider page**
  - Why manual: it checks what a person sees across three pages and the wording of each state; e2e checks the effects.
  - Steps: as `customer@example.test`, place an order and choose `Pay now`. On the provider page choose `Decline`, then `Pay now` again and choose `Pay`.
  - Expected: the provider page looks plain and unlike the store or a real payment provider, with the test notice above the heading; it shows the amount, the merchant reference and when the session ends. After `Decline` the order is still `Awaiting payment` and `Pay now` is offered. After `Pay` the order page shows `Payment is being confirmed.`, then `Paid`; Mailpit holds exactly one message `Your order <first 8 characters of the id> is confirmed` for the customer's address.

- [ ] **Mailpit stopped, then started, delivers the email once**
  - Why manual: it needs a person to stop and start a container and to count messages.
  - Steps: `docker compose --env-file .cache/secrets/shop.env -f deploy/compose/compose.yaml stop mailpit`, pay an order as above, wait for `Paid` (the order is paid even though no mail can be sent), then start Mailpit again with the same command with `start` and wait up to about 3 minutes (the retry job runs every 60 s and waits 1 minute after the first failure).
  - Expected: exactly one confirmation arrives for that order, and `make logs` shows no email address and no stack trace for the failed attempts.

- [ ] **Register and verify**
  - Why manual: it follows a real link in a real browser, with another person's eyes on the wording of Keycloak's pages.
  - Steps: sign out, choose `Sign in`, then `Register` and fill in username, email, first and last name (there is no password field). Open http://localhost:8025 and open the `Verify email` message. Before following its link, try to sign in with the new address. Then follow the link in the same browser, set a password on the `Update password` page and submit.
  - Expected: after `Register` the page says `Email verification`; sign-in before the link asks for verification again; after the password is set you land in the shop signed in, and `Sign out` and a new sign-in with the password work. Place and pay an order: the confirmation goes to the new address.

- [ ] **Keyboard and screen-reader pass on the fake provider page and the confirming status**
  - Why manual: axe cannot judge announcements or focus order.
  - Steps: with a screen reader on, use only the keyboard to start a payment from the order page, reach the provider page, tab to `Decline` and `Pay`, press `Pay`, and stay on the order page while it confirms. Repeat once with a session that has expired (use the shortened hold from the checkout section, wait for it to end plus the 5 minute grace, then press `Pay`).
  - Expected: focus order is logical and visible; the provider page's heading, amount and session end are announced; `Pay` and `Decline` are not skipped while a request is pending (they use `aria-disabled`, not `disabled`); `Payment is being confirmed.` is announced as a status without moving focus; the expired session shows `This payment has expired` as an alert and moves focus to it.

## Observability (slice 5a)

- [ ] **Follow a trace to its logs in Grafana, kind**
  - Why manual: it checks the Grafana datasource links (Tempo to Loki and back), which no query tests.
  - Steps: `make cluster-up deploy` if needed, then `make obs-up deploy OVERLAY=obs`. Open http://localhost:8088, browse the catalog and open one product. Open http://grafana.localhost:8088 and sign in as `admin` (anonymous Viewers cannot use Explore or the trace links); read the password without printing it, for example `grep ^GRAFANA_ADMIN_PASSWORD= .cache/secrets/shop.env | cut -d= -f2- | clip.exe` or open the file in an editor, never into shared logs. Go to Explore, choose the Tempo datasource and search for service `shop-api`. Open a `GET /api/products/{slug}` trace and use its logs link; then in Loki search `{service_name="shop-api"}`, open a line with a `trace_id` and follow its link back to the trace.
  - Expected: the dashboard "Shop API" shows request rate, latency, Hikari and replica panels with 2 replicas; the trace opens with its spans, the logs link lands on the log lines of the same trace id, and the Loki line links back to the trace. Run `make obs-check` and expect no missing metric. Afterwards `make obs-down` and `make deploy` (the API logs export errors while `obs` is gone).

- [ ] **Follow a trace to its logs in Grafana, compose**
  - Why manual: same links, in the otel-lgtm stack.
  - Steps: `make dev OBS=1`, wait for the API, browse http://localhost:5173, open http://localhost:3000, sign in as `admin` with otel-lgtm's built-in credentials (local only; Grafana asks for a new password at first login) and repeat the Explore steps above.
  - Expected: the same dashboard (replica panel shows 1) and the same trace to logs and back navigation. `make obs-check-dev` passes. `make down` removes the `otel-lgtm` container.

- [ ] **The payment token is not in the trace**
  - Why manual: the automated test checks what the API sends, not what Tempo stores.
  - Steps: with either stack exporting, pay an order on the fake provider page, then in Grafana search traces for `/api/fake-psp` and open the spans.
  - Expected: the URL attribute reads `/api/fake-psp/payments/{token}`; the real token appears in no attribute.

## Load tests (slice 5b)

- [ ] **Watch the HPA and the dashboard during a flash sale**
  - Why manual: the automated gate (`hpa-gate.sh`) reads samples and events; only a person sees whether the dashboard panels and the scale-up look right while it happens.
  - Steps: `make cluster-up`, make sure `make dev` is down, then `make loadtest SCENARIO=flash-sale` in one terminal. In a second, `make kubectl ARGS="-n shop get hpa api -w"`. Open http://grafana.localhost:8088 and the "Shop API" dashboard. Watch request rate, p95, Hikari active and pending, the replica panel and CPU through the burst and the 3-minute hold.
  - Expected: desired replicas rise above 2 within about a minute or two of the burst, new pods turn ready, the replica panel follows, Hikari pending stays low, and after the run the HPA returns to 2. `build/reports/loadtest/<RUN_ID>/hpa-gate.txt` says PASS and `flash-verify.txt` has only PASS lines. Record the numbers in `docs/performance.md`.

- [ ] **The minting endpoint is gone after a run and never on the front door**
  - Why manual: it confirms the exit trap and the route state in a live cluster, which no unit test sees.
  - Steps: after `make loadtest` (also after an interrupted one, Ctrl+C), run `make kubectl ARGS="-n shop get httproute"` and `make kubectl ARGS="-n shop get deploy api -o jsonpath={.spec.template.spec.containers[0].env}"`. Then `curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Shop-Loadtest-Token: x' http://localhost:8088/api/loadtest/sessions`.
  - Expected: no HTTPRoute named `loadtest`, no `loadtest` in the API's environment (check without printing the token Secret), and the `curl` prints 404.

- [ ] **Clean up after a load run**
  - Why manual: test orders and carts stay in the kind database.
  - Steps: run `make cluster-e2e` after `make loadtest` or `make loadtest-cache`. If count-based specs fail on the leftover `loadtest` category or products, `make cluster-down cluster-up deploy`.
  - Expected: `cluster-e2e` passes; seeded stock is unchanged.

## Limits and alerting (slice 5c)

- [ ] **A dead-letter row fires the alert, then clears**
  - Why manual: `promtool` tests the rule against made-up series, and `obs-check` proves the series exist; only a live run shows the rule file loaded, the gauge changing and the alert moving through pending to firing in the real Prometheus. Alertmanager is off, so the alert is visible only in Prometheus and Grafana.
  - Steps: `make cluster-up deploy` if needed, then `make obs-up deploy OVERLAY=obs` and wait for the API pods. Insert one row into the dead-letter table (columns from `V10__event_publication.sql`; `shop-db-1` is the CNPG primary, check with `make kubectl ARGS="-n shop get pods -l cnpg.io/instanceRole=primary"`):
    `make kubectl ARGS="-n shop exec shop-db-1 -c postgres -- psql -U postgres -d shop -c \"INSERT INTO event_publication_dead_letter (id, listener_id, event_type, serialized_event, publication_date, moved_at) VALUES ('00000000-0000-0000-0000-00000000a1e7', 'manual-alert-check', 'manual.AlertCheck', '{}', now(), now())\""`
    Run `make obs-alerts` every minute. Also watch the Alerts panel on the "Shop limits and alerts" dashboard at http://grafana.localhost:8088. When done, delete the row:
    `make kubectl ARGS="-n shop exec shop-db-1 -c postgres -- psql -U postgres -d shop -c \"DELETE FROM event_publication_dead_letter WHERE id = '00000000-0000-0000-0000-00000000a1e7'\""`
  - Expected: within about 30 s (the gauge is cached for one export step) the dashboard's dead-letter panel shows 1; `make obs-alerts` (which prints `no pending or firing alerts` when there are none, and exits non-zero with a message if Prometheus cannot be reached or does not answer with `status: success`) prints `pending ShopEventsDeadLettered since <time>`, and after the 5 minute `for` plus up to one evaluation interval (1 minute) it prints `firing ShopEventsDeadLettered since <time>`. A minute or two after the delete `make obs-alerts` prints `no pending or firing alerts` again and the panel returns to 0. Leave no row behind: if the delete fails, repeat it before the next `make cluster-e2e`.

## After the first push to GitHub

- [ ] **Pull request workflow is green on a Linux runner**
  - Why manual: the workflows and the Testcontainers host override (`TESTCONTAINERS_HOST_OVERRIDE=host.docker.internal`) have never run on a GitHub `ubuntu-24.04` runner. The override was needed on Docker Desktop and is unverified elsewhere.
  - Steps: push the branch, open a pull request, watch the `CI` workflow.
  - Expected: the `ci` job passes. If `make test` fails on Testcontainers or Ryuk connectivity, adjust `api-test` in the `Makefile` and record the change in `docs/adr/0001-containerised-tooling.md`.

- [ ] **Failing CI run uploads the e2e artifact**
  - Why manual: it only happens on a failing run, which you have to cause.
  - Steps: on a throwaway branch, break an assertion in `tests/e2e/specs/catalog.spec.ts` and push.
  - Expected: the `ci` job fails and an `e2e-reports` artifact is attached to the run, containing `html/` and `stack.log`. Delete the branch afterwards.

- [ ] **Trivy results appear under code scanning**
  - Why manual: code scanning needs a public repository or GitHub Advanced Security, so uploads are skipped while the repo is private (and for fork pull requests).
  - Steps: once the repo is public, push to `main` or open a same-repo pull request. Open Security, Code scanning.
  - Expected: alerts or an empty result under the categories `trivy-fs`, `trivy-api` and `trivy-web`. Decide now whether to make the repo public at this point or at slice 6.

- [ ] **First weekly CodeQL run is not skipped**
  - Why manual: the schedule event's payload may lack `repository.visibility`, which would make the guard skip the job.
  - Steps: after the repo is public, wait for the first scheduled run (Actions, CodeQL), or note that none has run yet.
  - Expected: the scheduled run analyses. If it is skipped, add `github.event_name == 'schedule' ||` to the visibility guard in `.github/workflows/codeql.yaml`.

- [ ] **Renovate app installed and dashboard appears**
  - Why manual: installing a GitHub app is an account setting.
  - Steps: install the Renovate GitHub app on the repo, then open Issues.
  - Expected: a "Dependency Dashboard" issue appears and Renovate opens a configuration or update pull request. Run `make renovate-validate` first if the config changed.

- [ ] **Renovate moves Playwright as one unit**
  - Why manual: it needs a real Renovate run on GitHub, after a new Playwright release is older than 7 days. The image tags on the Microsoft registry have no release date, so `renovate.json` exempts the image from the age gate; this has only been checked in a local dry run.
  - Steps: wait for the first `playwright` pull request.
  - Expected: it changes `@playwright/test` in `tests/e2e/package.json`, its lockfile and `PLAYWRIGHT_IMAGE` in `deploy/versions.mk` together, and `make lint` passes. If the image moves in a pull request on its own, the version lock in `make lint` fails it; wait for the npm package to pass the age gate and let Renovate update the branch.

- [ ] **Renovate is not holding base images back**
  - Why manual: a local dry run showed `maven` and `nginxinc/nginx-unprivileged` updates marked pending because their registry tags carry no release date, so the 7-day age gate may hold them indefinitely. Only a real Renovate run shows whether that happens.
  - Steps: open the Dependency Dashboard issue and look under "Pending Status Checks" a week or more after an image release.
  - Expected: no image stays pending for longer than 7 days. If one does, decide between a scoped `minimumReleaseAgeBehaviour: "timestamp-optional"` rule in `renovate.json` (as already done for the Playwright image) and bumping that image by hand.

- [ ] **Branch protection: ruleset on `main` (replaces the old "require `ci`" rule; slice 6a, A14)**
  - Why manual: it is a repository setting, and it is what turns "signed by the `main` workflow" into "reviewed by the owner" (threat model R78).
  - Steps: Repository Settings, Rulesets (under "Code, planning, and automation"), Rulesets again, New ruleset, New branch ruleset. Enforcement status: Active. Target branches: Add a target, include the default branch (`main`). Rules: "Require a pull request before merging" with 1 required approval, "Require review from Code Owners" (`.github/CODEOWNERS` has `* @alui07`), "Dismiss stale pull request approvals when new commits are pushed", "Require approval of the most recent reviewable push"; "Require status checks to pass" with `ci`, `cluster-e2e` and `gitops-verify`, each with its source set to GitHub Actions rather than "any source" (a check name can be added only after it has run once); "Block force pushes"; "Restrict deletions". Bypass list: Add bypass, Repository admin, then the menu next to "Always allow", "For pull requests only". The GitHub App is never in the bypass list. (Labels checked against docs.github.com on 2026-11-27; the page does not spell out the exact wording of the approvals count, Code Owners and source options.)
  - How to check: open the ruleset and read each setting; the ruleset's Insights shows evaluations. A pull request with a failing `gitops-verify` or no code owner approval shows "Merging is blocked".
  - Expected: no push to `main` except through a reviewed pull request with the three checks green.

- [ ] **Second ruleset: only the owner updates branches other than `main` and `gitops/bump-images` (A14)**
  - Why manual: repository setting.
  - Steps: Settings, Rulesets, New ruleset, New branch ruleset, Enforcement status Active. Target branches: Add a target, include all branches, and exclude `main` (it has its own ruleset) and `gitops/bump-images`. Enable "Restrict creations", "Restrict updates" and "Restrict deletions" (without "Restrict creations" the App could create arbitrary branches); bypass list: Repository admin. Do not add the App. Also check the App's permissions page: it must not have the Workflows permission (it could then push workflow changes).
  - How to check: the ruleset page lists the include and exclude patterns. Check the App's permissions page for the absence of Workflows; the ruleset's Insights shows evaluations. Only `gitops/bump-images` may be created, updated or deleted by the App.
  - Expected: the App can write only its own branch.

- [ ] **Third ruleset: tags (A44)**
  - Why manual: repository setting.
  - Steps: Settings, Rulesets, New ruleset, New tag ruleset, Enforcement status Active. Target tags: Add a target, include all tags. Enable "Restrict creations", "Restrict updates" and "Restrict deletions"; bypass list: Repository admin only. Do not add the App. (Wording of the tag ruleset options not checked against docs.github.com.)
  - How to check: the ruleset page lists the target; the ruleset's Insights shows evaluations. The App's token cannot create, move or delete a tag.
  - Expected: the App can write only its own branch and no tag.

- [ ] **GitHub App `gitops-bot` and its settings (slice 6a, brief owner steps 1 and 2)**
  - Why manual: creating an App and setting secrets are account and repository settings. Do this before or right after merging 6a; the `open-digest-pr` job needs it on the first run.
  - Steps:
    1. Settings (account), Developer settings, GitHub Apps, New GitHub App. No webhook (untick Active). Repository permissions: Contents read and write, Pull requests read and write, nothing else. Install it on the account, "Only select repositories", `alui07/shop` only. Generate a private key (a `.pem` downloads; keep it out of the repo, the terminal and chat).
    2. Settings, Environments, New environment `gitops-bot`, Configure environment. Deployment branches: choose "Selected branches and tags", Add deployment branch or tag rule, Ref type Branch, name pattern `main`, Add rule. Under Environment secrets, Add Secret `GITOPS_APP_PRIVATE_KEY` (the whole `.pem`). Store the key only here: never as a repository or organisation secret (A50). Delete the downloaded file afterwards.
    3. Settings, Secrets and variables, Actions, Variables: add `GITOPS_APP_CLIENT_ID` (the App's Client ID, shown on its settings page, not the numeric App ID).
    4. Settings, Actions, General. Workflow permissions: the restricted option (read access to contents and packages; the default); "Allow GitHub Actions to create and approve pull requests" stays unticked. Under "Approval for running fork pull request workflows from contributors" choose at least "Require approval for first-time contributors" (threat model R89). (Labels checked against docs.github.com on 2026-11-27.)
  - How to check: the App's "Install App" page lists only `alui07/shop`; the App's permissions page shows Contents and Pull requests as the only write permissions; the environment page shows branch limit `main` and one secret, and Settings, Secrets and variables, Actions lists no repository secret named `GITOPS_APP_PRIVATE_KEY`; the variable is listed; the Actions general page shows the two settings above. After the first `main` run the `open-digest-pr` job's log shows the token step succeeded (the token is masked).
  - Expected: all settings as listed.

- [ ] **First real publish run (slice 6a): watch it, make the packages public, re-run `gitops-verify`**
  - Why manual: keyless signing, attestations, the App token and GHCR permissions run only on GitHub, on `main`; the dry run does not cover them. Expect to fix something forward on a new branch.
  - Steps:
    1. Merge 6a (the overlay holds all-zero `# bootstrap` digests; `gitops-verify` verifies nothing yet). Watch the `CI` run on `main`: jobs `ci`, `cluster-e2e`, then the `supply-chain` job, which calls `supply-chain.yaml` with `publish`, `bump-digests` and `open-digest-pr`. If one fails, fix forward on a new branch (do not edit `main` directly); a failed `publish` leaves unsigned digests in GHCR, which nothing references.
    2. After `publish` succeeds: Your profile, Packages. For each of `shop/api`, `shop/web`, `shop/keycloak`: open the package, Package settings (right-hand side), check it is connected to `alui07/shop` (connect it there if not), then at the bottom under Danger Zone, Change visibility, Public, type the package name and confirm. This cannot be undone. New packages start private even in a public repository, and kind pulls anonymously.
    3. Open the digest pull request from branch `gitops/bump-images` (title "Deploy <source commit>", label `gitops`). Its `gitops-verify` check may have failed or been skipped while packages were private: re-run it (Actions, the failed run, Re-run failed jobs) now that they are public. It must be green.
    4. Locally, on the pull request's branch with `origin/main` fetched, run `make verify-images OVERLAY_FILE=deploy/k8s/overlays/gitops/kustomization.yaml` (a repo-relative path; needs network; prints no secrets). It must pass: signature, provenance and SBOM for all three images, one commit.
       If the host Docker config has `credsStore: desktop.exe` (Docker Desktop on WSL), the cosign container cannot run that helper and the command fails on credentials. The packages are public, so no credentials are needed: `mkdir -p build/first-run/docker && echo '{}' > build/first-run/docker/config.json && DOCKER_CONFIG=$PWD/build/first-run/docker make verify-images OVERLAY_FILE=deploy/k8s/overlays/gitops/kustomization.yaml`.
    4b. Confirm the signing identity claims: `cosign verify` on one pushed digest (with `--certificate-identity https://github.com/alui07/shop/.github/workflows/supply-chain.yaml@refs/heads/main --certificate-oidc-issuer https://token.actions.githubusercontent.com --certificate-github-workflow-repository alui07/shop --certificate-github-workflow-ref refs/heads/main --certificate-github-workflow-trigger push`, using the pinned cosign image through `make`). `make verify-images` does this; if it fails on the ref or trigger, the reusable workflow's certificate carries different caller claims than assumed: record the actual values in ADR 0014 and fix the flags. Keep the repository flag: the certificate SAN is the same for any repository that calls the public workflow, so only the repository claim ties a signature to `alui07/shop` (A33).
    5. Check the diff: only the three `digest:` lines, `# source-commit:` and the removal of `# bootstrap`. Open the commit link and compare link in the description. Approve and merge as the owner. (The App cannot approve its own pull request.)
    6. Confirm the merge's `CI` run: `publish` is skipped or a no-op (only the gitops overlay changed), so no new pull request appears.
  - Expected: `cosign verify` and both attestation checks pass on the pushed digests; the digest pull request merges; no second pull request follows. If `cosign verify-attestation` cannot find the `actions/attest` bundles (brief spike S1), the fix is verification with `gh attestation verify`; record it in the brief's amendments.

- [ ] **First two-platform publish on `main` (slice 7a-1)**
  - Why manual: the Arm runner, the real index, `actions/attest` on it and admission of it happen only after the merge; the dry run uses a stand-in second platform.
  - Steps:
    1. Watch the `CI` run on `main` after the merge: both `publish` legs, then `index`, `bump-digests` and `open-digest-pr`.
    2. For each of `api`, `web` and `keycloak`, run `docker buildx imagetools inspect ghcr.io/alui07/shop/<name>:sha-<merge commit>`.
    3. On the pull request "Deploy <merge commit>", wait for `gitops-verify` and `cluster-e2e`, then merge it.
    4. On a fresh kind cluster (`make cluster-up gitops-up admission-up`), run `make gitops-status admission-check`.
  - Expected: every index lists `linux/amd64` and `linux/arm64`; both checks pass on the pull request; after the merge the shop is synced on the new digests and `admission-check` passes. If `actions/attest` or policy-controller rejects the index, fix forward and record it in the slice 7 brief's amendments.

- [ ] **Rotate the App key on suspicion (slice 6a)**
  - Why manual: it is an account setting.
  - Steps: open the App's settings, Private keys, generate a new key, replace secret `GITOPS_APP_PRIVATE_KEY` in environment `gitops-bot`, then delete the old key on the App page. Review the App page's key usage and the repository's recent branches and pull requests for anything the App opened that you did not expect. Close such pull requests.
  - Expected: only the new key is listed and `open-digest-pr` still works on the next `main` run.

## Argo CD loop and release (slice 6b)

- [ ] **Settings: "Require branches to be up to date before merging" on the `main` ruleset (D81, threat model R91, R94)**
  - Why manual: repository setting. Without it, two pull requests that each add `V11__...sql` both pass `make migration-lint` and break Flyway on `main`, and `gitops-verify` can check a head that differs from the merge result.
  - Steps: Settings, Rulesets, the `main` ruleset, "Require status checks to pass", tick "Require branches to be up to date before merging" (wording not checked against docs.github.com). Digest pull requests are force-updated on every publish, so this costs nothing there.
  - How to check: open a pull request whose base is behind `main`; the merge button asks to update the branch first.
  - Expected: a stale pull request cannot merge until updated and re-checked.

- [ ] **Argo CD in kind, before the 6b merge (anonymous read-only, refusals, round trip)**
  - Why manual: it needs a cluster, a browser and a person reading the UI. Not run in CI (memory).
  - Steps:
    1. `make cluster-up`. While the 6b files are uncommitted, `make gitops-up` refuses (the files it applies from the working tree have changes), so use `make gitops-up GITOPS_ALLOW_DIRTY=1`. This skips the clean-tree refusal, prints a warning with the dirty paths, and is for before the merge only (`GITOPS_TRUST_PATHS` is an `override` variable and cannot be set on the command line). Expect "Application shop: Synced Healthy" within 15 min and a memory line under 640 MiB (about 480 MiB measured). Then `make gitops-status`.
    2. Anonymous read-only, through a port-forward (the route needs the merged overlay): `make kubectl ARGS="-n argocd port-forward svc/argocd-server 8080:80"` in another shell and open http://127.0.0.1:8080. The `shop` application and its resource tree show; sync, delete and pod logs are refused with 403 (UI: the action fails with "permission denied"); the resource tree has no Secret.
    3. Refusals: `make deploy` fails with "run make gitops-down first"; `make obs-up` fails with "Argo CD is installed ... ALLOW_BOTH=1".
    4. `make cluster-e2e` passes on the Argo-deployed stack.
    5. `make gitops-down`, then `make deploy` works (the leftovers have the same values). On a cluster that ran `make deploy`, `make gitops-up` refuses ("make deploy applied this stack"); `make cluster-down cluster-up` first.
  - Expected: all as listed. Note that `gitops-down` before 6b merges also deletes both CNPG Clusters, because `main`'s overlay does not yet carry the `Delete=false` annotation (a scratch cluster loses its data).

- [ ] **After the 6b merge: checks that need the merged overlay and trust files**
  - Why manual: before the merge `main`'s overlay has no `argocd` listener entry, so the route is `NotAllowedByListeners`, and the trust files are uncommitted.
  - Steps:
    1. `make gitops-up` without `GITOPS_ALLOW_DIRTY`. The real clean-tree check must pass (no output about uncommitted changes, no warning that the files differ from `origin/main`).
    2. Route (M4, M43, M45, M48, Q1). Expected output per line: `200`, `200`, then `404` for lines 3 to 7, `404` for the encoded and odd paths, and `200` with exit status 28 for the two streams (`curl -m 25` ends by timeout while the stream is still open; a stream that closes before 25 s means the Envoy request timeout is back). Line 3 must be 404, not 200: the route rules must beat `PathPrefix /` (Q1).
       ```
       curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept: text/html' http://argocd.localhost:8088/
       curl -s -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8088/api/v1/applications/shop/resource-tree
       curl -s -o /dev/null -w '%{http_code}\n' 'http://argocd.localhost:8088/api/v1/applications/shop/manifests?revision=HEAD'
       curl -s -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8088/api/v1/applications/shop/revisions/HEAD/metadata
       curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/grpc-web+proto' --data-binary '' http://argocd.localhost:8088/application.ApplicationService/GetManifests
       curl -s -o /dev/null -w '%{http_code}\n' -X POST http://argocd.localhost:8088/api/v1/applications/shop/sync
       curl -s -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8088/api/v1/repositories
       curl -s -L -o /dev/null -w '%{http_code}\n' --path-as-is 'http://argocd.localhost:8088/api/v1/applications/shop%2Fmanifests'
       curl -s -L -o /dev/null -w '%{http_code}\n' --path-as-is 'http://argocd.localhost:8088/api/v1/applications/shop%2fmanifests'
       curl -s -o /dev/null -w '%{http_code}\n' --path-as-is 'http://argocd.localhost:8088/api/v1/applications/%2e%2e/manifests'
       curl -s -o /dev/null -w '%{http_code}\n' --path-as-is 'http://argocd.localhost:8088//api/v1/applications/shop/manifests'
       curl -s -o /dev/null -w '%{http_code}\n' --path-as-is 'http://argocd.localhost:8088/api/v1/applications/shop/./manifests'
       curl -s -m 25 -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8088/api/v1/stream/applications
       curl -s -m 25 -o /dev/null -w '%{http_code}\n' http://argocd.localhost:8088/api/v1/stream/applications/shop/resource-tree
       ```
       The two `-L` lines follow the gateway's 307 (it redirects an encoded path to the unescaped one, M45) and must end in 404 (without `-L` they show 307).
       Also run `kubectl get httproute argocd -n argocd` through `make kubectl` and check it is `Accepted` by the `shop` Gateway, and open the UI: the application list, the resource tree and events work; the manifest, diff and revision pages may error (accepted, M43). The M4 result (anonymous render of any revision through a port-forward, no gateway) is in ADR 0014; the route is the only barrier, and a port-forward bypasses it.
    3. A25: `make kubectl ARGS="-n shop get cluster.postgresql.cnpg.io shop-db -o jsonpath={.metadata.annotations}"` shows `argocd.argoproj.io/sync-options: Prune=false,Delete=false`; after `make gitops-down`, `make kubectl ARGS="-n shop get cluster.postgresql.cnpg.io"` still lists `shop-db` and `keycloak-db`.
    4. Q3 round trip: `make gitops-down`, then `make deploy`. Both CNPG Clusters must stay (`make kubectl ARGS="-n shop get cluster.postgresql.cnpg.io"` lists `shop-db` and `keycloak-db`) and `make deploy` must finish without a server-side-apply field conflict on them (the Clusters keep `argocd-controller` managed fields and `deploy` re-applies them as `shop-deploy`; the rendered specs are equal apart from the annotation). Then `make cluster-down cluster-up` before the next `gitops-up`.
    5. `ALLOW_BOTH=1`: with Argo CD installed, `make obs-up ALLOW_BOTH=1` proceeds (check the node's memory with `docker stats shop-control-plane --no-stream`; then `make obs-down`).
  - Expected: all as listed.

- [ ] **First real pull request through the Argo CD trust, route and settings step in `gitops-verify`**
  - Why manual: the step runs the base's `make gitops-trust-check` and `make argocd-config-check` (with the head's four Argo CD pins, checked by `head-argocd-pins.sh` and resolved in the registry) on the head's `deploy/gitops/` files, `argocd-values.yaml` and `argocd-config.expected.yaml` (M50), then writes the base-to-head `argocd-config-diff` to the job summary. It runs only in the pull request context, and it is skipped with a notice while the base is a pre-6b tree, so the 6b pull request itself never runs it; the first real run is the first pull request after 6b merges. `supply-chain-test` does not cover it.
  - Steps: open the next pull request after the 6b merge (a digest pull request qualifies) and read the `gitops-verify` log. If a local `make verify-images` fails on credentials (`credsStore: desktop.exe` on Docker Desktop for WSL), use the empty `DOCKER_CONFIG` workaround from the first-run steps above.
  - Expected: the step runs (no skip notice), prints no `gitops-guard:` error and passes. Throwaway pull requests that loosen `project.yaml` (a `*` in `namespaceResourceWhitelist`), put `[^/]+` in the route, or add a line to `argocd-values.yaml` that changes a rendered ConfigMap without updating `argocd-config.expected.yaml`, put `{{` in the values (also as `\x7b\x7b`), lower an Argo CD pin below the base's, or give a pin a tag that does not match its digest, each fail that step. A pull request that changes the values and regenerates the expected file (`make argocd-config-update`) passes, and the job summary shows the expected-file diff the reviewer must approve.

- [ ] **Argo CD demo: a merged digest pull request reaches the cluster (after the 6b merge)**
  - Why manual: it needs a real digest pull request on GitHub.
  - Steps: the 6b merge changes code, so `main` publishes and opens a digest pull request. With `make gitops-up` running, note `make gitops-status`. Merge the digest pull request as the owner. Within about 60 s `make gitops-status` shows the new revision `Synced`; wait up to 5 min for the rollout and for it to print "shop Deployments match the images Argo CD rendered; rollouts complete". Open http://argocd.localhost:8088: `Synced` and `Healthy`. Run `make gitops-down` and check both CNPG Clusters remain.
  - Expected: the three shop images match the overlay's digests; the UI is read-only. Save evidence under `build/reports/slice-6b/demo/` and record the result in `docs/plans/STATUS.md`.

- [ ] **The digest commit is signed and authored by the App (D80, R12)**
  - Why manual: it needs a real pull request on GitHub.
  - Steps: on the first digest pull request after 6b, open its Commits tab.
  - Expected: the commit shows "Verified" and the App (`<app-slug>[bot]`) as author, not the owner. If not, `sign-commits` did not take effect: record it and fix forward.

- [ ] **Bump Argo CD (chart and image together, by hand; M15)**
  - Why manual: Renovate is disabled for `quay.io/argoproj/argocd` (quay.io gives no release dates for the 7-day age gate); the chart comes from Renovate in the "gitops platform" group.
  - Steps: when Renovate proposes a new `ARGOCD_CHART_VERSION`, check it is at least 7 days old. Set `ARGOCD_IMAGE` in `deploy/versions.mk` to the chart's `appVersion` tag and its manifest-list digest (`docker buildx imagetools inspect quay.io/argoproj/argocd:<tag>` through a container). Set `ARGOCD_CHART_SHA256` to the `digest` of that version in the argo-helm `index.yaml` (Renovate cannot update it), and check `make argocd-chart` accepts it. Run `make argocd-config-update` and review the printed diff of `deploy/gitops/argocd-config.expected.yaml` (the render sha always changes; the ConfigMap data and object lines should not change unless the chart did; `argocd-config-check`, part of `make lint`, fails without this). Commit versions and expected file in the same pull request. Then `make cluster-up gitops-up gitops-status gitops-memory` and `make cluster-e2e`. A Renovate chart pull request needs the same update (digest by hand) before it merges; so do Redis image and `k8s-tools` Helm bumps, which also change the render.
  - Expected: `Synced`/`Healthy`, images match, memory under 640 MiB. Check `argo-helm`'s release notes for changed defaults (reconciliation timeouts, RBAC, new components).

## Admission (slice 6b)

- [ ] **Admission on, then the break-glass (needs `make gitops-up`)**
  - Why manual: it needs a cluster, time and network manipulation. Not run in CI.
  - Steps:
    1. `make gitops-up admission-up admission-check` (before the 6b merge add `GITOPS_ALLOW_DIRTY=1` to `gitops-up`). `admission-check` must pass: the api digest is admitted, a pod of a public image without a shop attestation, a wrong-repository policy and a wrong-subject policy are denied with the reason in the message, the pinned third-party images are admitted and an unlisted image is denied. `admission-up` refuses if namespace `shop` lacks `policy.sigstore.dev/include=true`.
    2. Hard-refresh the Application and confirm `Synced`/`Healthy` with no pod restarts (criterion (e): see the next item).
    3. GHCR outage (optional): give the policy-controller webhook pod a `hostAliases` entry that sends `ghcr.io` to 127.0.0.1. A dry-run Pod of an overlay image is then denied within a few seconds with a connection error, a pod of a pinned static image (Valkey) is still admitted, and after a hard refresh Argo CD shows `Unknown`/`ComparisonError` with `Healthy` health and running pods untouched. Remove the alias (restart the webhook, or `make admission-down admission-up`): `Synced`/`Healthy` returns within about a minute.
    4. `make admission-down` (break-glass, about 3 min). Afterwards namespace `cosign-system`, the CRDs `clusterimagepolicies.policy.sigstore.dev` and `trustroots.policy.sigstore.dev`, and the webhook configurations `policy.sigstore.dev`, `validating.clusterimagepolicy.sigstore.dev` and `defaulting.clusterimagepolicy.sigstore.dev` are gone, and Argo CD is `Synced`/`Healthy`.
    5. `make gitops-down` removes the `include` label from namespace `shop`, but it does not remove admission; run `make admission-down` before or after it.
  - Expected: all as listed. The webhook timeout is 30 s (`deploy/admission/values.yaml`); the default of 10 s makes Argo CD's server-side diff fail because verifying keycloak's images takes about 11 s.

- [ ] **Repeat criterion (e) after an Argo CD or policy-controller bump**
  - Why manual: it needs 15 minutes of watching a live cluster; there is no make target.
  - Steps:
    1. `make cluster-up gitops-up admission-up admission-check`. Record `make kubectl ARGS="-n shop get pods"` (restart counts).
    2. For 15 minutes, every 3 minutes: `make kubectl ARGS="-n argocd annotate --overwrite application/shop argocd.argoproj.io/refresh=hard"`; then, about every 30 seconds, `make kubectl ARGS="-n argocd get application shop -o jsonpath='{.status.sync.status} {.status.health.status} {.status.conditions[*].type}'"`.
    3. After the 15 minutes, `make kubectl ARGS="-n shop get pods"` again.
    4. Search the logs for `deadline` and `timed out`: `make kubectl ARGS="-n cosign-system logs deploy/policy-controller-webhook"` and `make kubectl ARGS="-n argocd logs deploy/argocd-application-controller"`.
  - Expected: every sample is `Synced Healthy` with an empty condition list, restart counts are unchanged, and the log searches find nothing (startup lines about `webhook-certs` and `ca-cert.pem` in the Argo CD controller log are normal). If a `ComparisonError` appears, check `cosign.webhookTimeoutSeconds` first.

## Cloud overlay and obs policies (slice 6c)

- [ ] **`obs` NetworkPolicies with the stack running**
  - Why manual: CI has no obs stack (D92), and the Prometheus rule for the API-server proxy depends on the host-to-pod path, which bypasses Calico on single-node kind.
  - Steps: `make cluster-down cluster-up deploy` (a fresh cluster, because Calico and Envoy Gateway are now pinned by digest), then `make obs-up deploy OVERLAY=obs`, `make obs-check`, `make obs-alerts`, `make cluster-e2e` and `make obs-memory`. Open http://grafana.localhost:8088 and open the "Shop API" dashboard.
  - Expected: the obs block of the NetworkPolicy test passes; `obs-check` finds every metric; Grafana shows data from all three sources (metrics, logs, traces); `make cluster-pins-check` passes. If `obs-check` cannot reach Prometheus, the API-server-proxy rule is the first suspect.

- [ ] **Cloud overlay renders and its guard bites**
  - Why manual: nothing applies the overlay, so the only evidence is the guard.
  - Steps: `make k8s-cloud-guard cloud-guard-test`. Open `build/cloud-guard/cloud.yaml` and read the Gateway listeners, the `ExternalSecret` list and the two egress policies once, against `docs/cloud-guide.md`.
  - Expected: both targets pass; the render has no `Secret`, no `Mailpit` and no `:dev` image, and every shop image carries a digest.

- [ ] **Before using the overlay for real**
  - Why manual: the template values are placeholders (`docs/cloud-guide.md`, "Template values to replace").
  - Steps: replace them, run `make k8s-cloud-guard`, then work through the guide's first-run checks on a staging cluster.
  - Expected: every check passes; record the External Secrets and cert-manager versions you installed, with the date.

## Public server (slice 7)

The server steps for slice 7b are in [the server runbook](../../docs/server-runbook.md). Tick them there as you go.

- [ ] **Required checks on `main`**
  - Why manual: it is a repository setting that only the owner can change.
  - Steps: in the ruleset for `main`, add `public-e2e` once the job has run on a pull request, and confirm `gitops-verify` is listed.
  - Expected: both are required. The server has no admission control, so `gitops-verify` is the signature check.

- [ ] **Argo CD deploys `overlays/public` from `main` on local k3s (once, after 7a-2 merges)**
  - Why manual: it needs `main` to hold the overlay, and CI must test the pull request's own files, not `main`'s. Not run yet.
  - Steps: from a clean checkout of `main`, run `make public-up`. `platform.sh --application` refuses the `example.com` name, so apply the Application by hand, in this throwaway cluster only: `docker exec -i shop-public kubectl patch --local -f - --type merge -p '{"spec":{"source":{"path":"deploy/k8s/overlays/public"}}}' -o yaml < deploy/gitops/application.yaml | docker exec -i shop-public kubectl apply --server-side --field-manager=shop-deploy -f -`. Watch `docker exec shop-public kubectl -n argocd get application shop` until `Synced` and `Healthy`. Seed the stock with `make -s --eval='one: ; $(PUBLIC_RUN) sh deploy/server/seed-stock.sh' one`, then run `make public-e2e PUBLIC_IMAGES=published` and `make public-down`.
  - Expected: Argo CD syncs the overlay with the GHCR digests and every check passes.

- [ ] **Real server, tunnel, certificate and uptime check (7b)**
  - Why manual: it needs the Oracle account, the server, the domain and the owner's machine.
  - Steps: work through [the server runbook](../../docs/server-runbook.md) from "What you need first".
  - Expected: every check in the runbook passes. Record the reboot time, the rebuild time and the memory use in `docs/plans/STATUS.md`.

## Recurring

- [ ] **Content Security Policy in browser dev tools, on the built image**
  - Why manual: e2e checks for violations, but only a person sees what a real browser reports. The Vite dev server (`make dev`) does not enforce the CSP, so it cannot be used for this.
  - Steps: run `make build`. Start the built web image on a loopback port: `docker run --rm -p 127.0.0.1:8081:8080 shop/web:dev` (the web image listens on 8080). Open http://127.0.0.1:8081, then open dev tools: Network, click the document request, and read the response headers (`Content-Security-Policy`, `X-Content-Type-Options`, `Referrer-Policy`, `X-Frame-Options`, `Cross-Origin-Opener-Policy`, `Permissions-Policy`; no `Strict-Transport-Security`). Open the Console and reload, and click through `/status` and a deep link such as `/products/x`. Optionally request a missing file, `/assets/missing.js`, and expect a 404 and not the app page.
  - Expected: all headers present, no CSP violation messages in the Console. Stop the container with Ctrl+C.
  - What this does and does not show: it proves the built image sends the policy and that the page loads under it. This container has no API behind it (the web image does not proxy `/api`), so catalog data requests fail and the app shows its error state; that is expected here and exercises only the error screen. The data flows under the CSP are covered by `make e2e`, whose stack publishes no ports. To see catalog pages under the CSP in your own browser use the kind cluster (see Kubernetes (kind) below).

- [ ] **Catalog with keyboard only (each time the UI changes)**
  - Why manual: axe cannot judge whether the tab order and focus feel right.
  - Steps: with `make dev` running (wait for the API; check `make logs`), open http://localhost:5173 and use only the keyboard. Tab to "Search products", type a word, press Enter. Tab to "Category" and "Sort by" and change them with the arrow keys. Tab through the product cards, open one with Enter, and return. Tab to the pagination links and use Next and Previous.
  - Expected: every control is reachable in a sensible order, focus is always visible, results and the URL update, and nothing needs a mouse.

- [ ] **Search with partial words shows the documented limit**
  - Why manual: it confirms the known limit in `docs/adr/0003-catalog-data-and-api.md` still matches behaviour and the UI copy.
  - Steps: with `make dev` running, search for a whole word that appears in a product name, then for the first few letters of it only (for example `lam` instead of `lamp`), then for a misspelling.
  - Expected: the whole word finds products; the partial word and the misspelling find nothing and show "No products match". If partial words start matching, update the ADR and the README's known limits.

- [ ] **Keyboard and screen-reader pass (each time the UI changes)**
  - Why manual: axe-core covers only part of WCAG, and the `role="alert"` announcement of "API unavailable" cannot be verified without assistive technology.
  - Steps: with `make dev` running, use only the keyboard to reach everything interactive on the catalog, a product page and http://localhost:5173/status. Turn on a screen reader (NVDA, VoiceOver or Orca), open http://localhost:5173/status and stop the API with `make api-stop`. Start it again with `make api-start`.
  - Expected: focus order is logical and visible, and on `/status` the screen reader announces "API unavailable" without moving focus.

- [ ] **One non-Chromium browser smoke (before a release)**
  - Why manual: the e2e suite runs Chromium only.
  - Steps: with `make dev` running, open http://localhost:5173 in Firefox and in Safari or WebKit if available. Search, filter, sort, change page and open a product. Open http://localhost:5173/status. Run `make api-stop`, watch `/status`, then reload the catalog. Run `make api-start`, watch `/status` again, and press "Try again" on the catalog.
  - Expected: the catalog and product page behave as in Chromium. With the API down, `/status` shows "API unavailable" and recovers on its own once the API is back; the catalog shows "Something went wrong" and recovers when "Try again" is pressed.

- [ ] **Release checks**
  - None yet. Add items here when a release process exists.
