# Sign-in, session and status

## Sub-features
- `/status`: API status and version, public.
- Sign-in through Keycloak (BFF: the browser holds only the HttpOnly `__Host-SESSION` cookie).
- `/api/me` reports `authenticated` and `roles` (`customer` or `admin`).
- Sign-out (`POST /logout` with CSRF header) and Keycloak end-session redirect.

## How to get to it (user POV)
Header `Status` link in the `Main` navigation; header `Sign in` link (banner) opens Keycloak's
form on `http://localhost:8089`; after sign-in the header shows a `Sign out` button.

## Driving it with verify.sh
`verify.sh run status.cjs`. Proof: `status-anonymous` screenshot shows the `API status` heading,
`api-status.json` has the version, `api-me.json` shows `authenticated: true` and role `customer`,
`signed-out` screenshot shows the `Sign in` link again.

## Gotchas
- Keycloak's form labels: `getByLabel(/email/i)` and `getByLabel('Password', { exact: true })`.
- Failed sign-in lands on `/?login=failed`.
- Do not screenshot the Keycloak page after filling the password.
