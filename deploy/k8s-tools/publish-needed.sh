#!/bin/sh
# Prints `true` or `false`: whether a push to main must publish new images (plan A7). It skips only when every path changed between the overlay's
# recorded source-commit and HEAD is under deploy/k8s/overlays/gitops/ or
# deploy/k8s/overlays/public/ (a Deploy pull request bumps both). Anything unexpected prints `true`.
#   publish-needed.sh OVERLAY_FILE
# Run in the k8s-tools container with the full history at /work.
. "$(dirname "$0")/overlay-lib.sh"

decide() {
  commit=$(header_value "$1" source-commit) || return 1
  is_commit "$commit" && [ "$commit" != "$ZERO_COMMIT" ] || { echo "no recorded source-commit (zero or malformed)" >&2; return 1; }
  git cat-file -e "$commit^{commit}" || return 1
  git merge-base --is-ancestor "$commit" HEAD || return 1
  changed=$(git diff --no-renames --name-only "$commit" HEAD) || return 1
  if printf '%s\n' "$changed" | grep -v '^$' | grep -Eqv '^deploy/k8s/overlays/(gitops|public)/'; then
    echo "code changed since $commit" >&2
    return 1
  fi
  echo "only deploy/k8s/overlays/{gitops,public}/ changed since $commit" >&2
  return 0
}

if (decide "${1:?overlay file}"); then
  echo false
else
  echo true
fi
