#!/bin/sh
# The part of make/yaml-check.sh that runs inside the k8s-tools image (tooling at /tools, the file read-only at /input).
# Usage: yaml-check-tools.sh <label> <jq program> <input file> <repo path of the file, for messages>
# Standard output: "ERR <reason>" lines (none: the file passed).
set -u
[ $# -eq 4 ] || { echo "yaml-check: usage: yaml-check-tools.sh <label> <jq program> <input file> <repo path>" >&2; exit 1; }
tool_prefix=$1
. make/yaml-lib.sh
scratch=$(mktemp -d) || die "cannot create a scratch directory"
trap 'rm -rf -- "$scratch"' EXIT
shown=$4
# The caller prefixes every message with the label, so the label die adds is dropped here.
if ! parsed=$(parse_into parse_single_document "$3" "the file"); then
	printf '%s\n' "$parsed" | sed "s|^ERR the file: $1: |ERR |"
	exit 0
fi
run_jq "the file" "$2"
