# Sourced by the supply-chain scripts that run on the host and start containers (bash). The Makefile exports the variables used here.
: "${COSIGN_IMAGE:?}" "${K8S_TOOLS_IMAGE:?}" "${GHCR_REPO:?}" "${HOST_UID:?}" "${HOST_GID:?}" "${CACHE_DIR:?}"

SIGNER_IDENTITY=https://github.com/alui07/shop/.github/workflows/supply-chain.yaml@refs/heads/main
SIGNER_ISSUER=https://token.actions.githubusercontent.com

die() {
  echo "error: $*" >&2
  exit 1
}

# cosign_run [docker flags] -- cosign arguments. Registry credentials come from the runner's Docker config, read-only; nothing is echoed.
cosign_run() {
  local flags=()
  while [ "$1" != -- ]; do flags+=("$1"); shift; done
  shift
  local docker_config=${DOCKER_CONFIG:-$HOME/.docker}
  mkdir -p "$docker_config"
  docker run --rm --user "$HOST_UID:$HOST_GID" -e HOME=/cache/home -v "$CACHE_DIR/home:/cache/home" \
    -e DOCKER_CONFIG=/docker -v "$docker_config:/docker:ro" "${flags[@]}" "$COSIGN_IMAGE" "$@"
}

# tools_run [docker flags] -- command: the k8s-tools image with the repository read-only at /work and no network.
tools_run() {
  local flags=()
  while [ "$1" != -- ]; do flags+=("$1"); shift; done
  shift
  docker run --rm --pull=never -i --network none --user "$HOST_UID:$HOST_GID" -v "$PWD:/work:ro" -w /work "${flags[@]}" "$K8S_TOOLS_IMAGE" "$@"
}

# inspect_raw REF FILE: the manifest bytes exactly as the registry holds them.
inspect_raw() {
  docker buildx imagetools inspect --raw "$1" > "$2" || die "could not read the manifest of $1"
}

# check_index MODE DIGEST FILE: see check-index.sh.
check_index() {
  tools_run -- sh deploy/k8s-tools/check-index.sh "$1" "$2" < "$3"
}

# load_digests: reads KEY=value lines (from resolve-digests.sh) on stdin into API_DIGEST, WEB_DIGEST, KEYCLOAK_DIGEST and SOURCE_COMMIT.
load_digests() {
  local key value
  while IFS='=' read -r key value; do
    case "$key" in
      API_DIGEST | WEB_DIGEST | KEYCLOAK_DIGEST | SOURCE_COMMIT) printf -v "$key" '%s' "$value" ;;
      *) die "unexpected output from resolve-digests.sh: $key" ;;
    esac
  done
}

digest_of() {
  case "$1" in
    api) echo "$API_DIGEST" ;;
    web) echo "$WEB_DIGEST" ;;
    keycloak) echo "$KEYCLOAK_DIGEST" ;;
  esac
}
