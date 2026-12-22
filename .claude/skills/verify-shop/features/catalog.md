# Catalog browse and search

## Sub-features
- `/`: 12 products per page, category filter, sort, pagination; state in the URL (`?q=&category=&sort=&page=`, page 1-based).
- Search: whole words only (`kett` finds nothing), empty state `No products match`.
- `/products/$slug`: name, price, description; anonymous visitors see `Sign in to buy`.

## How to get to it (user POV)
Open the site; header `Products` link. Search box `Search products` with a `Search` button. Each
product card (`article`) links to its product page.

## Driving it with verify.sh
`verify.sh run catalog.cjs`. Proof: 12 cards on page one, `?q=kettle` shows exactly the Copper
Kettle, the product page shows `€59.00` and `Sign in to buy`, `api-product.json` matches.

## Gotchas
- Seed data: first card is `Bamboo Bath Mat` (€29.90) sorted by name; counts assume no extra
  active products. `admin-product.cjs` adds active `Verify Lamp …` products, which change counts and
  pagination until `verify.sh down`.
- Public reads are cached; after an admin write, retry with reloads for a few seconds.
