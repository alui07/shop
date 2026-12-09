# The host side of the scripts that run YAML tools in the k8s-tools image (make/gitops-yaml.sh, make/cloud-guard.sh, make/yaml-check.sh).
# Sourced (POSIX sh) from the repository root.
# The caller sets tool_prefix (the prefix of its messages) before sourcing.
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid, default the caller's).
: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
run_user=${RUN_USER:-$(id -u):$(id -g)}
repo_root=$(pwd -P)

die() { printf '%s\n' "${tool_prefix:?}: $1" >&2; exit 1; }
case $repo_root in *[[:space:]]*) die "the repository path must not hold whitespace" ;; esac

# Paths are repo-relative, of letters, digits and . _ - / only, without '..'; inputs are regular files, never symbolic links, and outputs are not directories.
safe_name() {
	case "$2" in
	'' | /* | *..* | *[!A-Za-z0-9._/-]*) die "$1 '$2' must be a repo-relative path of letters, digits and . _ - / without '..'" ;;
	esac
}
safe_input() { safe_name "$1" "$2"; [ -f "$2" ] && [ ! -L "$2" ] || die "$1 '$2' is not a regular file"; }
safe_output() { safe_name "$1" "$2"; [ ! -d "$2" ] || die "$1 '$2' is a directory"; }

# T22, K15: the tools must see nothing but the mounts the caller names and the tooling (make/ and overlay-lib.sh at /tools, the working directory),
# so kustomize cannot climb out of a staged tree.
# isolated_tools [-v <host path>:<container path>:ro|rw]... <image> <command> [arguments...]: runs one container without network.
# Only -v options may precede the image, and each says ro or rw.
isolated_tools() {
	want_mount=false
	for word in "$@"; do
		if $want_mount; then
			case $word in *:ro | *:rw) ;; *) die "mount '$word' must end in :ro or :rw" ;; esac
			want_mount=false
		elif [ "$word" = -v ]; then want_mount=true
		elif [ "$word" = "$K8S_TOOLS_IMAGE" ]; then break
		else die "only -v options may precede the image, got '$word'"
		fi
	done
	docker run --rm -i --pull=never --network none --user "$run_user" -e HOME=/tmp \
		-v "$repo_root/make:/tools/make:ro" -v "$repo_root/deploy/k8s-tools/overlay-lib.sh:/tools/deploy/k8s-tools/overlay-lib.sh:ro" -w /tools "$@"
}

# print_errors <prefix> <what> <tools output>: each ERR line as "<prefix>: <reason>" on stderr; returns 1 when there was one.
print_errors() {
	[ -n "$3" ] || return 0
	printf '%s\n' "$3" | while IFS= read -r line; do
		case "$line" in
		'ERR '*) printf '%s\n' "$1: ${line#ERR }" >&2 ;;
		*) printf '%s\n' "$1: unexpected output of the $2" >&2 ;;
		esac
	done
	return 1
}
