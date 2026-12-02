# Sourced by the supply-chain scripts that run in the k8s-tools container (POSIX sh). Reads the GitOps overlay contract (plan A0) and digests.env.

ZERO_COMMIT=0000000000000000000000000000000000000000
ZERO_DIGEST=sha256:0000000000000000000000000000000000000000000000000000000000000000
SHOP_REGISTRY=ghcr.io/alui07/shop
SHOP_NAMES="api web keycloak"

# Git reads the repository mounted at /work, which another uid may own.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'

fail() {
  echo "error: $*" >&2
  exit 1
}

is_commit() { printf '%s\n' "$1" | grep -Eq '^[0-9a-f]{40}$'; }
is_digest() { printf '%s\n' "$1" | grep -Eq '^sha256:[0-9a-f]{64}$'; }

# header_count FILE REGEX: how many comment lines above `images:` match.
header_count() {
  awk -v re="$2" '/^images:/ { exit } $0 ~ re { n++ } END { print n + 0 }' "$1"
}

# header_value FILE KEY: the value of the single `# KEY: value` line above `images:`; empty when absent, failure when repeated.
header_value() {
  [ "$(header_count "$1" "^# $2: ")" -le 1 ] || fail "$1: '# $2:' appears more than once"
  awk -v key="# $2: " '/^images:/ { exit } index($0, key) == 1 { print substr($0, length(key) + 1) }' "$1"
}

# assert_no_placeholders FILE: the bootstrap marker, an all-zero source-commit and an all-zero digest are all refused (the overlay is past bootstrap).
assert_no_placeholders() {
  [ "$(header_count "$1" '^# bootstrap$')" -eq 0 ] || fail "$1: bootstrap marker no longer allowed"
  [ "$(header_value "$1" source-commit)" != "$ZERO_COMMIT" ] || fail "$1: zero source-commit no longer allowed"
  for name in $SHOP_NAMES; do
    [ "$(shop_digest "$1" "$name")" != "$ZERO_DIGEST" ] || fail "$1: zero digest no longer allowed ($name)"
  done
}

# Rejects anything outside the A0 shape: the three shop entries in order with exactly name, newName and digest. Other entries are ignored here (the guard owns them).
assert_shop_shape() {
  awk -v registry="$SHOP_REGISTRY" '
    function flush() {
      if (name ~ /^shop-(api|web|keycloak)$/) {
        short = substr(name, 6)
        order = order short " "
        if (newname != registry "/" short) bad("entry " name ": newName must be " registry "/" short)
        if (digest !~ /^sha256:[0-9a-f]{64}$/) bad("entry " name ": digest must be sha256: plus 64 lowercase hex")
        if (extra != "") bad("entry " name ": unexpected key " extra)
      }
      name = ""; newname = ""; digest = ""; extra = ""
    }
    function bad(msg) { print "error: " FILENAME ": " msg > "/dev/stderr"; failed = 1 }
    /^images:/ { in_images = 1; next }
    in_images && /^[^ #]/ { flush(); in_images = 0 }
    !in_images { next }
    /^  - name: / { flush(); name = $3; next }
    /^    newName: / { newname = $2; next }
    /^    digest: / { digest = $2; next }
    /^    [A-Za-z]+:/ { extra = extra $1 }
    END {
      flush()
      if (order != "api web keycloak ") bad("shop entries must be api, web, keycloak in that order, once each (found: " order ")")
      exit failed
    }' "$1"
}

# shop_digest FILE NAME: the digest of entry shop-NAME.
shop_digest() {
  awk -v want="shop-$2" '
    /^images:/ { in_images = 1; next }
    in_images && /^[^ #]/ { in_images = 0 }
    /^  - name: / { current = $3; next }
    in_images && current == want && /^    digest: / { print $2 }' "$1"
}

# env_value FILE KEY: exactly one KEY=value line; the file is never sourced.
env_value() {
  [ "$(grep -c "^$2=" "$1")" -eq 1 ] || fail "$1: $2 must be set exactly once"
  grep "^$2=" "$1" | cut -d= -f2-
}
