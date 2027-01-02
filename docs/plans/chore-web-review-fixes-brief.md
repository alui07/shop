# Chore: web review fixes (branch `chore/web-review-fixes` from `main` at `f4332b0`)

## Goal

Two findings of the full-repo quality review of 2027-01-01, both in `apps/web/src`:

1. The admin product search says "Search matches whole words, not parts of words." The API matches any part of the product name, ignoring case (`ProductRepository.findAllPage` and `countAll`: `position(lower(:filter) in lower(p.name))`). Only `AdminProductsView` renders `SearchForm`, so the hint is always wrong.
2. `api/admin.ts` copies the shared error client: `AdminProblemError`, `toAdminProblemError` and `send` repeat `ProblemError`, `toProblemError` and `sendRequest` of `api/problemError.ts`.

Out of scope: the storefront's empty-result text in `ProductResults.tsx` (right, because the catalog search is full text), the status logic `toSubmitErrors` shares with `failureMessage`, the save flow `ProductForm` shares with `StockForm`, the order time format, the API.

## Design

1. `SearchForm`'s hint becomes "Matches any part of a product name." The layout and `aria-describedby` stay. A test on the admin products page finds the search box by its accessible description, so the hint and its link to the input are both covered.
2. Delete the three copies from `api/admin.ts`. `createProduct`, `updateProduct` and `setStock` call `sendRequest`; `ProductForm` and `StockForm` import `toProblemError` from `@/api/problemError`. Behaviour is the same except the error's `name` and `message`, which nothing shows or reads.
3. `admin.test.ts`: the writes keep the CSRF test, one test that a rejected write throws a `ProblemError` with the parsed problem, and the `Retry-After` to form message test. The tests of the deleted helpers go; `problemError.test.ts` must already cover an unreadable body, no answer, `Retry-After` parsing and `toProblemError`. Add there whatever is missing before deleting.

## Rejected

- **Re-exporting the shared names from `api/admin.ts`:** keeps two names for one thing.
- **Removing the hint:** the storefront search behaves differently, so an admin benefits from knowing.
- **Passing the hint as a prop:** `SearchForm` has one user.

## Tasks

One implementer (web), everything under `apps/web/src`.

## Test plan

`make web-lint web-test` (100% coverage), then `make ci`, then `make cluster-up deploy cluster-e2e` (app code changes). `grep -rn AdminProblemError apps/web/src` finds nothing.

## Risks

Low. A lost test case for the shared client would weaken coverage that the gate cannot see; the reviewer checks each deleted test has an equivalent.

## Amendments (challenge 2027-01-01, all four findings accepted; they override the body)

- **W1 (major).** The admin search also matches any part of the slug (`ProductRepository.java:82`, `:94`; `AdminProductListIT.filtersByNameOrSlugIgnoringCase`). The hint is "Matches any part of a product's name or slug."
- **W2.** `parseRetryAfter` loses its `export`: after the change only `problemError.ts` uses it. Remove the imports that become unused in `admin.ts`.
- **W3.** `problemError.test.ts` already has an equivalent of every test to be deleted, so it needs no additions.
- **W4.** The hint test goes in `apps/web/src/adminRoute.test.tsx` beside the other search tests, as `getByRole('searchbox', { name: 'Search products', description: '<hint>' })`. The storefront sentence in `ProductResults.tsx:16` and its assertion at `catalogRoute.test.tsx:195` are right and stay.
