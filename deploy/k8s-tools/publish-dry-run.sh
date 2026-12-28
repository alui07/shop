#!/bin/bash
# Runs publish, sbom, publish-index, signing, verification and the overlay bump end to end against a throwaway local registry and a throwaway key.
# This host builds one platform; the other child of each index is ALPINE_IMAGE's manifest for the other platform, as a stand-in.
# Keyless signing, GitHub attestations and the App token only exist on GitHub; the keyless identity checks are covered by `make supply-chain-test`.
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

: "${PUBLISH_DIR:?}" "${DIGESTS_ENV:?}" "${GITOPS_KUSTOMIZATION:?}" "${DRY_RUN_REGISTRY_PORT:?}" "${SYFT_IMAGE:?}" "${REGISTRY_IMAGE:?}" "${ALPINE_IMAGE:?}"
port=$DRY_RUN_REGISTRY_PORT
GHCR_REPO=localhost:$port/shop
registry_name=shop-dry-run-registry
keys_dir=$PWD/$PUBLISH_DIR/keys
commit=$(git log -1 --format=%H)
tag=sha-$commit

for name in api web keycloak; do
  docker image inspect "shop/$name:dev" > /dev/null 2>&1 || die "shop/$name:dev is missing; run make build first"
done
arch=$(docker image inspect --format '{{.Architecture}}' shop/api:dev)
case "$arch" in
  amd64) other=arm64 ;;
  arm64) other=amd64 ;;
  *) die "shop/api:dev is $arch; the dry run needs an amd64 or arm64 build" ;;
esac
[ -f "$GITOPS_KUSTOMIZATION" ] || die "$GITOPS_KUSTOMIZATION does not exist"

registry_up() {
  docker run --rm --pull=never --network host "$K8S_TOOLS_IMAGE" wget -q -O /dev/null "http://127.0.0.1:$port/v2/" 2> /dev/null
}

cleanup() {
  docker rm -f "$registry_name" > /dev/null 2>&1 || true
  rm -rf "$keys_dir"
}
trap cleanup EXIT
rm -rf "$PUBLISH_DIR"
mkdir -p "$keys_dir" "$PUBLISH_DIR/docker-config"
# An empty Docker config: the local registry needs no credentials and the host config may name a credential helper the container lacks.
export DOCKER_CONFIG=$PWD/$PUBLISH_DIR/docker-config
docker rm -f "$registry_name" > /dev/null 2>&1 || true

docker run -d --rm --name "$registry_name" -p "127.0.0.1:$port:5000" "$REGISTRY_IMAGE" > /dev/null \
  || die "could not start the registry on 127.0.0.1:$port (port in use? set DRY_RUN_REGISTRY_PORT)"
for _ in $(seq 30); do
  registry_up && break
  sleep 1
done
registry_up || die "the registry did not come up"

echo "== publish and sbom"
make --no-print-directory publish sbom GHCR_REPO="$GHCR_REPO" PUBLISH_DIR="$PUBLISH_DIR" PUBLISH_TAG="$tag" PUBLISH_ARCH="$arch"
(cd "$PUBLISH_DIR" && sha256sum --check --quiet sbom.sha256)

echo "== the linux/$other stand-in, and one index per image"
inspect_raw "$ALPINE_IMAGE" "$PUBLISH_DIR/alpine.json"
standin=$(tools_run -- jq -r --arg arch "$other" '.manifests[] | select(.platform.os == "linux" and .platform.architecture == $arch) | .digest' \
  < "$PUBLISH_DIR/alpine.json")
[[ "$standin" =~ ^sha256:[0-9a-f]{64}$ ]] || die "$ALPINE_IMAGE has no single linux/$other manifest"
# copy_manifest SOURCE REPOSITORY: puts one manifest into another repository, unchanged.
copy_manifest() {
  docker buildx imagetools create --prefer-index=false --tag "$2:copy" "$1"
}
env_lines=""
for name in api web keycloak; do
  copy_manifest "${ALPINE_IMAGE%%[:@]*}@$standin" "$GHCR_REPO/$name"
  env_lines+="$(echo "$name" | tr a-z A-Z)_DIGEST=$standin"$'\n'
done
printf '%sSOURCE_COMMIT=%s\n' "$env_lines" "$commit" > "$PUBLISH_DIR/platform-digests-$other.env"
make --no-print-directory publish-index GHCR_REPO="$GHCR_REPO" PUBLISH_DIR="$PUBLISH_DIR" PUBLISH_TAG="$tag"

echo "== sign, attest and verify with a throwaway key"
export COSIGN_PASSWORD=
local_flags=(--network host -e COSIGN_PASSWORD)
registry_flags=(--allow-http-registry --allow-insecure-registry)
cosign_run "${local_flags[@]}" -v "$keys_dir:/keys" -- generate-key-pair --output-key-prefix /keys/cosign > /dev/null

