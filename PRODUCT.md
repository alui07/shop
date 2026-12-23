# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

- **Shoppers (primary for design):** people browsing home goods (kitchen, garden, home office, outdoor, lighting). They search, filter, compare, add to cart, check out and track orders. The store should feel believable to them.
- **Admins:** manage products and stock and read the audit log (`/admin`, `/admin/audit`).
- **Portfolio reviewers (secondary):** hiring managers and engineers judging the build. They judge the craft by how real the store feels, so there is no portfolio framing in the shopper UI.

## Product Purpose

An ecommerce store built as a portfolio project for full-stack and platform skills. Visitors browse a seeded catalog. Customers register, fill a cart, check out, pay on a fake payment page and get a confirmation email. Admins manage the catalog and stock. Success means a shopper can complete every flow without friction, and a reviewer sees production-grade quality.

## Positioning

Open decision. No market position or brand claim yet; do not invent one.

## Operating Context

- Routes: `/` catalog (search, category, sort and page in the URL), `/products/$slug`, `/cart`, `/checkout`, `/fake-psp/$token` (fake payment provider), `/orders`, `/orders/$id`, `/admin`, `/admin/products/new`, `/admin/products/$id`, `/admin/audit`, `/status`.
- Sign-in and registration happen on Keycloak's own pages and origin, outside the web app.
- Confirmation emails go to Mailpit.

## Capabilities and Constraints

- Stack in place: React 19 SPA, TypeScript, TanStack Router and Query, shadcn/ui on Tailwind v4, Vite 8; Spring Boot API.
- Every web change needs 100% coverage (lines, branches, functions, statements) in Vitest, and the Playwright e2e suite must stay green. The only excluded files are `src/routeTree.gen.ts` and `src/components/ui/**`.
- The built web image serves a strict CSP: every source is `'self'`, so no inline styles or scripts and no third-party fonts, images or CDNs. Fonts and images must be self-hosted. Changing the CSP is a security decision (`docs/adr/0004-web-security-headers.md`).
- Prices are stored as integer minor units plus a currency.
- Payment is fake, and the payment page must not look like a real provider's page.

## Brand Commitments

The store is called **Pell & Marsh** (owner decision 2026-12-22; invented, not trademark-checked).

The look is the category standard played straight: white ground, one photo banner, neat product grid. It should sit alongside IKEA and Muji in quality without copying their branding.

## Evidence on Hand

- Seeded catalog: `services/api/src/main/resources/db/seed/R__seed_catalog.sql`. Pictures for the seeded products are in `apps/web/src/assets/products` (sources in its `SOURCES.md`); a product without one shows `ImagePlaceholder`.
- No real testimonials, reviews, pricing claims or press. Do not fabricate any.

## Product Principles

1. Shopper first: every flow should feel like a real store.
2. Let the craft show through quality, not through portfolio framing in the UI.
3. Accessibility and security constraints are not negotiable for visual ideas.

## Accessibility & Inclusion

WCAG 2.2 AA, enforced by axe checks in the Playwright suite (`wcag2a`, `wcag2aa`, `wcag21aa`, `wcag22aa`).
