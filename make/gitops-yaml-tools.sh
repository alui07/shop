#!/bin/sh
# The part of make/gitops-yaml.sh that runs inside the k8s-tools image (offline, repository mounted read-only at /work, current directory /work).
# Usage: gitops-yaml-tools.sh yaml-json <in.yaml> | check <route|project|application> <in.yaml> | values-json <values.yaml>
# Standard output: the first line is the JSON (a v1 List of the documents, or the merged values); the following lines are "ERR <reason>" and, for project, "WL <group><TAB><kind>".
set -u
die() { echo "gitops-yaml: $1" >&2; exit 1; }

# The probe prints exactly one line that starts with {; Helm adds comment and --- lines around it.
json_line() {
	lines=$(printf '%s\n' "$1" | grep -c '^{') || true
	[ "$lines" -eq 1 ] || die "the probe printed $lines JSON lines, expected exactly one"
	printf '%s\n' "$1" | grep '^{'
}

# Splits the file into documents with the probe chart, then lets kustomize (kyaml, the parser kubectl uses) read the same file: it rejects duplicate keys,
# which Helm's parser silently resolves, and must see as many objects as the probe.
parse_documents() {
	raw=$(helm template probe make/yaml-probe --set-file "input=$1") || die "$1 is not a stream of YAML mapping documents the guard accepts"
	json=$(json_line "$raw") || exit 1
	count=$(printf '%s\n' "$json" | jq '.items | length') || die "jq failed on the parsed $1"
	work=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$work"' EXIT
	cp "$1" "$work/documents.yaml"
	printf 'resources:\n  - documents.yaml\n' > "$work/kustomization.yaml"
	kustomized=$(kubectl kustomize "$work") || die "kustomize rejects $1 (a duplicate key, or a document it cannot read)"
	seen=$(printf '%s\n' "$kustomized" | grep -c '^kind: ') || true
	[ "$seen" = "$count" ] || die "$1 holds $count objects for Helm's parser and $seen for kustomize"
	printf '%s\n' "$json"
}

command=${1:-}
case "$command" in
yaml-json)
	[ $# -eq 2 ] || die "usage: yaml-json <in.yaml>"
	parse_documents "$2" ;;
check)
	[ $# -eq 3 ] || die "usage: check <kind> <in.yaml>"
	case "$2" in route | project | application) ;; *) die "unknown kind '$2'" ;; esac
	json=$(parse_documents "$3") || exit 1
	result=$(printf '%s\n' "$json" | jq -r -f "make/gitops-$2.jq") || die "make/gitops-$2.jq failed on $3"
	printf '%s\n' "$json"
	[ -z "$result" ] || printf '%s\n' "$result" ;;
values-json)
	[ $# -eq 2 ] || die "usage: values-json <values.yaml>"
	raw=$(helm template probe make/values-probe -f "$2") || die "Helm's values loader rejects $2"
	json=$(json_line "$raw") || exit 1
	result=$(printf '%s\n' "$json" | jq -r -f make/gitops-values.jq) || die "make/gitops-values.jq failed on $2"
	printf '%s\n' "$json"
	[ -z "$result" ] || printf '%s\n' "$result" ;;
*) die "unknown command '$command'" ;;
esac
