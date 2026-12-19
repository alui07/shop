# Registration with email verification

## Sub-features
- Keycloak `Register` form: username, email, first and last name (no password field).
- Verification mail in Mailpit, link opens `Update password`, then the user is signed in as `customer`.
- Unverified accounts cannot sign in; order mail goes only to verified addresses.

## How to get to it (user POV)
Header `Sign in`, then `Register` on Keycloak's page; open the mail's link.

## Driving it with verify.sh
No shipped journey yet. Model one on `tests/e2e/specs/support/registration.ts`: fill
`getByRole('textbox', { name: /^Username/ })` and the others, click `Register`, expect heading
`Email verification`, then fetch the link from Mailpit (`http://mailpit:8025/api/v1/search?query=to:<email>`,
then `/api/v1/message/<ID>` and take the link from `Text`), `page.goto` it, fill the new password
twice, `Submit`. Proof: header shows `Sign out`, `/api/me` roles include `customer`.

## Gotchas
- Use a unique address per run (`verify-<timestamp>@example.test`); Mailpit keeps every message until `down`.
