#!/bin/sh
# Parses and checks the files make gitops-up applies from the working tree (brief amendments M56 to M58, M62). Run from the repository root by make/gitops-guard.mk,
# make/argocd-config.mk and make/gitops-guard.sh. The parsing and the jq programs run in the k8s-tools image (make/gitops-yaml-tools.sh, --network none, read-only mounts; check-tree mounts only the stage, the trust files and the tooling, T22).
# Usage: gitops-yaml.sh <command> <arguments>
#   yaml-json <in.yaml> <out.json>            split into documents, parse each with Helm's parser, write one v1 List
#   values-json <values.yaml> <out.json>      Helm's values loader (all documents merged), checked by make/gitops-values.jq, write the values as JSON
#   check <route|project|application> <in.yaml> [<out.json> [<whitelist.tsv>]]   yaml-json, then the jq program of that kind (whitelist: project only)
#   check-tree <stage> <trust dir> <valkey image> <mailpit image>   one container: the staged overlay, every kustomization, the render and the AppProject and Application, checked as parsed JSON (make/gitops-guard.sh)
#   trust-check <source dir> <out dir>        check project.yaml, application.yaml, argocd-route.yaml and argocd-values.yaml; write project.json, application.json,
#                                             route.json, values.json and whitelist.tsv to the out directory (none of them remain after a failure)
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid, default the caller's).
# Paths are repo-relative, of letters, digits and . _ - / only, without '..'. Output files are written only after every check passed.
set -u
: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
run_user=${RUN_USER:-$(id -u):$(id -g)}
repo_root=$(pwd -P)

