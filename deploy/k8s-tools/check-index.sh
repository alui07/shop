#!/bin/sh
# Checks what a registry returned for an image, on stdin. Run in the k8s-tools container.
#   check-index.sh index DIGEST      raw bytes of an image index for exactly linux/amd64 and linux/arm64; prints `amd64 <digest>` and `arm64 <digest>`
#   check-index.sh image DIGEST      the same, or raw bytes of a single image manifest, which prints `single DIGEST`
#   check-index.sh manifest DIGEST   raw bytes of a single image manifest; prints nothing
#   check-index.sh config ARCH       the image config of a single manifest (`imagetools inspect --format '{{json .Image}}'`)
set -eu
. "$(dirname "$0")/overlay-lib.sh"

mode=${1:?index|image|manifest|config}
expected=${2:?digest or architecture}

# A file, because command substitution would strip trailing newlines and change the hash.
input=$(mktemp)
compact=$(mktemp)
trap 'rm -f "$input" "$compact"' EXIT
cat > "$input"

if [ "$mode" = config ]; then
  platform=$(jq -r '"\(.os)/\(.architecture)" + (if (.variant // "") != "" then "/" + .variant else "" end)' "$input") \
    || fail "the image config is not JSON in the expected shape"
  case "$expected:$platform" in
    amd64:linux/amd64 | arm64:linux/arm64 | arm64:linux/arm64/v8) exit 0 ;;
  esac
  fail "the image config reports $platform, not linux/$expected"
fi

case "$mode" in
  index | image | manifest) ;;
  *) fail "unknown mode $mode" ;;
esac
is_digest "$expected" || fail "'$expected' is not sha256: plus 64 lowercase hex"
actual=sha256:$(sha256sum < "$input" | cut -d ' ' -f 1)
[ "$actual" = "$expected" ] || fail "the manifest bytes hash to $actual, not $expected"

# Registry clients (Go) match keys case-insensitively and jq does not, so only exactly spelled, known keys may appear, each once.
values=$(jq -s length "$input") || fail "$expected: the manifest is not JSON"
[ "$values" = 1 ] || fail "$expected: the manifest is not exactly one JSON value"
# jq keeps the last of two equal keys, so its rewrite of a document with a duplicate differs from the bytes by more than whitespace.
jq -c . "$input" | tr -d ' \t\r\n' > "$compact"
tr -d ' \t\r\n' < "$input" | cmp -s - "$compact" || fail "$expected: the manifest has a duplicate key, or is not written as jq reads it"

media_type=$(jq -r '.mediaType // "none"' "$input") || fail "$expected: the manifest is not JSON"
case "$media_type" in
  application/vnd.oci.image.index.v1+json | application/vnd.docker.distribution.manifest.list.v2+json) kind=index ;;
  application/vnd.oci.image.manifest.v1+json | application/vnd.docker.distribution.manifest.v2+json) kind=manifest ;;
  *) fail "$expected is neither an image index nor a single image manifest (mediaType $media_type)" ;;
esac

if [ "$kind" = manifest ]; then
  [ "$mode" != index ] || fail "$expected is a single image manifest where an image index is required"
  unknown=$(jq -r '(keys_unsorted - ["schemaVersion", "mediaType", "config", "layers", "annotations"])[] | tojson' "$input")
  [ -z "$unknown" ] || fail "$expected: the image manifest has the unknown key $(printf '%s' "$unknown" | tr '\n' ' ')"
  jq -e '(.config.digest | type == "string") and (.layers | type == "array")' "$input" > /dev/null \
    || fail "$expected: not a well-formed single image manifest"
  [ "$mode" = manifest ] || echo "single $expected"
  exit 0
fi
[ "$mode" != manifest ] || fail "$expected is an image index, not a single image manifest"

problems=$(jq -r '
  def name: "\(.platform.os)/\(.platform.architecture)" + (if (.platform.variant // "") != "" then "/" + .platform.variant else "" end);
  def arch: {"linux/amd64": "amd64", "linux/arm64": "arm64", "linux/arm64/v8": "arm64"}[name];
  def manifest_types: ["application/vnd.oci.image.manifest.v1+json", "application/vnd.docker.distribution.manifest.v2+json"];
  def unknown($allowed): (keys_unsorted - $allowed)[] | tojson;
  ("the index has the unknown key " + unknown(["schemaVersion", "mediaType", "manifests"])),
  if (.manifests | type) != "array" then "the index has no manifest list"
  else
    (.manifests[]
      | if .annotations."vnd.docker.reference.type" != null then "the index has an attestation-manifest entry"
        elif (keys_unsorted - ["mediaType", "digest", "size", "platform"]) != [] then
          "an index entry has the unknown key " + unknown(["mediaType", "digest", "size", "platform"])
        elif ((.platform // {}) | keys_unsorted - ["architecture", "os", "variant"]) != [] then
          "a platform has the unknown key " + ((.platform // {}) | unknown(["architecture", "os", "variant"]))
        elif arch == null then "the index has an unexpected entry " + name
        elif ([.mediaType] | inside(manifest_types) | not) then "the " + name + " entry is not a single image manifest"
        elif (.digest | tostring | length != 71 or (test("^sha256:[0-9a-f]{64}$") | not)) then "the " + name + " entry has a bad digest"
        else empty end),
    ([.manifests[] | arch] as $found
      | ("amd64", "arm64") as $want
      | ([$found[] | select(. == $want)] | length) as $n
      | if $n == 0 then "the index has no linux/" + $want + " entry"
        elif $n > 1 then "the index has more than one linux/" + $want + " entry"
        else empty end),
    (if (.manifests | length) == 2 and .manifests[0].digest == .manifests[1].digest then "the index lists one digest for both platforms" else empty end)
  end' "$input") || fail "$expected: the index is not in the expected shape"
if [ -n "$problems" ]; then
  printf '%s\n' "$problems" | sed "s|^|error: $expected: |" >&2
  exit 1
fi
jq -r '.manifests | sort_by(.platform.architecture)[] | "\(.platform.architecture) \(.digest)"' "$input"
