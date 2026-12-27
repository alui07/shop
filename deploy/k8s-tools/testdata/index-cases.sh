# Sourced by supply-chain-test.sh: check-index.sh, then publish-images.sh, publish-index.sh and verify-images.sh against fake-docker.sh.
# shellcheck shell=bash
echo "== check-index.sh"
OCI_INDEX=application/vnd.oci.image.index.v1+json
OCI_MANIFEST=application/vnd.oci.image.manifest.v1+json
entry_of() { # entry_of DIGEST OS ARCH [VARIANT]
  printf '{"mediaType":"%s","digest":"%s","platform":{"os":"%s","architecture":"%s"%s}}' "$OCI_MANIFEST" "$1" "$2" "$3" "${4:+,\"variant\":\"$4\"}"
}
index_of() { local IFS=,; printf '{"schemaVersion":2,"mediaType":"%s","manifests":[%s]}' "$OCI_INDEX" "$*"; }
digest_of_file() { echo "sha256:$(sha256sum < "$1" | cut -d ' ' -f 1)"; }
amd=$(entry_of $D1 linux amd64)
arm=$(entry_of $D2 linux arm64 v8)
check_bytes() { run sh /tools/check-index.sh "$1" "$2" < "$repo/bytes.json"; }
index_case() { # index_case LABEL ok|MESSAGE MODE BYTES
  printf '%s' "$4" > "$repo/bytes.json"
  local args=(check_bytes "$3" "$(digest_of_file "$repo/bytes.json")")
  if [ "$2" = ok ]; then expect_ok "$1" "${args[@]}"; else expect_fail "$1" "$2" "${args[@]}"; fi
}
index_case "OCI index of both platforms" ok index "$(index_of "$amd" "$arm")"
listed=$(check_bytes index "$(digest_of_file "$repo/bytes.json")")
[ "$listed" = "amd64 $D1"$'\n'"arm64 $D2" ] || { echo "FAIL check-index output: $listed" >&2; exit 1; }
list=$(index_of "$amd" "$(entry_of $D2 linux arm64)")
list=${list//$OCI_INDEX/application\/vnd.docker.distribution.manifest.list.v2+json}
index_case "Docker manifest list" ok index "${list//$OCI_MANIFEST/application\/vnd.docker.distribution.manifest.v2+json}"
index_case "missing arm64" "the index has no linux/arm64 entry" index "$(index_of "$amd")"
index_case "missing amd64" "the index has no linux/amd64 entry" index "$(index_of "$arm")"
index_case "extra platform" "unexpected entry linux/s390x" index "$(index_of "$amd" "$arm" "$(entry_of $D3 linux s390x)")"
index_case "duplicate platform" "more than one linux/amd64 entry" index "$(index_of "$amd" "$arm" "$(entry_of $D3 linux amd64)")"
index_case "arm64 of another variant" "unexpected entry linux/arm64/v9" index "$(index_of "$amd" "$(entry_of $D2 linux arm64 v9)")"
index_case "unknown entry" "unexpected entry unknown/unknown" index "$(index_of "$amd" "$arm" "$(entry_of $D3 unknown unknown)")"
attestation="$(entry_of $D3 unknown unknown)"
index_case "attestation manifest" "attestation-manifest entry" index \
  "$(index_of "$amd" "$arm" "${attestation%\}},\"annotations\":{\"vnd.docker.reference.type\":\"attestation-manifest\"}}")"
