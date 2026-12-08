#!/bin/sh
# Renders one kustomization with the k8s-tools image's kubectl (copied from the pinned KUBECTL_IMAGE, and built by make, so nothing is pulled) and writes the render as parsed JSON (a v1 List, make/gitops-yaml.sh yaml-json: Helm's parser plus the kyaml object-count cross-check).
# Usage: render-json.sh <deploy dir> <kustomize path inside it> <out.json>
# The YAML render is kept beside the JSON as <out>.yaml for inspection. Paths are repo-relative, of letters, digits and . _ - / only, without '..'; the output lies under build/.
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid, default the caller's).
set -eu
: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
run_user=${RUN_USER:-$(id -u):$(id -g)}

die() { echo "render-json: $1" >&2; exit 1; }
safe_path() {
	case "$2" in
	'' | /* | *..* | *[!A-Za-z0-9._/-]*) die "$1 '$2' must be a repo-relative path of letters, digits and . _ - / without '..'" ;;
	esac
}

[ $# -eq 3 ] || die "usage: render-json.sh <deploy dir> <kustomize path> <out.json>"
deploy_dir=$1; kustomize_path=$2; out=$3
safe_path "deploy directory" "$deploy_dir"; safe_path "kustomize path" "$kustomize_path"; safe_path "output file" "$out"
[ -d "$deploy_dir" ] || die "deploy directory '$deploy_dir' does not exist"
case "$out" in build/*.json) ;; *) die "output file '$out' must be a .json file under build/" ;; esac

rendered=${out%.json}.yaml
mkdir -p "$(dirname "$out")"
rm -f "$out" "$rendered"
docker run --rm --pull=never --network none --user "$run_user" -e HOME=/tmp -v "$(pwd -P)/$deploy_dir:/deploy:ro" "$K8S_TOOLS_IMAGE" kubectl kustomize "/deploy/$kustomize_path" > "$rendered" \
	|| { rm -f "$rendered"; die "kustomize failed on $deploy_dir/$kustomize_path"; }
K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE RUN_USER=$run_user sh make/gitops-yaml.sh yaml-json "$rendered" "$out"