die() { printf '%s\n' "gitops-yaml: $1" >&2; exit 1; }
safe_name() {
	case "$2" in
	'' | /* | *..* | *[!A-Za-z0-9._/-]*) die "$1 '$2' must be a repo-relative path of letters, digits and . _ - / without '..'" ;;
	esac
}
safe_input() { safe_name "$1" "$2"; [ -f "$2" ] && [ ! -L "$2" ] || die "$1 '$2' is not a regular file"; }
safe_output() { safe_name "$1" "$2"; [ ! -d "$2" ] || die "$1 '$2' is a directory"; }
tools() { docker run --rm -i --pull=never --network none --user "$run_user" -e HOME=/tmp -v "$repo_root:/work:ro" -w /work "$K8S_TOOLS_IMAGE" sh make/gitops-yaml-tools.sh "$@"; }
# T22: kustomize must see nothing but the staged k8s tree, as Argo CD sees only the repository path. The stage is /stage, the trust files /trust, and the tooling is
# under /tools; none is reachable from another by a relative path inside the staged tree that Argo CD would resolve to something else.
tools_tree() {
	docker run --rm -i --pull=never --network none --user "$run_user" -e HOME=/tmp \
		-v "$repo_root/$stage:/stage:ro" -v "$repo_root/$trust:/trust:ro" \
		-v "$repo_root/make:/tools/make:ro" -v "$repo_root/deploy/k8s-tools/overlay-lib.sh:/tools/deploy/k8s-tools/overlay-lib.sh:ro" \
		-w /tools "$K8S_TOOLS_IMAGE" sh make/gitops-yaml-tools.sh check-tree /stage /trust "$1" "$2"
}
first_line() { printf '%s\n' "$1" | sed -n '1p'; }
rest_lines() { printf '%s\n' "$1" | sed -n '2,$p'; }
write_file() { mkdir -p "$(dirname "$2")" && printf '%s\n' "$1" > "$2.tmp" && mv "$2.tmp" "$2"; }

yaml_json() {
	safe_input "input file" "$1"; safe_output "output file" "$2"
	result=$(tools yaml-json "$1") || exit 1
	write_file "$(first_line "$result")" "$2"
}

# Prints the ERR lines of a tools result as "gitops-guard: <label>: <reason>" on stderr; returns 1 when there was one.
report() {
	problems=$(printf '%s\n' "$2" | sed -n 's/^ERR //p')
	[ -n "$problems" ] || return 0
	printf '%s\n' "$problems" | while read -r message; do printf '%s\n' "gitops-guard: $1: $message" >&2; done
	return 1
}

values_json() {
	safe_input "values file" "$1"; safe_output "output file" "$2"
	if grep -qF '{{' "$1"; then printf '%s\n' "gitops-guard: values: $1 contains '{{': the values must not hold templates (tpl, lookup and .Capabilities render differently at install than in helm template)" >&2; return 1; fi
	result=$(tools values-json "$1") || exit 1
	report values "$(rest_lines "$result")" || return 1
	write_file "$(first_line "$result")" "$2"
}

check_file() {
	kind=$1; in=$2; out=${3:-}; whitelist=${4:-}
	case "$kind" in
	route) label=route ;;
	project) label=AppProject ;;
	application) label=Application ;;
	*) die "unknown kind '$kind'" ;;
	esac
	safe_input "input file" "$in"
	[ -z "$out" ] || safe_output "output file" "$out"
	[ -z "$whitelist" ] || safe_output "whitelist file" "$whitelist"
	result=$(tools check "$kind" "$in") || exit 1
	report "$label" "$(rest_lines "$result")" || return 1
	[ -z "$whitelist" ] || write_file "$(rest_lines "$result" | sed -n 's/^WL //p')" "$whitelist"
	[ -z "$out" ] || write_file "$(first_line "$result")" "$out"
}

trust_check() {
	src=$1; out=$2
	safe_name "source directory" "$src"; safe_name "output directory" "$out"
	[ -d "$src" ] || die "source directory '$src' does not exist"
	mkdir -p "$out"
	outputs="$out/project.json $out/application.json $out/route.json $out/values.json $out/whitelist.tsv"
	rm -f $outputs
	status=0
	(check_file project "$src/project.yaml" "$out/project.json" "$out/whitelist.tsv") || status=1
	(check_file application "$src/application.yaml" "$out/application.json") || status=1
	(check_file route "$src/argocd-route.yaml" "$out/route.json") || status=1
	(values_json "$src/argocd-values.yaml" "$out/values.json") || status=1
	if [ $status -ne 0 ]; then rm -f $outputs; printf '%s\n' "gitops-guard: the files in $src fail the trust checks; nothing was written to $out" >&2; fi
	return $status
}

# Prints each ERR line of the tree check as "gitops-guard: <reason>" on stderr; returns 1 when there was one or the container failed.
check_tree() {
	stage=$1; trust=$2
	safe_name "stage directory" "$stage"; safe_name "trust directory" "$trust"
	result=$(tools_tree "$3" "$4") || { printf '%s\n' "gitops-guard: the tree check did not finish" >&2; return 1; }
	[ -n "$result" ] || return 0
	printf '%s\n' "$result" | while IFS= read -r line; do
		case "$line" in
		'ERR '*) printf '%s\n' "gitops-guard: ${line#ERR }" >&2 ;;
		*) printf '%s\n' "gitops-guard: unexpected output of the tree check" >&2 ;;
		esac
	done
	return 1
}

command=${1:-}
[ $# -gt 0 ] && shift
case "$command" in
yaml-json) [ $# -eq 2 ] || die "usage: yaml-json <in.yaml> <out.json>"; yaml_json "$1" "$2" ;;
values-json) [ $# -eq 2 ] || die "usage: values-json <values.yaml> <out.json>"; values_json "$1" "$2" ;;
check) [ $# -ge 2 ] && [ $# -le 4 ] || die "usage: check <kind> <in.yaml> [<out.json> [<whitelist.tsv>]]"; check_file "$@" ;;
check-tree) [ $# -eq 4 ] || die "usage: check-tree <stage> <trust dir> <valkey image> <mailpit image>"; check_tree "$@" ;;
trust-check) [ $# -eq 2 ] || die "usage: trust-check <source dir> <out dir>"; trust_check "$1" "$2" ;;
*) die "unknown command '$command'" ;;
esac
