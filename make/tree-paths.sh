# Path checks shared by make/gitops-guard.sh and make/cloud-guard.sh (sourced; POSIX sh). The caller sets guard_name before sourcing (it prefixes every message).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink (A35); the staged tree is rebuilt from the inputs, so none may hold a symlink.
repo_root=$(pwd -P)

# safe_path <what> <path>: exits when the path is absolute, holds '..', does not exist or resolves through a symbolic link.
safe_path() {
	case "$2" in
	'' | /* | .. | ../* | */.. | */../*) printf '%s\n' "$guard_name: $1 must be a repo-relative path without '..', got '$2'" >&2; exit 1 ;;
	esac
	lexical=$repo_root/$(printf '%s\n' "$2" | sed -e 's|//\{1,\}|/|g' -e 's|^\(\./\)*||' -e 's|/\{1,\}$||' -e 's|/\./|/|g')
	[ "$(realpath -- "$2" 2>/dev/null)" = "$lexical" ] || { printf '%s\n' "$guard_name: $1 '$2' resolves through a symbolic link or does not exist" >&2; exit 1; }
}

# reject_symlinks <tree>...: exits on the first symbolic link under any of the trees.
reject_symlinks() {
	for tree in "$@"; do
		link=$(find "$tree" -type l | head -n 1)
		[ -z "$link" ] || { printf '%s\n' "$guard_name: symbolic link in the tree: $link" >&2; exit 1; }
	done
}

# safe_stage <required prefix, e.g. build/gitops-guard> <stage>: the staging directory lies below the prefix and holds no '.' or '..' segment.
safe_stage() {
	case "$2" in
	"$1"/?*) ;;
	*) printf '%s\n' "$guard_name: staging directory must be under $1/, got '$2'" >&2; exit 1 ;;
	esac
	case "$2" in
	*/.. | */../* | */./* | */.) printf '%s\n' "$guard_name: staging directory must not hold '.' or '..' segments: '$2'" >&2; exit 1 ;;
	esac
}
