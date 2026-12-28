#!/bin/bash
# Stands in for `docker` in supply-chain-test: an offline registry under $FAKE_REGISTRY and a cosign that answers from it. `docker run` of any
# other image goes to $REAL_DOCKER. Every registry or cosign action is appended to $FAKE_REGISTRY/log.
set -euo pipefail

blob() { echo "$FAKE_REGISTRY/blobs/${1##*sha256:}"; }
tag_file() { echo "$FAKE_REGISTRY/tags/$(printf '%s' "$1" | tr '/:' '__')"; }
resolve() { if [[ "$1" == *@* ]]; then echo "${1#*@}"; else cat "$(tag_file "$1")"; fi; }
record() { echo "$*" >> "$FAKE_REGISTRY/log"; }

fake_cosign() {
  local verb=$1 ref=${*: -1} type="" repo digest predicate statement
  repo=${ref%@*} digest=${ref#*@}
  while [ $# -gt 1 ]; do
    if [ "$1" = --type ]; then type=$2; fi
    shift
  done
  record "cosign $verb $type $ref"
  if [ "$verb" = verify ]; then
    printf '[{"critical":{"image":{"docker-manifest-digest":"%s"},"type":"https://sigstore.dev/cosign/sign/v1"},"optional":{}}]\n' "$digest"
    return
  fi
  predicate=https://slsa.dev/provenance/v1
  if [ "$type" != slsaprovenance1 ]; then
    predicate=$type
    if [ "$digest" = "${FAKE_NO_SBOM:-}" ]; then
      echo "Error: no matching attestations" >&2
      exit 1
    fi
  fi
  statement=$(sed -e "s#ghcr.io/alui07/shop/api#$repo#" -e "s#@PREDICATE@#$predicate#" -e "s#@URI@#git+https://github.com/alui07/shop@refs/heads/main#" \
    -e "s#@COMMIT@#$FAKE_COMMIT#" -e "s#@HEX@#${digest#sha256:}#" "$(dirname "$0")/statement.tmpl.json")
  printf '{"payload":"%s"}\n' "$(printf '%s' "$statement" | base64 -w0)"
}

fake_create() {
  local metadata=$1 ref=$3 entries="" source arch hex
  shift 3
  record "create $ref $*"
  for source in "$@"; do
    source=${source#*@}
    if [ -n "${FAKE_CREATE_SWAP:-}" ] && [ "$source" = "${FAKE_CREATE_SWAP%% *}" ]; then source=${FAKE_CREATE_SWAP#* }; fi
    arch=$(sed -n 's/.*"architecture":"\([a-z0-9]*\)".*/\1/p' "$(blob "$source").config")
    entries+="${entries:+,}{\"mediaType\":\"application/vnd.oci.image.manifest.v1+json\",\"digest\":\"$source\",\"platform\":{\"os\":\"linux\",\"architecture\":\"$arch\"}}"
  done
  printf '{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[%s]}' "$entries" > "$FAKE_REGISTRY/new"
  hex=$(sha256sum < "$FAKE_REGISTRY/new" | cut -d ' ' -f 1)
  mv "$FAKE_REGISTRY/new" "$(blob "$hex")"
  if [ -z "${FAKE_NO_METADATA_DIGEST:-}" ]; then
    printf '{"containerimage.descriptor":{"digest":"sha256:%s"}}\n' "$hex" > "$metadata"
  else
    echo '{}' > "$metadata"
  fi
  # FAKE_TAG_OVERWRITE: someone else moves the tag right after the create.
  echo "${FAKE_TAG_OVERWRITE:-sha256:$hex}" > "$(tag_file "$ref")"
}

case "$1" in
  image)
    name=${*: -1}
    name=${name#shop/}
    cat "$FAKE_REGISTRY/images/${name%:dev}"
    ;;
  tag) ;;
  push)
    record "push $2"
    echo "latest: digest: $(resolve "$2") size: 1"
    ;;
  buildx)
    case "$3 $4" in
      "inspect --raw") cat "$(blob "$(resolve "$5")")" ;;
      "inspect --format")
        if [[ "$5" == *.Image* ]]; then cat "$(blob "$(resolve "$6")").config"; else resolve "$6"; fi
        ;;
      "create --metadata-file") fake_create "${@:5}" ;;
      *) echo "fake docker: unexpected $*" >&2; exit 1 ;;
    esac
    ;;
  run)
    args=("$@")
    for i in "${!args[@]}"; do
      if [ "${args[$i]}" = "$COSIGN_IMAGE" ]; then
        fake_cosign "${args[@]:$((i + 1))}"
        exit 0
      fi
    done
    exec "$REAL_DOCKER" "$@"
    ;;
  *) echo "fake docker: unexpected $*" >&2; exit 1 ;;
esac
