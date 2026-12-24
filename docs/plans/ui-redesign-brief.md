# Shopper UI redesign (branches `ui-1-storefront`, `ui-2-purchase`, both from `main`)

Written 2026-12-22 from the code on `main` at `fb905e4`.

## Owner decisions (2026-12-22)

- Skills: `impeccable` leads; then `jk:better-ui`, `jk:better-layout`, `jk:better-writing`, `jk:better-accessibility`; then `emil-design-eng`, `animate`, `break-ui`, `mobile-native`.
- Look: "The usual", the category standard played straight: white ground, one photo banner, neat product grid. Quality bar: IKEA (scannable, practical) and Muji (quiet, plain). Do not copy their branding.
- Store name: **Pell & Marsh** (invented; no trademark check done).
- Product pictures: free-licence photos, self-hosted.
- Scope: shopper flow. Admin and status pages inherit colors and type and keep their layout.
- A polished result would feel wrong if it were hard to shop or too playful.

## Goal

A shopper can find, compare and buy without friction in a store that looks real. No behavior, API or security change except where listed here.

Out of scope: API and database changes, a product image upload, stock levels in the catalog, dark mode, Keycloak page themes, admin layout, renaming internal identifiers (`Shop-Signature`, `dev.shop`, the `shop` namespace and realm id), changes to the CSP.

## Constraints from the code

