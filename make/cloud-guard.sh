#!/bin/sh
# Guard for overlays/cloud (brief "Cloud guard", amendments E1 to E42, the clean-up brief D1 to D7 and K1 to K25).
# Called by make k8s-cloud-guard and make cloud-guard-test. Offline: the tools run in the k8s-tools image with --network none.
# Usage: cloud-guard.sh [--update] <deploy directory>
#          --update rewrites make/cloud-render.expected.json and make/keycloak-dockerfile.expected from deploy/
#        cloud-guard.sh render-check <context directory> <render.json>
#          fixtures: make/cloud-render.jq over one parsed render
# The deploy directory (deploy, or a copy under build/ that a probe edited) must hold k8s/base, k8s/overlays/cloud, k8s/overlays/gitops, keycloak/ and
# versions.mk. Only base and overlays/cloud are copied to the stage.
# The container (make/cloud-yaml-tools.sh) adds a stage-only wrapper kustomization with the digests of the gitops overlay (the committed cloud overlay
# never carries digests), renders it, parses the render and runs make/cloud-render.jq. make/cloud-kustomization.jq checks the committed overlay file
# on every run.
# Each run stages in its own mktemp directory under build/cloud-guard/ (removed at exit). For the deploy directory "deploy" only, a render that passes
# is kept as build/cloud-guard/cloud.yaml: the bytes a cloud pipeline applies.
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid for the container), MAKE_KEYCLOAK_IMAGE (KEYCLOAK_IMAGE as make resolved it).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink; the tree must hold no symlink (A35).
set -u
guard_name=cloud-guard
tool_prefix=$guard_name
. make/tree-paths.sh
. make/tools-run.sh

