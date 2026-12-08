#!/bin/sh
# Guard for overlays/cloud (brief "Cloud guard", amendments E1 to E21). Called by make k8s-cloud-guard and make cloud-guard-test. Offline: the tools run in the k8s-tools image with --network none.
# Usage: cloud-guard.sh [--update] <deploy directory>     (--update rewrites make/cloud-render.expected.json and make/keycloak-dockerfile.expected from deploy/)
#        cloud-guard.sh render-check <context directory> <render.json>     (fixtures: make/cloud-render.jq over one parsed render)
# The deploy directory (deploy, or a copy under build/ that a probe edited) must hold k8s/base, k8s/overlays/cloud, k8s/overlays/gitops and keycloak/shop-realm.json. Only base and overlays/cloud are copied to the stage.
# The container adds a stage-only wrapper kustomization with the digests of the gitops overlay (the committed cloud overlay never carries digests), renders it and the base, parses both and runs make/cloud-render.jq.
# Each run stages in its own mktemp directory under build/cloud-guard/ (removed at exit). For the deploy directory "deploy" only, a render that passes is kept as build/cloud-guard/cloud.yaml: the bytes a cloud pipeline applies.
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid for the container).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink; the tree must hold no symlink (A35).
set -u
: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
guard_name=cloud-guard
. make/tree-paths.sh
export K8S_TOOLS_IMAGE RUN_USER=${RUN_USER:-$(id -u):$(id -g)}

