#!/bin/bash
# Pushes the local shop/{api,web,keycloak}:dev images of one platform as $GHCR_REPO/<name>:$PUBLISH_TAG-$PUBLISH_ARCH and writes their digests to
# platform-digests-$PUBLISH_ARCH.env; publish-index.sh joins the two platforms.
#   PUBLISH_TAG=sha-<40 hex> PUBLISH_ARCH=amd64|arm64 PUBLISH_DIR=build/publish publish-images.sh
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

: "${PUBLISH_TAG:?PUBLISH_TAG=sha-<40 hex commit> is required}" "${PUBLISH_DIR:?}"
[[ "$PUBLISH_TAG" =~ ^sha-[0-9a-f]{40}$ ]] || die "PUBLISH_TAG must match ^sha-[0-9a-f]{40}\$"

[[ "${PUBLISH_ARCH:-}" =~ ^(amd64|arm64)$ ]] || die "PUBLISH_ARCH must be amd64 or arm64"

mkdir -p "$PUBLISH_DIR"
digests_file=$PUBLISH_DIR/platform-digests-$PUBLISH_ARCH.env
rm -f "$digests_file"
for name in api web keycloak; do
  platform=$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "shop/$name:dev") || die "shop/$name:dev is missing"
  [ "$platform" = "linux/$PUBLISH_ARCH" ] || die "shop/$name:dev is $platform, not linux/$PUBLISH_ARCH"
done
env_lines=""
for name in api web keycloak; do
  ref="$GHCR_REPO/$name:$PUBLISH_TAG-$PUBLISH_ARCH"
  docker tag "shop/$name:dev" "$ref"
  pushed=$(docker push "$ref" | sed -n 's/.*digest: \(sha256:[0-9a-f]\{64\}\).*/\1/p' | tail -n 1)
  [[ "$pushed" =~ ^sha256:[0-9a-f]{64}$ ]] || die "could not read the digest of $ref from docker push"
  registry=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$ref")
  [ "$registry" = "$pushed" ] || die "$ref: docker push reported $pushed but the registry holds $registry"
  echo "$ref@$pushed"
  env_lines+="$(echo "$name" | tr a-z A-Z)_DIGEST=$pushed"$'\n'
done
printf '%sSOURCE_COMMIT=%s\n' "$env_lines" "${PUBLISH_TAG#sha-}" > "$digests_file"