# attest_sbom NAME REF: the SBOM of the local image, also used for the stand-in.
attest_sbom() {
  cosign_run "${local_flags[@]}" -v "$keys_dir:/keys:ro" -v "$PWD/$PUBLISH_DIR:/publish:ro" -- attest --yes --key /keys/cosign.key --use-signing-config=false \
    --tlog-upload=false "${registry_flags[@]}" --type https://spdx.dev/Document/v2.3 --predicate "/publish/$1.spdx.json" "$2"
}
# platform_digest NAME ARCH: the child digest recorded for that platform.
platform_digest() {
  local key
  key=$(echo "$1" | tr a-z A-Z)_DIGEST
  sed -n "s/^$key=//p" "$PUBLISH_DIR/platform-digests-$2.env"
}
# sign_and_attest DIGESTS_ENV [NAME ARCH to leave without SBOM]: signs each index of GHCR_REPO and attests an SBOM to its children.
sign_and_attest() {
  SIGN_KEY=$keys_dir/cosign.key DIGESTS_ENV=$1 bash deploy/k8s-tools/sign-images.sh
  local name platform
  for name in api web keycloak; do
    for platform in amd64 arm64; do
      [ "$name $platform" = "${2:-} ${3:-}" ] || attest_sbom "$name" "$GHCR_REPO/$name@$(platform_digest "$name" "$platform")"
    done
  done
}
export GHCR_REPO
sign_and_attest "$DIGESTS_ENV"
VERIFY_KEY=$keys_dir/cosign.pub bash deploy/k8s-tools/verify-images.sh

echo "== negative case: an index with one child lacking its SBOM must not verify"
missing_dir=$PUBLISH_DIR/no-sbom
missing_repo=localhost:$port/no-sbom
mkdir -p "$missing_dir"
cp "$PUBLISH_DIR"/platform-digests-*.env "$missing_dir/"
for name in api web keycloak; do
  for platform in amd64 arm64; do
    copy_manifest "$GHCR_REPO/$name@$(platform_digest "$name" "$platform")" "$missing_repo/$name"
  done
done
GHCR_REPO=$missing_repo PUBLISH_DIR=$missing_dir PUBLISH_TAG=$tag bash deploy/k8s-tools/publish-index.sh
GHCR_REPO=$missing_repo sign_and_attest "$missing_dir/digests.env" web "$other"
if GHCR_REPO=$missing_repo PUBLISH_DIR=$missing_dir DIGESTS_ENV=$missing_dir/digests.env VERIFY_KEY=$keys_dir/cosign.pub \
  bash deploy/k8s-tools/verify-images.sh > "$missing_dir/verify.log" 2>&1; then
  die "an index with a child lacking its SBOM verified"
fi
if ! grep -qF "web $other $standin: no SBOM attestation could be verified" "$missing_dir/verify.log" \
  || ! grep -qiE 'no (matching )?(attestations|signatures)' "$missing_dir/verify.log"; then
  cat "$missing_dir/verify.log" >&2
  die "the index without an SBOM failed, but not because the SBOM is missing"
fi
echo "index with a missing SBOM rejected"

echo "== negative case: an image with an attestation and no signature must not verify"
unsigned="$GHCR_REPO/unsigned:$tag"
docker tag "$K8S_TOOLS_IMAGE" "$unsigned"
docker push "$unsigned" > /dev/null
unsigned_digest=$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "$unsigned")
cosign_run "${local_flags[@]}" -v "$keys_dir:/keys:ro" -v "$PWD/$PUBLISH_DIR:/publish:ro" -- attest --yes --key /keys/cosign.key --use-signing-config=false \
  --tlog-upload=false "${registry_flags[@]}" --type https://spdx.dev/Document/v2.3 --predicate /publish/web.spdx.json "$GHCR_REPO/unsigned@$unsigned_digest"
# cosign 3 lists the attestation as a verified signature, so `cosign verify` alone succeeds; the signature-type check must reject it (C6-21).
cosign_run "${local_flags[@]}" -v "$keys_dir:/keys:ro" -- verify --key /keys/cosign.pub --insecure-ignore-tlog=true "${registry_flags[@]}" \
  "$GHCR_REPO/unsigned@$unsigned_digest" > "$PUBLISH_DIR/unsigned.json" 2> "$PUBLISH_DIR/unsigned.log" || true
if tools_run -- sh deploy/k8s-tools/check-signature-output.sh "$commit" "$unsigned_digest" < "$PUBLISH_DIR/unsigned.json" 2> "$PUBLISH_DIR/unsigned.check.log"; then
  die "an image with only an attestation was accepted as signed"
fi
grep -q 'no cosign signature' "$PUBLISH_DIR/unsigned.check.log" || { cat "$PUBLISH_DIR/unsigned.check.log" >&2; die "the unsigned image failed, but not because it has no signature"; }
echo "unsigned image rejected"

echo "== gitops-bump on a copy of the overlay (twice)"
copy=$PUBLISH_DIR/overlay/kustomization.yaml
mkdir -p "$PUBLISH_DIR/overlay"
cp "$GITOPS_KUSTOMIZATION" "$copy"
make --no-print-directory gitops-bump GITOPS_KUSTOMIZATION="$copy" DIGESTS_ENV="$DIGESTS_ENV"
cp "$copy" "$PUBLISH_DIR/overlay/after-first.yaml"
make --no-print-directory gitops-bump GITOPS_KUSTOMIZATION="$copy" DIGESTS_ENV="$DIGESTS_ENV"
cmp -s "$copy" "$PUBLISH_DIR/overlay/after-first.yaml" || die "the second bump changed the overlay"
echo "publish-dry-run ok: $commit"