index_case "one digest twice" "one digest for both platforms" index "$(index_of "$amd" "$(entry_of $D1 linux arm64)")"
index_case "nested index" "linux/arm64/v8 entry is not a single image manifest" index "$(index_of "$amd" "${arm/$OCI_MANIFEST/$OCI_INDEX}")"
single="{\"schemaVersion\":2,\"mediaType\":\"$OCI_MANIFEST\",\"config\":{\"digest\":\"$D3\"},\"layers\":[]}"
index_case "single manifest where an index is required" "is a single image manifest where an image index is required" index "$single"
index_case "single manifest where either is accepted" ok image "$single"
index_case "index where a single manifest is required" "is an image index, not a single image manifest" manifest "$(index_of "$amd" "$arm")"
index_case "neither index nor manifest" "is neither an image index nor a single image manifest" image '{"mediaType":"application/json"}'
index_case "trailing newline is hashed" ok image "$single"$'\n'
expect_fail "wrong hash" "the manifest bytes hash to" check_bytes image "$D1"
index_case "entry with a bad digest" "linux/amd64 entry has a bad digest" index "$(index_of "${amd/$D1/sha256:abc}" "$arm")"
index_case "index without a manifest list" "the index has no manifest list" index "{\"mediaType\":\"$OCI_INDEX\"}"
index_case "manifest without layers" "not a well-formed single image manifest" image "{\"mediaType\":\"$OCI_MANIFEST\",\"config\":{\"digest\":\"$D3\"}}"
index_case "not JSON" "the manifest is not JSON" image 'plain text'
expect_fail "malformed expected digest" "is not sha256: plus 64 lowercase hex" check_bytes image sha256:abc
expect_fail "unknown check" "unknown mode everything" check_bytes everything "$D1"
printf 'plain text' > "$repo/bytes.json"
expect_fail "config that is not JSON" "the image config is not JSON" check_bytes config amd64
config_case() { printf '{"os":"%s","architecture":"%s"%s}' "$1" "$2" "${3:+,\"variant\":\"$3\"}" > "$repo/bytes.json"; }
config_case linux arm64 v8
expect_ok "arm64 v8 config" check_bytes config arm64
expect_fail "config of another architecture" "reports linux/arm64/v8, not linux/amd64" check_bytes config amd64
config_case windows amd64
expect_fail "config of another OS" "reports windows/amd64, not linux/amd64" check_bytes config amd64

index=$(index_of "$amd" "$arm")
extra_keys="[$(entry_of $D3 linux amd64),$(entry_of $N1 linux arm64)]"
index_case "Manifests spelling" 'the index has the unknown key "Manifests"' index "${index%\}},\"Manifests\":$extra_keys}"
index_case "Digest spelling" 'an index entry has the unknown key "Digest"' index "$(index_of "${amd%\}},\"Digest\":\"$D3\"}" "$arm")"
index_case "Platform spelling" 'an index entry has the unknown key "Platform"' index "$(index_of "${amd%\}},\"Platform\":{}}" "$arm")"
index_case "unknown platform key" 'a platform has the unknown key "Architecture"' index "$(index_of "${amd/\"os\"/\"Architecture\":\"s390x\",\"os\"}" "$arm")"
index_case "index with config and layers" 'the index has the unknown key "config"' index "${index%\}},\"config\":{\"digest\":\"$D3\"},\"layers\":[]}"
index_case "Manifests spelling in a single manifest" 'the image manifest has the unknown key "Manifests"' image "${single%\}},\"Manifests\":$extra_keys}"
index_case "duplicate key, first an empty array" "has a duplicate key" index "{\"manifests\":[],${index#\{}"
index_case "duplicate key in an entry" "has a duplicate key" index "$(index_of "{\"digest\":\"$D3\",${amd#\{}" "$arm")"
index_case "two JSON values" "is not exactly one JSON value" image "$single$single"
index_case "digest with a trailing newline" "linux/amd64 entry has a bad digest" index "$(index_of "${amd/$D1/$D1\\n}" "$arm")"

