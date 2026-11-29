#!/bin/bash
# Pushes the local shop/{api,web,keycloak}:dev images as $GHCR_REPO/<name>:$PUBLISH_TAG and writes digests.env (plan 1.1, A9).
#   PUBLISH_TAG=sha-<40 hex> PUBLISH_DIR=build/publish publish-images.sh
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

: "${PUBLISH_TAG:?PUBLISH_TAG=sha-<40 hex commit> is required}" "${PUBLISH_DIR:?}"
[[ "$PUBLISH_TAG" =~ ^sha-[0-9a-f]{40}$ ]] || die "PUBLISH_TAG must match ^sha-[0-9a-f]{40}\$"

mkdir -p "$PUBLISH_DIR"
rm -f "$PUBLISH_DIR/digests.env"
env_lines=""
for name in api web keycloak; do
  ref="$GHCR_REPO/$name:$PUBLISH_TAG"
  docker tag "shop/$name:dev" "$ref"
  pushed=$(docker push "$ref" | sed -n 's/.*digest: \(sha256:[0-9a-f]\{64\}\).*/\1/p' | tail -n 1)
  [[ "$pushed" =~ ^sha256:[0-9a-f]{64}$ ]] || die "could not read the digest of $ref from docker push"
  registry=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$ref")
  [ "$registry" = "$pushed" ] || die "$ref: docker push reported $pushed but the registry holds $registry"
  echo "$ref@$pushed"
  env_lines+="$(echo "$name" | tr a-z A-Z)_DIGEST=$pushed"$'\n'
done
printf '%sSOURCE_COMMIT=%s\n' "$env_lines" "${PUBLISH_TAG#sha-}" > "$PUBLISH_DIR/digests.env"
