#!/bin/sh
# Rewrites the three shop digests, `# source-commit:` and the one-time `# bootstrap` marker of a GitOps overlay file, and nothing else.
#   bump-gitops-digests.sh TARGET DIGESTS_ENV
# Run in the k8s-tools container with the repository at /work (for the descent check). Refuses a SOURCE_COMMIT that does not descend from the file's.
set -eu
. "$(dirname "$0")/overlay-lib.sh"

target=${1:?target overlay file}
digests_env=${2:?digests.env}

api=$(env_value "$digests_env" API_DIGEST)
web=$(env_value "$digests_env" WEB_DIGEST)
keycloak=$(env_value "$digests_env" KEYCLOAK_DIGEST)
commit=$(env_value "$digests_env" SOURCE_COMMIT)
for digest in "$api" "$web" "$keycloak"; do
  is_digest "$digest" || fail "$digests_env: a digest is not sha256: plus 64 lowercase hex"
done
is_commit "$commit" || fail "$digests_env: SOURCE_COMMIT is not 40 lowercase hex"
[ "$commit" != "$ZERO_COMMIT" ] || fail "$digests_env: SOURCE_COMMIT is all zeros"

assert_shop_shape "$target"
current=$(header_value "$target" source-commit)
is_commit "$current" || fail "$target: '# source-commit:' is missing or not 40 lowercase hex"
[ "$(header_count "$target" '^# source-commit: ')" -eq 1 ] || fail "$target: '# source-commit:' must appear once"

all_zero=1
for name in $SHOP_NAMES; do
  [ "$(shop_digest "$target" "$name")" = "$ZERO_DIGEST" ] || all_zero=0
done
if has_marker "$target"; then
  [ "$current" = "$ZERO_COMMIT" ] && [ "$all_zero" = 1 ] || fail "$target: '# bootstrap' marker with a real digest or source-commit"
else
  [ "$current" != "$ZERO_COMMIT" ] && [ "$all_zero" = 0 ] || fail "$target: placeholder values without the '# bootstrap' marker"
  git cat-file -e "$current^{commit}" 2>/dev/null || fail "current source-commit $current is not in this repository's history"
  git cat-file -e "$commit^{commit}" 2>/dev/null || fail "SOURCE_COMMIT $commit is not in this repository's history"
  git merge-base --is-ancestor "$current" "$commit" 2>/dev/null \
    || fail "stale bump: $commit does not descend from the overlay's source-commit $current"
fi

updated=$(mktemp)
trap 'rm -f "$updated"' EXIT
awk -v api="$api" -v web="$web" -v keycloak="$keycloak" -v commit="$commit" '
  /^images:/ { in_images = 1 }
  !in_images && ($0 == "# bootstrap" || index($0, "# rollback-to: ") == 1) { next }
  !in_images && index($0, "# source-commit: ") == 1 { print "# source-commit: " commit; next }
  in_images && /^  - name: / { current = $3 }
  in_images && /^    digest: / && current == "shop-api" { print "    digest: " api; next }
  in_images && /^    digest: / && current == "shop-web" { print "    digest: " web; next }
  in_images && /^    digest: / && current == "shop-keycloak" { print "    digest: " keycloak; next }
  { print }' "$target" > "$updated"

# Only the lines this script owns may differ.
allowed='^[<>] (# bootstrap|# rollback-to: [0-9a-f]{40}|# source-commit: [0-9a-f]{40}|    digest: sha256:[0-9a-f]{64})$'
if diff "$target" "$updated" | grep -E '^[<>]' | grep -Evq "$allowed"; then
  fail "the bump would change lines other than the digests, source-commit and bootstrap marker"
fi
assert_shop_shape "$updated"

if cmp -s "$target" "$updated"; then
  echo "overlay already at $commit: nothing to change"
else
  cat "$updated" > "$target"
  echo "overlay bumped to $commit"
fi
