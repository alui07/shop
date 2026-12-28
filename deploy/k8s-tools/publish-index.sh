#!/bin/bash
# Creates $GHCR_REPO/<name>:$PUBLISH_TAG, one image index per image, from the platform digests both build legs pushed, and writes digests.env with the
# index digests. It builds nothing, and checks every child before it creates anything. Needs buildx 0.32 or newer (`create --metadata-file`).
#   PUBLISH_TAG=sha-<40 hex> PUBLISH_DIR=build/publish publish-index.sh
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

: "${PUBLISH_TAG:?PUBLISH_TAG=sha-<40 hex commit> is required}" "${PUBLISH_DIR:?}"
[[ "$PUBLISH_TAG" =~ ^sha-[0-9a-f]{40}$ ]] || die "PUBLISH_TAG must match ^sha-[0-9a-f]{40}\$"
commit=${PUBLISH_TAG#sha-}

mkdir -p "$PUBLISH_DIR/index"
rm -f "$PUBLISH_DIR/digests.env"

declare -A children
for arch in amd64 arm64; do
  file=$PUBLISH_DIR/platform-digests-$arch.env
  [ -f "$file" ] || die "$file does not exist"
  resolved=$(tools_run -- sh deploy/k8s-tools/resolve-digests.sh env "$file")
  load_digests <<< "$resolved"
  [ "$SOURCE_COMMIT" = "$commit" ] || die "$file: SOURCE_COMMIT is $SOURCE_COMMIT, not the tag's commit $commit"
  for name in api web keycloak; do
    children[$name-$arch]=$(digest_of "$name")
  done
done

for name in api web keycloak; do
  for arch in amd64 arm64; do
    child=${children[$name-$arch]}
    ref=$GHCR_REPO/$name@$child
    raw=$PUBLISH_DIR/index/$name-$arch.json
    inspect_raw "$ref" "$raw"
    check_index manifest "$child" "$raw"
    config=$(docker buildx imagetools inspect --format '{{json .Image}}' "$ref") || die "could not read the image config of $ref"
    tools_run -- sh deploy/k8s-tools/check-index.sh config "$arch" <<< "$config"
  done
done

env_lines=""
for name in api web keycloak; do
  repo=$GHCR_REPO/$name
  # The digest to be signed comes from the create call: anyone with push access can move the tag before it is read back.
  metadata=$PUBLISH_DIR/index/$name.metadata.json
  rm -f "$metadata"
  docker buildx imagetools create --metadata-file "$metadata" --tag "$repo:$PUBLISH_TAG" \
    "$repo@${children[$name-amd64]}" "$repo@${children[$name-arm64]}"
  digest=$(tools_run -- jq -r '."containerimage.descriptor".digest // empty' < "$metadata")
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || die "imagetools create reported no index digest for $repo:$PUBLISH_TAG"
  raw=$PUBLISH_DIR/index/$name.json
  inspect_raw "$repo@$digest" "$raw"
  listed=$(check_index index "$digest" "$raw")
  [ "$listed" = "amd64 ${children[$name-amd64]}"$'\n'"arm64 ${children[$name-arm64]}" ] \
    || die "$repo@$digest does not list exactly the two pushed platform digests"
  echo "$repo:$PUBLISH_TAG@$digest"
  env_lines+="$(echo "$name" | tr a-z A-Z)_DIGEST=$digest"$'\n'
done
printf '%sSOURCE_COMMIT=%s\n' "$env_lines" "$commit" > "$PUBLISH_DIR/digests.env"
