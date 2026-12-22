# Cart, checkout and payment

## Sub-features
- Product page `Quantity` select and `Add to cart` (`Added to cart`, `In your cart: N`, max 10 per product).
- `/cart`: lines, quantities, `Remove`, `Checkout`.
- `/checkout`: review and `Place order`; creates an order `Awaiting payment` with a 15-minute hold.
- `/orders/$id`: `Pay now`, `Cancel order`, status text.
- Fake provider page `/fake-psp/<token>` (`Fake payment provider`): `Pay` or `Decline`.
- Paid order sends one confirmation mail (subject contains the first 8 chars of the order id).

## How to get to it (user POV)
Sign in as customer, open a product, add it, header `Cart` link, `Checkout`, `Place order`,
`Pay now`, `Pay`.

## Driving it with verify.sh
`verify.sh run checkout-pay.cjs`. Proof: screenshots of each step, the order page showing `Paid`
after a reload, `api-order.json` with status `PAID`, `mailpit-confirmation.json` with exactly one
mail to `customer@example.test`, and `db-latest-orders.txt` with the order row `PAID` and `paid_at`
set. Also check stock: `verify.sh psql "SELECT on_hand, reserved FROM stock s JOIN product p ON p.id = s.product_id WHERE p.slug = 'copper-kettle'"`.

## Gotchas
- `Paid` appears after the signed webhook lands; the page shows `Payment is being confirmed.` for
  up to 20 s. Wait up to 30 s.
- A customer can hold at most 3 unpaid orders and 10 reserved of one product; abandoned runs that
  stop before `Pay` leave pending orders until they expire (15 min) or `verify.sh down`.
- Use `exact: true` for the `Pay` button: `Pay now` also matches otherwise.
