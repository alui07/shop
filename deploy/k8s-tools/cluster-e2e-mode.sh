#!/bin/sh
# Prints the deploy mode of the cluster-e2e job: gitops when a pull request changes only files under deploy/k8s/overlays/gitops or
# deploy/k8s/overlays/public, otherwise local.
# Environment: EVENT_NAME, BASE_SHA and HEAD_SHA (the pull request's, 40 lowercase hex). Run in the repository with both commits fetched.
# Fails closed: a bad SHA fails the job; an empty diff or a quoted path (git quotes unusual names) means local.
set -eu
mode=local
if [ "$EVENT_NAME" = "pull_request" ]; then
  for sha in "$BASE_SHA" "$HEAD_SHA"; do
    printf '%s\n' "$sha" | grep -Eqx '[0-9a-f]{40}' || { echo "cluster-e2e-mode: '$sha' is not a 40 character commit SHA" >&2; exit 1; }
  done
  changed=$(git diff --no-renames --name-only "$BASE_SHA...$HEAD_SHA")
  mode=gitops
  [ -n "$changed" ] || mode=local
  # Not a pipe into the loop: the loop must set mode in this shell.
  while IFS= read -r path; do
    case "$path" in
      deploy/k8s/overlays/gitops/* | deploy/k8s/overlays/public/*) ;;
      *) mode=local ;;
    esac
  done <<EOT
$changed
EOT
fi
echo "$mode"