echo "== publish-images.sh, publish-index.sh and verify-images.sh against a fake registry"
fake=$PWD/$TEST_DIR/fake
mkdir -p "$fake/bin" "$fake/blobs" "$fake/tags" "$fake/images"
REAL_DOCKER=$(command -v docker)
printf '#!/bin/bash\nexec bash %q "$@"\n' "$here/testdata/fake-docker.sh" > "$fake/bin/docker"
chmod +x "$fake/bin/docker"
publish_dir=$TEST_DIR/publish
mkdir -p "$publish_dir"
head_commit=$(git log -1 --format=%H)
tag=sha-$head_commit
faked() { # faked [VAR=value...] SCRIPT
  env PATH="$fake/bin:$PATH" REAL_DOCKER="$REAL_DOCKER" FAKE_REGISTRY="$fake" FAKE_COMMIT="$head_commit" DOCKER_CONFIG="$fake/docker" \
    PUBLISH_DIR="$publish_dir" PUBLISH_TAG="$tag" DIGESTS_ENV="$publish_dir/digests.env" MAIN_REF=HEAD "${@:1:$#-1}" bash "$here/${*: -1}"
}
store() { # store BYTES CONFIG: a blob of the fake registry; prints its digest
  local hex
  hex=$(printf '%s' "$1" | sha256sum | cut -d ' ' -f 1)
  printf '%s' "$1" > "$fake/blobs/$hex"
  printf '%s' "$2" > "$fake/blobs/$hex.config"
  echo "sha256:$hex"
}
image() { # image NAME ARCH: a single manifest
  store "{\"schemaVersion\":2,\"mediaType\":\"$OCI_MANIFEST\",\"config\":{\"digest\":\"$D3\"},\"layers\":[],\"annotations\":{\"n\":\"$1-$2\"}}" \
    "{\"os\":\"linux\",\"architecture\":\"$2\"}"
}
platform_file() { printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nKEYCLOAK_DIGEST=%s\nSOURCE_COMMIT=%s\n' "$2" "$3" "$4" "$5" > "$publish_dir/platform-digests-$1.env"; }
no_log() { ! grep -q "^$1 " "$fake/log" 2> /dev/null; }

declare -A child
for arch in amd64 arm64; do
  for name in api web keycloak; do
    child[$name-$arch]=$(image "$name" "$arch")
    echo "${child[$name-$arch]}" > "$fake/tags/ghcr.io_alui07_shop_${name}_$tag-$arch"
  done
done
for name in api web keycloak; do echo linux/amd64 > "$fake/images/$name"; done
expect_fail "publish without PUBLISH_ARCH" "PUBLISH_ARCH must be amd64 or arm64" faked publish-images.sh
expect_fail "publish of an unknown PUBLISH_ARCH" "PUBLISH_ARCH must be amd64 or arm64" faked PUBLISH_ARCH=riscv64 publish-images.sh
echo linux/arm64 > "$fake/images/keycloak"
expect_fail "publish of an image built for another platform" "shop/keycloak:dev is linux/arm64, not linux/amd64" faked PUBLISH_ARCH=amd64 publish-images.sh
expect_ok "nothing was pushed" no_log push
rm "$fake/images/keycloak"
expect_fail "publish with an image missing" "shop/keycloak:dev is missing" faked PUBLISH_ARCH=amd64 publish-images.sh
echo linux/amd64 > "$fake/images/keycloak"
expect_ok "publish one platform" faked PUBLISH_ARCH=amd64 publish-images.sh
expect_ok "platform digests file" grep -qx "WEB_DIGEST=${child[web-amd64]}" "$publish_dir/platform-digests-amd64.env"

expect_fail "index without the arm64 file" "platform-digests-arm64.env does not exist" faked publish-index.sh
arm_file() { platform_file arm64 "${child[api-arm64]}" "${1:-${child[web-arm64]}}" "${child[keycloak-arm64]}" "${2:-$head_commit}"; }
arm_file "" "$C2"
expect_fail "platform files of different commits" "not the tag's commit" faked publish-index.sh
arm_file sha256:abc
expect_fail "malformed child digest" "WEB_DIGEST is not sha256" faked publish-index.sh
arm_file "$(store "$(index_of "$amd" "$arm")" '{}')"
expect_fail "child that is an index" "is an image index, not a single image manifest" faked publish-index.sh
arm_file "${child[web-amd64]}"
expect_fail "child of another architecture" "reports linux/amd64, not linux/arm64" faked publish-index.sh
expect_ok "no index was created" no_log create
arm_file
expect_fail "index that lists another child" "does not list exactly the two pushed platform digests" \
  faked FAKE_CREATE_SWAP="${child[api-arm64]} ${child[web-arm64]}" publish-index.sh
expect_ok "no digests.env after a refused index" test ! -e "$publish_dir/digests.env"
expect_fail "create that reports no digest" "imagetools create reported no index digest" faked FAKE_NO_METADATA_DIGEST=1 publish-index.sh
# The security review's attack: the tag moves to an index that jq and registry clients read differently, between create and any later read.
genuine=$(index_of "$(entry_of "${child[api-amd64]}" linux amd64)" "$(entry_of "${child[api-arm64]}" linux arm64)")
evil="[$(entry_of "$(image evil amd64)" linux amd64),$(entry_of "$(image evil arm64)" linux arm64)]"
evil_index=$(store "${genuine%\}},\"Manifests\":$evil}" '{}')
expect_ok "publish the indexes while the tags are overwritten" faked FAKE_TAG_OVERWRITE="$evil_index" publish-index.sh
expect_ok "the tag was overwritten" grep -qx "$evil_index" "$fake/tags/ghcr.io_alui07_shop_api_$tag"
expect_ok "digests.env does not hold the overwriting index" bash -c "! grep -qF '$evil_index' '$publish_dir/digests.env'"
printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nKEYCLOAK_DIGEST=%s\nSOURCE_COMMIT=%s\n' "$evil_index" "$evil_index" "$evil_index" "$head_commit" > "$publish_dir/digests.env"
expect_fail "verify of the overwriting index" 'the index has the unknown key "Manifests"' faked verify-images.sh
expect_ok "publish the indexes" faked publish-index.sh
cp "$publish_dir/digests.env" "$publish_dir/index.env"
index_api=$(sed -n 's/^API_DIGEST=//p' "$publish_dir/index.env")
expect_ok "digests.env holds index digests, not platform digests" bash -c "! grep -qF '${child[api-amd64]}' '$publish_dir/index.env'"

: > "$fake/log"
expect_ok "verify the published indexes" faked verify-images.sh
logged() { [ "$(grep -c -- "$1" "$fake/log")" -eq "$2" ]; }
expect_ok "signature and provenance on the three indexes only" logged "cosign verify-attestation slsaprovenance1 " 3
expect_ok "signature of the index" logged "cosign verify  ghcr.io/alui07/shop/api@$index_api\$" 1
expect_ok "SBOM of each platform" logged "cosign verify-attestation https://spdx.dev/Document/v2.3 " 6
expect_ok "no SBOM on an index" logged "spdx.dev/Document/v2.3 ghcr.io/alui07/shop/api@$index_api" 0
expect_fail "a platform without an SBOM" "web arm64 ${child[web-arm64]}: no SBOM attestation could be verified" \
  faked FAKE_NO_SBOM="${child[web-arm64]}" verify-images.sh

printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nKEYCLOAK_DIGEST=%s\nSOURCE_COMMIT=%s\n' \
  "${child[api-amd64]}" "${child[web-amd64]}" "${child[keycloak-amd64]}" "$head_commit" > "$publish_dir/digests.env"
expect_fail "single manifest from digests.env" "is a single image manifest where an image index is required" faked verify-images.sh
overlay head.yaml "${child[api-amd64]}" "${child[web-amd64]}" "${child[keycloak-amd64]}" "# source-commit: $head_commit"
cp "$repo/head.yaml" "$publish_dir/overlay.yaml"
: > "$fake/log"
expect_ok "single manifest from an overlay" faked OVERLAY_FILE="$publish_dir/overlay.yaml" verify-images.sh
expect_ok "its SBOM is on the manifest itself" logged "spdx.dev/Document/v2.3 ghcr.io/alui07/shop/api@${child[api-amd64]}" 1
expect_fail "single manifest without an SBOM" "api single ${child[api-amd64]}: no SBOM attestation could be verified" \
  faked OVERLAY_FILE="$publish_dir/overlay.yaml" FAKE_NO_SBOM="${child[api-amd64]}" verify-images.sh
