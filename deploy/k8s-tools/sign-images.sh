#!/bin/bash
# Keyless `cosign sign` of each digest in digests.env (plan 1.1, A3). Only runs where GitHub Actions offers an OIDC token.
#   DIGESTS_ENV=build/publish/digests.env sign-images.sh
#   SIGN_KEY=<cosign.key path> ...    dry-run mode (publish-dry-run): a throwaway key and a local plain-HTTP registry instead of the OIDC token
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

: "${DIGESTS_ENV:?}"
if [ -z "${SIGN_KEY:-}" ]; then
  [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ] \
    || die "keyless signing needs the GitHub Actions OIDC token (job permission id-token: write); it only runs in the publish job"
fi

resolved=$(tools_run -- sh deploy/k8s-tools/resolve-digests.sh env "$DIGESTS_ENV")
load_digests <<< "$resolved"
for name in api web keycloak; do
  ref="$GHCR_REPO/$name@$(digest_of "$name")"
  if [ -n "${SIGN_KEY:-}" ]; then
    [ -f "$SIGN_KEY" ] || die "SIGN_KEY $SIGN_KEY does not exist"
    cosign_run --network host -e COSIGN_PASSWORD -v "$(dirname "$SIGN_KEY"):/keys:ro" -- sign --yes --key "/keys/$(basename "$SIGN_KEY")" \
      --use-signing-config=false --tlog-upload=false --allow-http-registry --allow-insecure-registry "$ref"
  else
    cosign_run -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN -- sign --yes "$ref"
  fi
done
