#!/bin/sh
# Prints the validated digests and commit to verify as KEY=value lines, or `SKIP_BOOTSTRAP=1`.
#   resolve-digests.sh env FILE               digests.env as `make publish` wrote it
#   resolve-digests.sh overlay HEAD [BASE]    the GitOps overlay of a pull request head, with the base overlay when there is one
# Run in the k8s-tools container with the repository at /work. MAIN_REF (default origin/main) is the history a deployed commit must be on.
set -eu
. "$(dirname "$0")/overlay-lib.sh"

mode=${1:?mode}
head=${2:?file}
base=${3:-}
main_ref=${MAIN_REF:-origin/main}

print_result() {
  printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nKEYCLOAK_DIGEST=%s\nSOURCE_COMMIT=%s\n' "$1" "$2" "$3" "$4"
}

if [ "$mode" = env ]; then
  for key in API_DIGEST WEB_DIGEST KEYCLOAK_DIGEST; do
    is_digest "$(env_value "$head" "$key")" || fail "$head: $key is not sha256: plus 64 lowercase hex"
  done
  commit=$(env_value "$head" SOURCE_COMMIT)
  is_commit "$commit" || fail "$head: SOURCE_COMMIT is not 40 lowercase hex"
  [ "$commit" != "$ZERO_COMMIT" ] || fail "$head: SOURCE_COMMIT is all zeros"
  print_result "$(env_value "$head" API_DIGEST)" "$(env_value "$head" WEB_DIGEST)" "$(env_value "$head" KEYCLOAK_DIGEST)" "$commit"
  exit 0
fi
[ "$mode" = overlay ] || fail "unknown mode $mode"

assert_shop_shape "$head"
commit=$(header_value "$head" source-commit)
is_commit "$commit" || fail "$head: '# source-commit:' is missing or not 40 lowercase hex"
rollback=$(header_value "$head" rollback-to)
api=$(shop_digest "$head" api)
web=$(shop_digest "$head" web)
keycloak=$(shop_digest "$head" keycloak)

all_zero=1
for digest in "$api" "$web" "$keycloak"; do
  [ "$digest" = "$ZERO_DIGEST" ] || all_zero=0
done

if has_marker "$head"; then
  [ "$commit" = "$ZERO_COMMIT" ] && [ "$all_zero" = 1 ] || fail "$head: '# bootstrap' marker with a real digest or source-commit"
  [ -n "$base" ] && has_marker "$base" || fail "$head: '# bootstrap' marker that the base overlay lacks"
  echo "SKIP_BOOTSTRAP=1"
  exit 0
fi
[ "$all_zero" = 0 ] || fail "$head: all-zero digests without the '# bootstrap' marker"
[ "$commit" != "$ZERO_COMMIT" ] || fail "$head: source-commit is all zeros without the '# bootstrap' marker"

git cat-file -e "$commit^{commit}" 2>/dev/null || fail "source-commit $commit is not in this repository's history"
git merge-base --is-ancestor "$commit" "$main_ref" 2>/dev/null || fail "source-commit $commit is not on $main_ref"

if [ -n "$rollback" ]; then
  [ "$rollback" = "$commit" ] || fail "$head: '# rollback-to:' must equal source-commit"
fi

if [ -n "$base" ]; then
  assert_shop_shape "$base"
  base_commit=$(header_value "$base" source-commit)
  is_commit "$base_commit" || fail "$base: '# source-commit:' is missing or not 40 lowercase hex"
  # A bootstrapped base has no deployed commit to descend from.
  if [ "$base_commit" != "$ZERO_COMMIT" ] && [ -z "$rollback" ]; then
    git merge-base --is-ancestor "$base_commit" "$commit" 2>/dev/null \
      || fail "source-commit $commit does not descend from the base's $base_commit (a deliberate rollback needs '# rollback-to: $commit')"
  fi
fi
print_result "$api" "$web" "$keycloak" "$commit"
