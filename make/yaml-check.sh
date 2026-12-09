#!/bin/sh
# Generic check of one YAML file that must hold exactly one document: parse it (make/yaml-lib.sh parse_single_document: Helm's parser and the
# kustomize reading, no --- line) and run a jq program over the parsed JSON,
# in the k8s-tools image with --network none and only the file and the tooling mounted, read-only.
# Usage: yaml-check.sh <label> <jq program> <file>
#   label: [a-z0-9-]+, prefixes every message
#   jq program: make/*.jq, prints "ERR <reason>" per violation
#   file: a repo-relative regular file
# Exits 0 when the program printed nothing, else 1 with "<label>: <reason>" lines on stderr.
# Example: K8S_TOOLS_IMAGE=<image> sh make/yaml-check.sh calico-pins-check make/calico-pins.jq deploy/kind/calico/kustomization.yaml
# Environment: K8S_TOOLS_IMAGE (required), RUN_USER (uid:gid, default the caller's).
set -u
[ $# -eq 3 ] || { echo "yaml-check: usage: yaml-check.sh <label> <jq program> <file>" >&2; exit 1; }
label=$1; program=$2; file=$3
case $label in '' | *[!a-z0-9-]*) echo "yaml-check: the label must match [a-z0-9-]+" >&2; exit 1 ;; esac
tool_prefix=$label
. make/tools-run.sh
safe_input "jq program" "$program"; safe_input "file" "$file"
case $program in make/*.jq) ;; *) die "the jq program '$program' must be a make/*.jq file" ;; esac

input=/input/$(basename "$file")
result=$(isolated_tools -v "$repo_root/$file:$input:ro" "$K8S_TOOLS_IMAGE" sh make/yaml-check-tools.sh "$label" "$program" "$input" "$file") \
	|| die "the check did not finish"
print_errors "$label" "check" "$result"
