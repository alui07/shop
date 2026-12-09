# Helpers that parse YAML inside the k8s-tools image and run jq programs over the parsed JSON.
# Sourced (POSIX sh) by make/gitops-yaml-tools.sh, make/cloud-yaml-tools.sh and make/yaml-check-tools.sh; the current directory holds make/
# (the repository at /work, or the tooling at /tools).
# The caller sets tool_prefix (the prefix of its die messages) before sourcing.
# Helpers use the caller's $scratch (a directory the caller removes at exit) and set no trap of their own when it exists;
# without one, stage_input makes its own and removes it at exit.
die() { echo "${tool_prefix:?}: $1" >&2; exit 1; }

# The probe prints exactly one line that starts with {; Helm adds comment and --- lines around it.
json_line() {
	lines=$(printf '%s\n' "$1" | grep -c '^{') || true
	[ "$lines" -eq 1 ] || die "the probe printed $lines JSON lines, expected exactly one"
	printf '%s\n' "$1" | grep '^{'
}

# Copies the input to a scratch file with a fixed safe name: the probe takes the path through --set-file, which splits on commas, and kustomize needs a file
# it can list.
stage_input() {
	if [ -z "${scratch:-}" ]; then
		scratch=$(mktemp -d) || die "cannot create a scratch directory"
		trap 'rm -rf -- "$scratch"' EXIT
	fi
	work=$(mktemp -d "$scratch/input-XXXXXX") || die "cannot create a scratch directory"
	cp "$1" "$work/documents.yaml" || die "cannot read $1"
}

helm_documents() {
	raw=$(helm template probe make/yaml-probe --set-file "input=$work/documents.yaml") || die "$1 is not a stream of YAML mapping documents the guard accepts"
	json=$(json_line "$raw") || exit 1
	count=$(printf '%s\n' "$json" | jq '.items | length') || die "jq failed on the parsed $1"
}

# Splits the file into documents with the probe chart, then lets kustomize (kyaml, the parser kubectl uses) read the same file: it rejects duplicate keys,
# which Helm's parser silently resolves, and must see as many objects as the probe.
parse_documents() {
	stage_input "$1"
	helm_documents "$1"
	printf 'resources:\n  - documents.yaml\n' > "$work/kustomization.yaml"
	kustomized=$(kubectl kustomize "$work") || die "kustomize rejects $1 (a duplicate key, or a document it cannot read)"
	seen=$(printf '%s\n' "$kustomized" | grep -c '^kind: ') || true
	[ "$seen" = "$count" ] || die "$1 holds $count objects for Helm's parser and $seen for kustomize"
	printf '%s\n' "$json"
}

# A kustomization file is not a kustomize resource (it has no metadata.name), so the kyaml cross-check cannot run on it.
# kustomize resolves a kustomization like Helm's parser: duplicate keys last-wins, anchors, merge keys and !!binary the same;
# YAML 1.1 booleans fail in kustomize, so they are closed.
# kustomize reads only the first document while Helm reads all of them, and the probe drops an empty one,
# so a file holding any --- line is refused: exactly one document.
parse_single_document() {
	shown=${shown:-$1}
	grep -q '^---' "$1" && die "$shown holds a --- line: a kustomization must be exactly one YAML document"
	stage_input "$1"
	helm_documents "$shown"
	[ "$count" -eq 1 ] || die "$shown holds $count YAML documents, expected exactly one"
	printf '%s\n' "$json"
}

# Prints the first lines of a failed tool's stderr as ERR lines, made printable (the text can quote the untrusted input).
report_stderr() {
	head -n 5 "$2" | tr -c 'A-Za-z0-9 .,:_/@()=+[]\n-' '?' | sed "s|^|ERR $1: |"
}

# A failed jq always prints a fixed ERR line before its stderr, so a jq killed with an empty stderr cannot read as a clean result.
report_jq_failure() {
	echo "ERR $1 failed"
	report_stderr "$1" "$2"
}

# parse_into <parse function> <input file> <label>: JSON to $scratch/json; on failure prints ERR lines and returns 1.
parse_into() {
	if ( "$1" "$2" ) > "$scratch/json" 2> "$scratch/err"; then return 0; fi
	report_stderr "$3" "$scratch/err"
	return 1
}

# run_jq <label> <program> [jq options]: the program over $scratch/json; prints its output lines, or an ERR line when jq fails.
run_jq() {
	label=$1; program=$2; shift 2
	if jq -r -L make -f "$program" "$@" "$scratch/json" > "$scratch/jq.out" 2> "$scratch/err"; then
		cat "$scratch/jq.out"
	else
		report_jq_failure "$label" "$scratch/err"
	fi
}
