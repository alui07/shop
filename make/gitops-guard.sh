#!/bin/sh
# Guard for the gitops overlay (brief section 2 and amendments A0, A5, A18, A19; fix round 1: R1, R5, R9, S1, S4, S7).
# Called by make k8s-gitops-guard and make gitops-guard-test.
# Usage: gitops-guard.sh <k8s directory> <staging directory under build/gitops-guard> [overlay file] [tree directory]
# The k8s directory (default deploy/k8s, a pull request head extracted as data) is copied to the staging directory; the optional tree directory
# is laid over that copy (fixtures use it to edit base manifests) and the optional overlay file replaces overlays/gitops/kustomization.yaml there.
# Everything is checked and rendered from the staged copy, with no network.
# Environment: K8S_TOOLS_IMAGE (parses, renders and checks the staged tree; only the staged k8s tree, the trust files and the tooling are mounted into it, read-only, T22), RUN_USER (uid:gid for the container), VERSIONS_FILE (the versions file of the tree under test, deploy/versions.mk),
# TRUST_DIR (default deploy/gitops: the AppProject and Application of the checkout that runs the guard, never of the tree under test; fixtures override it)
# and BASE_VERSIONS_FILE (the one of the checkout that runs the guard; third-party repository names come from it, the tree may change tags and digests only).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink; the tree must hold no symlink (A35).
# The checks of the overlay, the kustomizations and the render are the jq programs make/gitops-{overlay,kustomization,render}.jq, run by make/gitops-yaml-tools.sh inside the k8s-tools image (T12).
set -u
k8s_dir=$1
stage=$2
overlay_file=${3:-}
tree_dir=${4:-}
status=0
fail() { printf '%s\n' "gitops-guard: $1" >&2; status=1; }

repo_root=$(pwd -P)
safe_path() {
	case "$2" in
	'' | /* | .. | ../* | */.. | */../*) printf '%s\n' "gitops-guard: $1 must be a repo-relative path without '..', got '$2'" >&2; exit 1 ;;
	esac
	lexical=$repo_root/$(printf '%s\n' "$2" | sed -e 's|//\{1,\}|/|g' -e 's|^\(\./\)*||' -e 's|/\{1,\}$||' -e 's|/\./|/|g')
	[ "$(realpath -- "$2" 2>/dev/null)" = "$lexical" ] || { printf '%s\n' "gitops-guard: $1 '$2' resolves through a symbolic link or does not exist" >&2; exit 1; }
}
safe_path "the k8s directory" "$k8s_dir"
safe_path "the versions file" "$VERSIONS_FILE"
safe_path "the base versions file" "$BASE_VERSIONS_FILE"
trust_dir=${TRUST_DIR:-deploy/gitops}
safe_path "the trust directory" "$trust_dir"
for trust_file in project.yaml application.yaml; do
	[ -f "$trust_dir/$trust_file" ] || { printf '%s\n' "gitops-guard: $trust_dir/$trust_file does not exist" >&2; exit 1; }
done
[ -z "$overlay_file" ] || safe_path "the overlay file" "$overlay_file"
[ -z "$tree_dir" ] || safe_path "the tree directory" "$tree_dir"
[ -d "$k8s_dir/base" ] && [ -d "$k8s_dir/components" ] && [ -d "$k8s_dir/overlays/gitops" ] || { printf '%s\n' "gitops-guard: $k8s_dir lacks base, components or overlays/gitops" >&2; exit 1; }
for tree in "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" ${tree_dir:+"$tree_dir"}; do
	link=$(find "$tree" -type l | head -n 1)
	[ -z "$link" ] || { printf '%s\n' "gitops-guard: symbolic link in the tree: $link" >&2; exit 1; }
done
case "$stage" in
build/gitops-guard/?*) ;;
*) printf '%s\n' "gitops-guard: staging directory must be under build/gitops-guard/, got '$stage'" >&2; exit 1 ;;
esac
case "$stage" in
*/.. | */../* | */./* | */.) printf '%s\n' "gitops-guard: staging directory must not hold '.' or '..' segments: '$stage'" >&2; exit 1 ;;
esac
[ ! -d "$stage" ] || rm -rf -- "$stage"
mkdir -p "$stage/k8s"
cp -R "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" "$stage/k8s/"
[ -z "$tree_dir" ] || cp -R "$tree_dir/." "$stage/k8s/"
[ -z "$overlay_file" ] || cp "$overlay_file" "$stage/k8s/overlays/gitops/kustomization.yaml"
file=$stage/k8s/overlays/gitops/kustomization.yaml
[ -f "$file" ] || { printf '%s\n' "gitops-guard: $file does not exist" >&2; exit 1; }

# Argo CD reads only this one file (M1): .argocd-source*.yaml beside it could override images and patches.
overlay_dir=$stage/k8s/overlays/gitops
extras=$(find "$overlay_dir" -mindepth 1 ! -path "$file" | sed "s|^$overlay_dir/||")
if [ -n "$extras" ]; then
	printf '%s\n' "$extras" | while read -r extra; do printf '%s\n' "gitops-guard: unexpected file in overlays/gitops: $extra" >&2; done
	status=1
fi
overrides=$(find "$stage/k8s" -name '.argocd-source*' | sed "s|^$stage/k8s/||")
if [ -n "$overrides" ]; then
	printf '%s\n' "$overrides" | while read -r override; do printf '%s\n' "gitops-guard: Argo CD parameter override file: $override" >&2; done
	status=1
fi

valkey_image=$(sed -n 's/^VALKEY_IMAGE := //p' "$VERSIONS_FILE")
mailpit_image=$(sed -n 's/^MAILPIT_IMAGE := //p' "$VERSIONS_FILE")
for pin in VALKEY MAILPIT; do
	head_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$VERSIONS_FILE")
	base_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$BASE_VERSIONS_FILE")
	[ -n "$base_repository" ] && [ "$head_repository" = "$base_repository" ] || fail "${pin}_IMAGE repository '$head_repository' differs from the base tree's '$base_repository' (the tree may change tag and digest only)"
done
# One tools container reads the staged tree as parsed JSON: the overlay and its text readings (T3), every kustomization, the render of the overlay, the AppProject, the Application and the CNPG images of the base.
sh make/gitops-yaml.sh check-tree "$stage" "$trust_dir" "$valkey_image" "$mailpit_image" || status=1
[ "$status" -eq 0 ] && echo "gitops guard ok"
exit "$status"
