#!/bin/bash
# Verifies signature, provenance and SBOM of the three shop digests against the signer identity of main's CI workflow (plan 1.1, A1, A5, A6).
#   OVERLAY_FILE=<path> [BASE_OVERLAY_FILE=<path>] verify-images.sh     digests from a GitOps overlay (paths relative to the repository root)
#   DIGESTS_ENV=<path> verify-images.sh                                  digests from digests.env
#   VERIFY_KEY=<cosign.pub path> ...                                     dry-run mode (publish-dry-run): a throwaway key and a local plain-HTTP registry
#                                                                        replace the keyless identity; the provenance check is skipped (only GitHub makes one)
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

# Only resolve-digests.sh output may set it, never the caller's environment.
unset SKIP_BOOTSTRAP
: "${PUBLISH_DIR:?}"
if [ -n "${OVERLAY_FILE:-}" ]; then
  resolved=$(tools_run -e MAIN_REF -- sh deploy/k8s-tools/resolve-digests.sh overlay "$OVERLAY_FILE" ${BASE_OVERLAY_FILE:+"$BASE_OVERLAY_FILE"})
  load_digests <<< "$resolved"
else
  resolved=$(tools_run -- sh deploy/k8s-tools/resolve-digests.sh env "${DIGESTS_ENV:?DIGESTS_ENV or OVERLAY_FILE is required}")
  load_digests <<< "$resolved"
fi
if [ "${SKIP_BOOTSTRAP-}" = 1 ]; then
  echo "notice: bootstrap overlay (placeholder digests on both sides): nothing to verify yet"
  exit 0
fi

mkdir -p "$PUBLISH_DIR/verify"
cosign_flags=()
if [ -n "${VERIFY_KEY:-}" ]; then
  [ -f "$VERIFY_KEY" ] || die "VERIFY_KEY $VERIFY_KEY does not exist"
  key_dir=$(cd "$(dirname "$VERIFY_KEY")" && pwd)
  cosign_flags=(--network host -v "$key_dir:/keys:ro")
  identity=(--key "/keys/$(basename "$VERIFY_KEY")" --insecure-ignore-tlog=true --allow-http-registry --allow-insecure-registry)
else
  # Load-bearing: public reusable workflow, any repo calling it at @main gets the same SAN; the repository, ref and trigger claims pin the caller.
  identity=(--certificate-identity "$SIGNER_IDENTITY" --certificate-oidc-issuer "$SIGNER_ISSUER"
    --certificate-github-workflow-repository alui07/shop --certificate-github-workflow-ref refs/heads/main
    --certificate-github-workflow-trigger push --certificate-github-workflow-sha "$SOURCE_COMMIT")
fi

for name in api web keycloak; do
  digest=$(digest_of "$name")
  ref="$GHCR_REPO/$name@$digest"
  echo "== $name $digest (commit $SOURCE_COMMIT)"
  cosign_run "${cosign_flags[@]}" -- verify "${identity[@]}" --output json "$ref" > "$PUBLISH_DIR/verify/$name.json"
  tools_run -i -- sh deploy/k8s-tools/check-signature-output.sh "$SOURCE_COMMIT" "$digest" < "$PUBLISH_DIR/verify/$name.json"
  if [ -z "${VERIFY_KEY:-}" ]; then
    cosign_run -- verify-attestation "${identity[@]}" --type slsaprovenance1 --output json "$ref" > "$PUBLISH_DIR/verify/$name.provenance.json"
    tools_run -- sh deploy/k8s-tools/check-attestation.sh provenance "$GHCR_REPO/$name" "$digest" "$SOURCE_COMMIT" < "$PUBLISH_DIR/verify/$name.provenance.json"
  fi
  cosign_run "${cosign_flags[@]}" -- verify-attestation "${identity[@]}" --type https://spdx.dev/Document/v2.3 --output json "$ref" > "$PUBLISH_DIR/verify/$name.sbom.json"
  tools_run -- sh deploy/k8s-tools/check-attestation.sh sbom "$GHCR_REPO/$name" "$digest" "$SOURCE_COMMIT" < "$PUBLISH_DIR/verify/$name.sbom.json"
done
echo "all three images verified"