| Fact | Where |
|---|---|
| CSP is `'self'` for every source: no `data:` images or fonts, no inline styles or scripts | `apps/web/security-headers.conf` |
| Vite inlines assets under 4 KiB as `data:` URIs by default, which that CSP blocks (https://vite.dev/config/build-options, read 2026-12-22) | `apps/web/vite.config.ts` has no `assetsInlineLimit` |
| Only `/assets/` gets immutable caching and a real 404; other paths fall back to `index.html` | `apps/web/nginx.conf` |
| `ProductSummary` and `ProductDetail` have a category; `CartLine` and `OrderLine` have only `productSlug` and `name`. No image field exists | `apps/web/src/api/schema.d.ts` |
| 60 seeded products in 6 categories; admins can add more | `R__seed_catalog.sql` |
| Specs find elements by role, label and text: product cards are the only `article`s on the catalog, `data-testid="price"` holds the price, `h1` contains "Products" | `tests/e2e/specs/support/catalog.ts` |
| `admin.spec.ts` expects exactly one `search` landmark on `/admin` | lines 12-13 |
| `product.spec.ts:15` expects one exact "Kitchen" on the product page | |
| 100% coverage, axe WCAG 2.2 AA, files under 500 lines | `CLAUDE.md` |

## Design

**Tokens** (`src/index.css`). Ground white, ink `#1b1f23`, quiet surface `#f1f3f4`, hairline `#e3e6e8`, secondary text `#5a6268`; the primary action is solid ink. Input borders keep at least 3:1 contrast. Semantic colors only for success, warning and error, always with text. Radii: 8px controls, 10px pictures, 14px banner. Tabular numerals for prices in columns.

**Type.** Figtree variable (OFL 1.1), self-hosted as a Latin woff2 in `src/assets/fonts/` with its licence file, `font-display: swap` and a metric-matched local fallback. Inter-like system fallback after it. Scale: 14, 16, 18, 22, 28, 40 to 54px (banner only).

**Header.** Row 1: wordmark, search, Orders, account, Cart with count. Row 2: "All products" and the six categories, from `categoriesQuery`, linking to `/?category=<slug>`, current one marked with `aria-current` and more than color. On small screens search takes its own row and the categories scroll sideways. A failed categories request hides the links silently. On `/admin` the header has no shopper search or categories. "Status" moves to the footer.

**Search.** The form moves from the catalog to the header and works on every shopper page: submit goes to `/` with `q`, keeping `category` and `sort` only when already on the catalog. The whole-word hint moves to the empty result, where it helps.

**Catalog.** With no query, category, sort or page: a photo banner (paragraph text plus a link to a category), then `h1` "All products". Otherwise no banner, and `h1` is "<Category> products" or `Products matching "<q>"`. All contain "products", which the specs rely on. A toolbar shows the result count, the Category select and Sort by. Cards: 4:3 picture, name, category, price; 4, 3 and 2 columns. No add-to-cart on cards.

**Product page.** Large picture, name, category, price, description, quantity, full-width "Add to cart". After adding, the confirmation includes a "View cart" link. No delivery, review, stock or discount claims, because the API has none.

**Cart, checkout, order.** Lines with thumbnail, linked name, unit price, quantity, total, Remove; a summary panel (sticky on wide screens) with the total and one primary action. Orders become a list that needs no sideways scroll at 320px. Order status is a labelled badge. "Reserved until" is prominent while payment is due.

**Fake payment page.** Deliberately a different, plain look with the test notice first. It must not look like a real provider or like Pell & Marsh.

**Pictures.** `src/assets/products/<slug>-400.webp` and `-800.webp`, resolved at build time by `import.meta.glob` (eager, `?url`) in `src/lib/productImages.ts`. `<ProductImage>` renders `srcset`, `sizes`, `width` and `height`; the first row loads eagerly, the rest lazily. A slug without a picture gets a neutral placeholder with a drawn category-independent icon. Alt text is empty where the name is adjacent, and the product name on the product page. Budget: 40 KB at 400px, 110 KB at 800px, 7 MB in total. `src/assets/products/SOURCES.md` records source URL, author and licence per file. No visible brand logos, no identifiable faces.
Rejected: a database image column (API, contract, admin and migration work for static demo data); `public/` (no hashing, a missing file returns HTML with 200); hotlinking (CSP).

**Motion.** Press feedback on buttons (scale 0.97, 120 to 160 ms), a cart-count change on add, and a short confirmation reveal. CSS transitions only, ease-out, transform and opacity, nothing on page load, nothing under `prefers-reduced-motion` except opacity. No new dependency. Hover styles only for `(hover: hover)`.

**Copy.** jk:better-writing pass. Keep the strings the specs match unless this brief names the change, and update the spec in the same task when one changes.

## Tasks

### PR 1, `ui-1-storefront`

| Task | Owns |
|---|---|
| T1 web foundation, header, catalog, product page | `apps/web/**` except `src/assets/products/**`; includes unit tests, `assetsInlineLimit: 0`, name in titles, header, footer, `index.html` |
| T2 e2e | `tests/e2e/**`: name, Status in footer, header search and categories, banner, picture loads without CSP violations, axe at 320px and 1280px |
| T3 photos | `apps/web/src/assets/products/**`; owner approves contact sheets first; T1 does not wait for it |
| T4 docs | `README.md`, `tests/README.md`, a new ADR `0016-storefront-pictures.md` |

### PR 2, `ui-2-purchase`

| Task | Owns |
|---|---|
| T5 cart, checkout, orders, fake payment | `apps/web/src/**` for those views and their tests |
| T6 realm name | `displayName` and `fromDisplayName` in `deploy/keycloak/shop-realm.json`, `make/cloud-env-lib.jq`, `deploy/k8s/testdata/cloud-guard/tree-cases.json` |
| T7 e2e and docs | `tests/e2e/**`, `README.md` |

After each PR's build: `break-ui` (long names, 200-character words, EUR 999,999.99, 0 and 20 cart lines, missing pictures), `mobile-native`, then the impeccable finish review. `DESIGN.md` and `.impeccable/design.json` are written at the end of PR 2. **The repo root file `DESIGN.md` needs the owner's approval.**

## Test plan

1. `make web-lint web-test web-build`
2. `make e2e E2E_ARGS="specs/catalog.spec.ts specs/product.spec.ts specs/accessibility.spec.ts specs/security-csp.spec.ts"`
3. `make -k ci`
4. `make cluster-up deploy cluster-e2e`
5. `make dev` and screenshots at 320, 768 and 1440px

## Risks and open questions

- R1 Photo source. Pexels has paused new API keys (https://www.pexels.com/api/, read 2026-12-22); StockSnap refuses automated requests; Wikimedia matches were poor; anonymous Openverse allows 10 searches a day but gave good CC0 results. Owner chose a registered Openverse key on 2026-12-22, CC0 only; T3 waits for the registration.
- R2 `import.meta.glob` with `?url` under Vitest and with `assetsInlineLimit: 0` is not yet tested here.
- R3 Header search and categories run on every shopper page, so unit tests that stub `fetch` strictly may see an extra `/api/categories` call.
- R4 `&` in the name: HTML title, Keycloak templates and mail headers must escape it correctly.
- R5 About 5 to 7 MB of pictures enter git history for good.

## Amendments (design challenge 2026-12-22, `build/reports/ui-redesign/challenge.md`; these override the body)

All findings accepted.

- **A1 (M1) Fake payment shell, in T1.** Every `/fake-psp/*` route renders without the store header and footer, and its title has no store name ("Fake payment provider"). `<main>` stays. The view itself is restyled in T5.
- **A2 (M2) Banner.** T3 also owns `src/assets/banner/`: `banner-1200.webp` (120 KB at most) and `banner-2000.webp` (260 KB at most), with a SOURCES entry. The text sits on a solid panel, never directly on the photo. With no banner file, the panel shows alone on the quiet surface.
- **A3 (M3) Pictures and coverage.** The lookup is a pure function over a passed file map, tested with a fake map; the glob is a thin caller. **PR 1 merges only after T3.** The e2e picture test uses `watering-can` and asserts `naturalWidth > 0`.
- **A4 (M4) Catalog heading.** One pure function in `src/lib`; the page title equals the `h1`. Long unbroken queries wrap.

  | URL state | `h1` |
  |---|---|
  | no `q`, no `category` (any page or sort) | All products |
  | category | `<Name> products` |
  | `q` | `Products matching "<q>"` |
  | both | `<Name> products matching "<q>"` |
  | unknown category | Products (with the empty state) |

  The banner shows only when `q`, `category`, `sort` and `page` are all absent.
- **A5 (M5) Current link.** "All products" is current only on `/` with no `category`; a category link is current when `category` equals its slug, whatever the other parameters. Exactly one category-row link is current on the catalog and none elsewhere; the wordmark never is. T2 scopes the "Kitchen" check in `product.spec.ts` to `main`.
- **A6 (M6) Search.** `SearchForm` stays for every `/admin/*` route, hint included. The header gets its own form sharing the input logic. It reads `q` only on `/`, and syncs its draft without remounting, so focus stays (minor 12).
- **A7 Budget.** 40 KB at 400px, 75 KB at 800px, 7 MB in total.
- **A8 Tokens.** Input border `#7f878d`. Define success, warning and error tokens, each at least 4.5:1 as text on white.
- **A9 Exact text.** `Total €25.00` stays one element with a space. Only the order status is a badge; the payment status stays a sentence.
- **A10 Realm name (T6) moves to PR 1.** In `tree-cases.json` change only the search half of each `sed`. The PR notes that an existing cloud realm keeps "Shop" (`--override false`).
- **A11 PR 2 branches from `main` after PR 1 is merged.** T5 splits `paymentRoute.test.tsx` (495 lines) before adding tests.
- **A12 Header at 320px.** The user name (truncated), Orders, Admin and Sign out stay visible without a menu, on their own wrapped row. Role gating is unchanged.
- **A13 Empty search in a category** offers "Search all categories".
- **A14 Failures.** Outside the catalog a failed categories request hides the links; on `/` it still shows the error page, as today.
- **A15 Banner link** points only to a category present in `categoriesQuery`; without one it is left out.
- **A16 Order lines** leave the product name unlinked, because `OrderLine` cannot tell whether the product still exists. Cart lines link.
- **A17 Font.** Record URL, version and SHA-256 beside the licence, and confirm the subset has the euro sign.
- **A18 Store name** is one constant used by header, footer and titles; `index.html` uses `Pell &amp; Marsh`.
- **A19 Hover** needs no work: Tailwind v4 already limits `hover:` to devices that hover. Narrow the button's `transition-all`.
- **A20 Glob form:** `import.meta.glob('...', { eager: true, query: '?url', import: 'default' })`. T1 proves it under Vitest first.
- **A21 Docs.** T4 removes the "no images yet" limit from `README.md`. T3 formats `SOURCES.md` with Prettier. T7 asserts the Keycloak page heading and mail sender name.
- **A22 Sort labels** are "Lowest price" and "Highest price": the old ones are cut off in the closed select at 320px.
- **A23 Phone header.** Below `sm`, Cart or "Sign in" sits on the wordmark row, outside the "Main" navigation.
- **A24 Banner picture** (replaces A2's sizes). The largest copy of the photo that could be downloaded is 1024px wide, so the files are `banner-640.webp` and `banner-1024.webp`, and the photo fills the area beside the text panel instead of lying behind it.
- **A25 Drawings.** Nine products had no usable free photo; the owner approved line drawings for them on 2026-12-22, stored as WebP like the photos and listed in `SOURCES.md`.
- **A26 Budget** (replaces A7's 800px limit): 95 KB at 800px, 7 MB in total. Actual total: 3.6 MB.
- **A27 Brand marks.** Marks on objects in the photos are cropped out or blurred. The readable book title page in `herb-scissors` stays: it is not a brand mark.

- **A28 Design files** (owner, 2026-12-23). `PRODUCT.md` and `.impeccable/config.json` are committed with PR 1. `DESIGN.md` is added to the repo root at the end of PR 2.
- **A29 Going back** (owner, 2026-12-23; a behaviour change on top of the brief). Browser Back restores the scroll position. "Back to products" returns to the category, search, sort and page the product was opened from (kept in history state, `/` otherwise). The category on a product page is a link.
- **A30 Phone first screen.** Below `sm` the banner keeps the photo beside the text at a smaller size (headline 28px, button 44px), so the first products show on a 390 by 664 screen. The category row fades at an edge that has more to scroll to, and brings the current category into view.

## PR 2 detail (2026-12-23, from the code on `ui-2-purchase` at `7684661`)

Extends "Cart, checkout, order" and "Fake payment page" above. A1 to A30 still apply. Presentation only: requests, retries, idempotency, polling, focus moves, role gates and router state stay as they are.

### Tasks

| Task | Owns |
|---|---|
| T5 | `apps/web/src/**` |
| T7 | `tests/e2e/**`, `README.md`, `tests/README.md`. Written against the names below while T5 runs; the browser run happens at integration |

T6 is done (A10). `DESIGN.md` comes last, from the finished code (A28).

### Shared pieces

- `LineItem`: a list item with a 4:3 thumbnail (72px wide, 96px from `sm`; `alt=""`, `sizes` to match, placeholder when there is no picture), then name and details, then amounts. Used by cart, checkout and order. Long names wrap anywhere; amounts never shrink or wrap inside a number and use tabular numerals.
- `SummaryPanel`: `bg-muted`, 14px radius, no border or shadow, one primary action at full width and 48px high. From `lg` it is a 22rem second column, `sticky`; below that it is stacked. No nested cards.
- `StatusBadge`: text on a tint with a tone per status: awaiting payment and refund pending use warning, paid uses success, cancelled, expired and refunded use neutral. New tokens `--warning-surface` and `--success-surface`; text at least 4.5:1 on them. The badge text alone is one element with exactly the `STATUS_LABELS` text, after a visually hidden "Status: ".
- `h1` on all these pages uses `font-[650]`, as the catalog does. Alerts share one bordered style.

### Pages

- **Cart.** Lines with a linked name, "€x each", a quantity select, the line total and Remove. The select's visible label is "Quantity" and its accessible name stays "Quantity of <name>"; Remove's accessible name becomes "Remove <name>". Below `sm` the controls sit under the name, beside the thumbnail or full width, with 24px minimum targets. The panel holds `Total €x` (A9) and Checkout. When a line is unavailable, the panel says why Checkout is off: "Change or remove the unavailable products to check out."
- **Empty cart** (cart and checkout): the current sentence and a "Browse products" link to `/`. No total and no Checkout button, which today show €0.00 and a disabled button.
- **Checkout.** Read-only lines (`<name> × <n>` stays one element) and a link "Edit cart" to `/cart`. The panel holds the total, "You pay after placing the order." and Place order. Problems stay above the lines and keep taking focus. No address, delivery or tax claims.
- **Orders.** A list replaces the table, newest first, labelled "Your orders, newest first". Each row holds the order link (text unchanged, whole row clickable, visible focus on the row), the badge, "<n> item(s)" and the total. No sideways scroll at 320px. No thumbnails, because `OrderPage` has no lines. The empty state gains "Browse products".
- **Order.** `h1` "Order" with the badge beside it, then the placed date and payment sentences. While payment is due, "Reserved until <time>" sits in a warning-tinted notice above everything else in the panel, then the total, Pay now (primary) and Cancel order (outline). The panel precedes the lines in the DOM, so on phones paying does not need a scroll past 20 lines; on wide screens it is placed in the second column. The lines hold no controls, so focus order is unaffected. A link "All orders" leads back to `/orders`. The line text order `× 2`, total, each stays (`checkout.spec.ts`).
- **Fake payment page.** The test notice comes before the `h1`: full width, dashed warning border, warning tint. System font instead of Figtree, square corners, no brand, padlock, card field or card logo. Amount, reference and session end stay single text elements. Pay and Decline are full width, 48px, stacked.

### Tests

- T5 first splits `paymentRoute.test.tsx` (A11) without changing assertions, then updates and adds unit tests; 100% coverage.
- T7 adds `purchase.spec.ts`-style checks where they fit the existing serial projects (at most 3 unpaid orders per customer): at 320 and 1280px, `/cart`, `/checkout`, `/orders`, one order awaiting payment and the fake payment page have no axe violations; at 320px none scrolls sideways; a seeded product's thumbnail loads in the cart (`naturalWidth > 0`); the empty cart links to the catalog; the unavailable-line sentence shows; the fake page shows the notice before the heading. It also asserts the Keycloak page heading and mail sender name (A21).
- Commands: `make web-lint web-test`, `make e2e-lint`, then `make -k ci`, screenshots with `verify-shop` at 320, 768 and 1440px, and `cluster-e2e`.

### Risks

- P1 Strict-mode text locators (`Paid`, `Cancelled`, `Awaiting payment`, exact) break if a second element carries the same text.
- P2 Playwright and Testing Library match the select's label by its text content, so the visually hidden half must stay inside the `label`.
- P3 Times stay in UTC with seconds, as today. Local times would suit shoppers better; open question for the owner.

### Amendments to the PR 2 detail (challenge 2026-12-23, `build/reports/ui-purchase/challenge.md`; these override it)

All findings accepted.

- **A31 (M1) Payment being confirmed.** While `confirming`, there is no badge, notice or action: "Payment is being confirmed." (`role="status"`) takes the badge's place and the panel holds the total only. `OrderDetails` renders the heading row once data exists; `OrderView` renders the plain `h1` while loading and on error. The badge is a sibling of the `h1`. A unit test proves no status label shows while confirming.
- **A32 (M2) E2e placement.** No new spec file. `checkout.spec.ts` covers cart, checkout and orders at both widths, the empty cart, the thumbnail, and the unavailable sentence in the existing admin test. `payment.spec.ts` covers the awaiting-payment order and the fake page at both widths, inside the decline test. Use `page.setViewportSize` and restore it. The seeded line is added through the API and removed before any order is placed.
- **A33 (M3) No empty state while placing.** The empty state shows only when not placing; placing with an empty cart shows `LoadingMessage` "Placing order". Tested with a held navigation.
- **A34 (M4) Why the button is off** (WCAG 4.1.3). The sentence sits in a `role="status"` container that stays mounted while the cart has lines, and the button's `aria-describedby` points at it. The same on checkout, where the existing sentence moves into the panel with its text unchanged. Both buttons stay `disabled`.
- **A35 (m1)** A cart line's name is a link only when `line.available`; an inactive product is also "unavailable" and its page does not exist.
- **A36 (m2) Orders list.** The link's stretched `::after` makes the row clickable and carries the focus outline. `role="list"` on the list. `<time dateTime>` stays inside the link.
- **A37 (m3) Fake page.** The system font is set on that branch's `<main>` in `__root.tsx`; its buttons pass `rounded-none`.
- **A38 (m4) Order messages.** Cancel errors, "Order cancelled" and Pay now errors sit in the panel directly above the actions. "Order cancelled" outlives the buttons.
- **A39 (m5)** Only the cart shows a €0.00 total and a disabled button when empty today; checkout already hides both.
- **A40 (m6)** `cartRoute.test.tsx` changes at line 65 (no Checkout on an empty cart) and at 122, 149, 170 and 185 ("Remove <name>").
- **A41 (m7)** `LabeledSelect` gets an optional visually hidden suffix with an explicit space before it; other callers are unchanged.
- **A42 (m8)** Below `sm`, checkout and order amounts sit under the name. DOM order: name, total, each.
- **A43 (m9)** The sticky panel's grid item is `self-start`.
- **A44 (m10)** `support/mailpit.ts` gains the sender. The sender name is checked on Keycloak's verification mail, and the store name on the Keycloak page by text, not as a heading.
- **A45 (m11)** T7 also owns `tests/manual/README.md`.
- **A46 (reviews 2026-12-23).** Checkout marks each unavailable line with the cart's "Not available in this quantity". The orders pagination shares the list's 48rem width. When reloading a loaded order fails, the alert sits between the heading row and the panel. On phones the cart line's quantity, total and Remove use the full row under the thumbnail. The sign-in, no-access and not-found panels use the same `h1` weight.
