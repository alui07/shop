#!/bin/sh
# Guard for the gitops overlay (brief section 2 and amendments A0, A5, A18, A19; fix round 1: R1, R5, R9, S1, S4, S7).
# Called by make k8s-gitops-guard, make gitops-guard-test, make k8s-public-guard and make public-guard-test.
# Usage: gitops-guard.sh [--overlay gitops|public] [--update] <k8s directory> <staging directory under build/gitops-guard> [overlay file] [tree directory]
# --overlay public checks overlays/public the same way and adds make/public-render.jq (the render and the server files against the expected file and
# rules of their own, the images and markers against overlays/gitops, and the Application as platform.sh patches it).
# PUBLIC_SERVER_DIR (default deploy/server) and PUBLIC_EXPECTED (default make/public-render.expected.json) are read from the tree under test.
# --update (public only) rewrites make/public-render.expected.json from the current render and server files instead of checking them.
# The k8s directory (default deploy/k8s, a pull request head extracted as data) is copied to the staging directory; the optional tree directory
# is laid over that copy (fixtures use it to edit base manifests) and the optional overlay file replaces overlays/<name>/kustomization.yaml there.
# Everything is checked and rendered from the staged copy, with no network.
# Environment: K8S_TOOLS_IMAGE (parses, renders and checks the staged tree; only the staged k8s tree, the trust files and the tooling are mounted into it, read-only, T22), RUN_USER (uid:gid for the container), VERSIONS_FILE (the versions file of the tree under test, deploy/versions.mk),
# TRUST_DIR (default deploy/gitops: the AppProject and Application of the checkout that runs the guard, never of the tree under test; fixtures override it)
# and BASE_VERSIONS_FILE (the one of the checkout that runs the guard; third-party repository names come from it, the tree may change tags and digests only).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink; the tree must hold no symlink (A35).
# The checks of the overlay, the kustomizations and the render are the jq programs make/gitops-{overlay,kustomization,render}.jq, run by make/gitops-yaml-tools.sh inside the k8s-tools image (T12).
set -u
overlay=gitops
if [ "${1:-}" = --overlay ]; then overlay=${2:-}; shift 2; fi
update=
if [ "${1:-}" = --update ]; then update=update; shift; fi
case $overlay in gitops | public) ;; *) printf '%s\n' "gitops-guard: unknown overlay '$overlay' (gitops or public)" >&2; exit 1 ;; esac
[ -z "$update" ] || [ "$overlay" = public ] || { printf '%s\n' "gitops-guard: --update is for --overlay public only" >&2; exit 1; }
k8s_dir=$1
stage=$2
overlay_file=${3:-}
tree_dir=${4:-}
status=0
fail() { printf '%s\n' "gitops-guard: $1" >&2; status=1; }

guard_name=gitops-guard
. make/tree-paths.sh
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
[ -d "$k8s_dir/overlays/$overlay" ] || { printf '%s\n' "gitops-guard: $k8s_dir lacks overlays/$overlay" >&2; exit 1; }
reject_symlinks "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" ${tree_dir:+"$tree_dir"}
safe_stage build/gitops-guard "$stage"
[ ! -d "$stage" ] || rm -rf -- "$stage"
mkdir -p "$stage/k8s"
cp -R "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" "$stage/k8s/"
[ -z "$tree_dir" ] || cp -R "$tree_dir/." "$stage/k8s/"
[ -z "$overlay_file" ] || cp "$overlay_file" "$stage/k8s/overlays/$overlay/kustomization.yaml"
file=$stage/k8s/overlays/$overlay/kustomization.yaml
[ -f "$file" ] || { printf '%s\n' "gitops-guard: $file does not exist" >&2; exit 1; }

# Argo CD reads only this one file (M1): .argocd-source*.yaml beside it could override images and patches.
overlay_dir=$stage/k8s/overlays/$overlay
extras=$(find "$overlay_dir" -mindepth 1 ! -path "$file" | sed "s|^$overlay_dir/||")
if [ -n "$extras" ]; then
	printf '%s\n' "$extras" | while read -r extra; do printf '%s\n' "gitops-guard: unexpected file in overlays/$overlay: $extra" >&2; done
	status=1
fi
overrides=$(find "$stage/k8s" -name '.argocd-source*' | sed "s|^$stage/k8s/||")
if [ -n "$overrides" ]; then
	printf '%s\n' "$overrides" | while read -r override; do printf '%s\n' "gitops-guard: Argo CD parameter override file: $override" >&2; done
	status=1
fi

if [ "$overlay" = public ]; then
	. make/gitops-public-stage.sh
	stage_public "$stage"
fi

valkey_image=$(sed -n 's/^VALKEY_IMAGE := //p' "$VERSIONS_FILE")
mailpit_image=$(sed -n 's/^MAILPIT_IMAGE := //p' "$VERSIONS_FILE")
for pin in VALKEY MAILPIT; do
	head_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$VERSIONS_FILE")
	base_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$BASE_VERSIONS_FILE")
	[ -n "$base_repository" ] && [ "$head_repository" = "$base_repository" ] || fail "${pin}_IMAGE repository '$head_repository' differs from the base tree's '$base_repository' (the tree may change tag and digest only)"
done
# One tools container reads the staged tree as parsed JSON: the overlay and its text readings (T3), every kustomization, the render of the overlay, the AppProject, the Application and the CNPG images of the base.
sh make/gitops-yaml.sh check-tree "$stage" "$trust_dir" "$valkey_image" "$mailpit_image" "$overlay" $update || status=1
if [ "$status" -eq 0 ]; then
	if [ -n "$update" ]; then
		cp "$stage/expected.new.json" make/public-render.expected.json.tmp && mv make/public-render.expected.json.tmp make/public-render.expected.json || exit 1
		echo "make/public-render.expected.json rewritten; review its diff, then run make k8s-public-guard"
	else
		echo "$overlay guard ok"
	fi
fi
exit "$status"