if [ "${1:-}" = render-check ]; then
	[ $# -eq 3 ] || { printf '%s\n' "$guard_name: usage: render-check <context directory> <render.json>" >&2; exit 1; }
	exec sh make/gitops-yaml.sh cloud-render-check "$2" "$3"
fi

mode=check
if [ "${1:-}" = --update ]; then mode=update; shift; fi
[ $# -eq 1 ] || { printf '%s\n' "$guard_name: usage: cloud-guard.sh [--update] <deploy directory>" >&2; exit 1; }
deploy_dir=$1
safe_path "the deploy directory" "$deploy_dir"
for required in k8s/base k8s/overlays/cloud k8s/overlays/gitops; do
	[ -d "$deploy_dir/$required" ] || { printf '%s\n' "$guard_name: $deploy_dir lacks $required" >&2; exit 1; }
done
realm=$deploy_dir/keycloak/shop-realm.json
gitops=$deploy_dir/k8s/overlays/gitops/kustomization.yaml
for input in "$realm" "$gitops"; do
	[ -f "$input" ] || { printf '%s\n' "$guard_name: $input does not exist" >&2; exit 1; }
done
keycloak_dir=$deploy_dir/keycloak
reject_symlinks "$deploy_dir/k8s/base" "$deploy_dir/k8s/overlays" "$keycloak_dir"
# E39: the Keycloak image recipe is part of the realm input. Plain text checks (the Dockerfile and versions.mk are not YAML): the folder's entries, the Dockerfile bytes and the base image repository.
check_keycloak_recipe() {
	status=0
	entries=$(find "$keycloak_dir" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort)
	regular=$(find "$keycloak_dir" -mindepth 1 -maxdepth 1 -type f -printf '%f\n' | sort)
	expected_entries=$(printf '%s\n' .trivyignore.yaml Dockerfile shop-realm.json | sort)
	[ "$entries" = "$expected_entries" ] && [ "$regular" = "$expected_entries" ] || { printf '%s\n' "$guard_name: $keycloak_dir must hold exactly Dockerfile, shop-realm.json and .trivyignore.yaml as regular files (E39), found: $(printf '%s' "$entries" | tr '\n' ' ')" >&2; status=1; }
	cmp -s "$keycloak_dir/Dockerfile" make/keycloak-dockerfile.expected || { printf '%s\n' "$guard_name: $keycloak_dir/Dockerfile differs from make/keycloak-dockerfile.expected; review the change, then run make cloud-guard-expected-update (E39)" >&2; status=1; }
	# E40: one line names KEYCLOAK_IMAGE, and for deploy/ it equals the value make itself resolved (MAKE_KEYCLOAK_IMAGE), which catches overrides from any other file, `=`, `override` or the command line.
	# E41: versions.mk is make code that other runs (build, publish) execute, so it may hold only blank lines, comments and plain `NAME := value` pins: no `$`, `\`, include, conditional, override or target-specific line.
	# A comment may not hold a backslash: one at the end continues the comment over the next line in make.
	# E42: names end in a pin suffix, so the file cannot set make's own variables (MAKEFLAGS, SHELL) or pre-set a ?= default of make/*.mk; each name once.
	pin_line='(#[^\]*|[A-Z0-9_]+_(IMAGE|VERSION|REF|SHA256) := [A-Za-z0-9._:/@+-]*)?'
	other_line=$(grep -vnxE "$pin_line" "$deploy_dir/versions.mk" | head -1 | cut -d: -f1)
	[ -z "$other_line" ] || { printf '%s\n' "$guard_name: $deploy_dir/versions.mk lines must be blank, a # comment without a backslash or <NAME>_(IMAGE|VERSION|REF|SHA256) := <pin> (E41, E42), first other line: $other_line" >&2; status=1; }
	# MAIN_REF fits the grammar but is a verify-images input, not a pin (SR5 m1).
	! grep -q '^MAIN_REF ' "$deploy_dir/versions.mk" || { printf '%s\n' "$guard_name: $deploy_dir/versions.mk must not set MAIN_REF, an input of verify-images (E42)" >&2; status=1; }
	repeated=$(sed -n 's/^\([A-Z0-9_]*\) := .*/\1/p' "$deploy_dir/versions.mk" | sort | uniq -d | head -1)
	[ -z "$repeated" ] || { printf '%s\n' "$guard_name: $deploy_dir/versions.mk sets $repeated more than once (E42)" >&2; status=1; }
	mentions=$(grep -cE '(^|[^A-Za-z0-9_])KEYCLOAK_IMAGE([^A-Za-z0-9_]|$)' "$deploy_dir/versions.mk")
	keycloak_image=$(sed -n 's/^KEYCLOAK_IMAGE := //p' "$deploy_dir/versions.mk")
	[ "$mentions" = 1 ] || { printf '%s\n' "$guard_name: $deploy_dir/versions.mk must name KEYCLOAK_IMAGE on exactly one line, 'KEYCLOAK_IMAGE := <image>' (E40)" >&2; status=1; }
	printf '%s\n' "$keycloak_image" | grep -qxE 'quay\.io/keycloak/keycloak:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}' && [ "$(printf '%s\n' "$keycloak_image" | wc -l)" = 1 ] \
		|| { printf '%s\n' "$guard_name: KEYCLOAK_IMAGE in $deploy_dir/versions.mk must be quay.io/keycloak/keycloak:<tag>@sha256:<digest> (E39)" >&2; status=1; }
	if [ "$deploy_dir" = deploy ] && [ "${MAKE_KEYCLOAK_IMAGE-}" != "$keycloak_image" ]; then
		printf '%s\n' "$guard_name: make resolves KEYCLOAK_IMAGE to a value other than the line in deploy/versions.mk (E40)" >&2; status=1
	fi
	return $status
}
[ "$mode" = update ] || check_keycloak_recipe || exit 1
[ "$mode" = check ] || [ "$deploy_dir" = deploy ] || { printf '%s\n' "$guard_name: --update rewrites the expected files from deploy/ only" >&2; exit 1; }
mkdir -p build/cloud-guard
stage=$(mktemp -d build/cloud-guard/run-XXXXXX)
out=$stage-out
trap 'rm -rf -- "$stage" "$out"' EXIT
mkdir -p "$stage/k8s/overlays"
cp -R "$deploy_dir/k8s/base" "$stage/k8s/"
cp -R "$deploy_dir/k8s/overlays/cloud" "$stage/k8s/overlays/"

sh make/gitops-yaml.sh check-cloud "$stage" "$out" "$realm" "$gitops" "$mode" || exit 1
[ -s "$out/render.yaml" ] || { printf '%s\n' "$guard_name: the cloud check left no render" >&2; exit 1; }
if [ "$mode" = update ]; then
	[ -s "$out/expected.json" ] || { printf '%s\n' "$guard_name: the update left no expected.json; make/cloud-render.expected.json is unchanged" >&2; exit 1; }
	cp "$out/expected.json" make/cloud-render.expected.json.tmp && mv make/cloud-render.expected.json.tmp make/cloud-render.expected.json
	cp "$keycloak_dir/Dockerfile" make/keycloak-dockerfile.expected.tmp && mv make/keycloak-dockerfile.expected.tmp make/keycloak-dockerfile.expected
	echo "make/cloud-render.expected.json and make/keycloak-dockerfile.expected rewritten; review their diffs, then run make k8s-cloud-guard"
	exit 0
fi
# Fixtures read the parsed context of the run that passed (CLOUD_GUARD_CONTEXT: a directory under build/cloud-guard/).
if [ -n "${CLOUD_GUARD_CONTEXT:-}" ]; then
	safe_stage build/cloud-guard "$CLOUD_GUARD_CONTEXT"
	rm -rf -- "$CLOUD_GUARD_CONTEXT"; mkdir -p "$CLOUD_GUARD_CONTEXT" && cp "$out"/*.json "$CLOUD_GUARD_CONTEXT/"
fi
# Only the real tree leaves the render a pipeline applies; a probe or fixture copy must not overwrite it.
if [ "$deploy_dir" = deploy ]; then cp "$out/render.yaml" build/cloud-guard/cloud.yaml; fi
echo "cloud guard ok"