if [ "${1:-}" = render-check ]; then
	[ $# -eq 3 ] || die "usage: render-check <context directory> <render.json>"
	safe_name "context directory" "$2"; safe_input "render file" "$3"
	result=$(isolated_tools -v "$repo_root/$2:/context:ro" -v "$repo_root/$3:/render/render.json:ro" \
		"$K8S_TOOLS_IMAGE" sh make/cloud-yaml-tools.sh render-check /context /render/render.json) || die "the render check did not finish"
	print_errors "$guard_name" "render check" "$result"
	exit
fi

mode=check
if [ "${1:-}" = --update ]; then mode=update; shift; fi
[ $# -eq 1 ] || die "usage: cloud-guard.sh [--update] <deploy directory>"
deploy_dir=$1
safe_path "the deploy directory" "$deploy_dir"
for required in k8s/base k8s/overlays/cloud k8s/overlays/gitops; do
	[ -d "$deploy_dir/$required" ] || die "$deploy_dir lacks $required"
done
realm=$deploy_dir/keycloak/shop-realm.json
gitops=$deploy_dir/k8s/overlays/gitops/kustomization.yaml
versions=$deploy_dir/versions.mk
for input in "$realm" "$gitops" "$versions"; do
	[ -f "$input" ] || die "$input does not exist"
done
keycloak_dir=$deploy_dir/keycloak
reject_symlinks "$deploy_dir/k8s/base" "$deploy_dir/k8s/overlays" "$keycloak_dir" "$versions"

# E39, E40: the Keycloak image recipe is part of the realm input.
# Plain text checks (the Dockerfile and versions.mk are not YAML): the folder's entries, the Dockerfile bytes and the base image.
# versions.mk is make code that other runs execute, so its grammar (E41, E42) is make/versions-lint.sh's; E40 depends on it.
check_keycloak_recipe() {
	status=0
	fail() { printf '%s\n' "$guard_name: $*" >&2; status=1; }
	entries=$(find "$keycloak_dir" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort)
	regular=$(find "$keycloak_dir" -mindepth 1 -maxdepth 1 -type f -printf '%f\n' | sort)
	expected_entries=$(printf '%s\n' .trivyignore.yaml Dockerfile shop-realm.json | sort)
	[ "$entries" = "$expected_entries" ] && [ "$regular" = "$expected_entries" ] \
		|| fail "$keycloak_dir must hold exactly Dockerfile, shop-realm.json and .trivyignore.yaml as regular files (E39)," \
			"found: $(printf '%s' "$entries" | tr '\n' ' ')"
	cmp -s "$keycloak_dir/Dockerfile" make/keycloak-dockerfile.expected \
		|| fail "$keycloak_dir/Dockerfile differs from make/keycloak-dockerfile.expected; review the change, then run make cloud-guard-expected-update (E39)"
	sh make/versions-lint.sh "$versions" || status=1
	# E40: one line names KEYCLOAK_IMAGE, and for deploy/ it equals the value make itself resolved (MAKE_KEYCLOAK_IMAGE),
	# which catches overrides from any other file, `=`, `override` or the command line.
	mentions=$(grep -cE '(^|[^A-Za-z0-9_])KEYCLOAK_IMAGE([^A-Za-z0-9_]|$)' "$versions")
	keycloak_image=$(sed -n 's/^KEYCLOAK_IMAGE := //p' "$versions")
	[ "$mentions" = 1 ] || fail "$versions must name KEYCLOAK_IMAGE on exactly one line, 'KEYCLOAK_IMAGE := <image>' (E40)"
	printf '%s\n' "$keycloak_image" | grep -qxE 'quay\.io/keycloak/keycloak:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}' \
		&& [ "$(printf '%s\n' "$keycloak_image" | wc -l)" = 1 ] \
		|| fail "KEYCLOAK_IMAGE in $versions must be quay.io/keycloak/keycloak:<tag>@sha256:<digest> (E39)"
	if [ "$deploy_dir" = deploy ] && [ "${MAKE_KEYCLOAK_IMAGE-}" != "$keycloak_image" ]; then
		fail "make resolves KEYCLOAK_IMAGE to a value other than the line in deploy/versions.mk (E40)"
	fi
	return $status
}
[ "$mode" = update ] || check_keycloak_recipe || exit 1
[ "$mode" = check ] || [ "$deploy_dir" = deploy ] || die "--update rewrites the expected files from deploy/ only"
mkdir -p build/cloud-guard
stage=$(mktemp -d build/cloud-guard/run-XXXXXX)
out=$stage-out
trap 'rm -rf -- "$stage" "$out"' EXIT
mkdir -p "$stage/k8s/overlays" "$out"
cp -R "$deploy_dir/k8s/base" "$stage/k8s/"
cp -R "$deploy_dir/k8s/overlays/cloud" "$stage/k8s/overlays/"

# T22: the container sees the staged tree, the output directory (the only writable mount), the realm file, the gitops overlay file and the tooling,
# and nothing else.
result=$(isolated_tools -v "$repo_root/$stage:/stage:ro" -v "$repo_root/$out:/out:rw" \
	-v "$repo_root/$realm:/realm/shop-realm.json:ro" -v "$repo_root/$gitops:/gitops/kustomization.yaml:ro" \
	"$K8S_TOOLS_IMAGE" sh make/cloud-yaml-tools.sh check-cloud /stage /out /realm/shop-realm.json /gitops/kustomization.yaml "$mode") \
	|| die "the cloud check did not finish"
print_errors "$guard_name" "cloud check" "$result" || exit 1
[ -s "$out/render.yaml" ] || die "the cloud check left no render"
if [ "$mode" = update ]; then
	[ -s "$out/expected.json" ] || die "the update left no expected.json; make/cloud-render.expected.json is unchanged"
	cp "$out/expected.json" make/cloud-render.expected.json.tmp && mv make/cloud-render.expected.json.tmp make/cloud-render.expected.json
	cp "$keycloak_dir/Dockerfile" make/keycloak-dockerfile.expected.tmp && mv make/keycloak-dockerfile.expected.tmp make/keycloak-dockerfile.expected
	echo "make/cloud-render.expected.json and make/keycloak-dockerfile.expected rewritten; review their diffs, then run make k8s-cloud-guard"
	exit 0
fi
# Fixtures read the parsed context of the run that passed (CLOUD_GUARD_CONTEXT: a directory under build/cloud-guard/).
if [ -n "${CLOUD_GUARD_CONTEXT:-}" ]; then
	safe_stage build/cloud-guard "$CLOUD_GUARD_CONTEXT"
	rm -rf -- "$CLOUD_GUARD_CONTEXT"; mkdir -p "$CLOUD_GUARD_CONTEXT" && cp "$out/render.json" "$out/shop.json" "$out/realm.json" "$CLOUD_GUARD_CONTEXT/"
fi
# Only the real tree leaves the render a pipeline applies; a probe or fixture copy must not overwrite it.
if [ "$deploy_dir" = deploy ]; then cp "$out/render.yaml" build/cloud-guard/cloud.yaml; fi
echo "cloud guard ok"
