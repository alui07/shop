#!/bin/sh
# The part of make/gitops-yaml.sh that runs inside the k8s-tools image (offline, read-only mounts). Except for check-tree, the repository is mounted at /work, current directory /work;
# check-tree sees the tooling at /tools (current directory), the staged k8s tree at /stage and the trust files at /trust, and nothing else of the repository (T22).
# Usage: gitops-yaml-tools.sh yaml-json <in.yaml> | check <route|project|application> <in.yaml> | values-json <values.yaml>
#        | check-tree <stage> <trust dir> <valkey image> <mailpit image> | check-kustomization <stage> <file>
# Standard output: for yaml-json, check and values-json the first line is the JSON (a v1 List of the documents, or the merged values); the following lines are "ERR <reason>" and, for project, "WL <group><TAB><kind>".
# For check-tree every line is "ERR <reason>" (none: the tree passed).
set -u
die() { echo "gitops-yaml: $1" >&2; exit 1; }

# The probe prints exactly one line that starts with {; Helm adds comment and --- lines around it.
json_line() {
	lines=$(printf '%s\n' "$1" | grep -c '^{') || true
	[ "$lines" -eq 1 ] || die "the probe printed $lines JSON lines, expected exactly one"
	printf '%s\n' "$1" | grep '^{'
}

# Copies the input to a scratch file with a fixed safe name: the probe takes the path through --set-file, which splits on commas, and kustomize needs a file it can list.
stage_input() {
	work=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$work"' EXIT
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

# A kustomization file is not a kustomize resource (it has no metadata.name), so the kyaml cross-check cannot run on it. kustomize resolves a kustomization like Helm's parser:
# duplicate keys last-wins, anchors and merge keys the same, !!binary the same, YAML 1.1 booleans fail in kustomize (so closed). kustomize reads only the first document while
# Helm reads all of them, and the probe drops an empty one, so a file holding any --- line is refused: exactly one document.
parse_single_document() {
	grep -q '^---' "$1" && die "$1 holds a --- line: a kustomization must be exactly one YAML document"
	stage_input "$1"
	helm_documents "$1"
	[ "$count" -eq 1 ] || die "$1 holds $count YAML documents, expected exactly one"
	printf '%s\n' "$json"
}

# Prints the first lines of a failed tool's stderr as ERR lines, made printable (the text can quote the untrusted input).
report_stderr() {
	head -n 5 "$2" | tr -c 'A-Za-z0-9 .,:_/@()=+[]\n-' '?' | sed "s|^|ERR $1: |"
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
	if jq -r -f "$program" "$@" "$scratch/json" > "$scratch/jq.out" 2> "$scratch/err"; then cat "$scratch/jq.out"; else report_stderr "$label" "$scratch/err"; fi
}

check_kustomization() {
	stage=$1; file=$2
	label=${file#"$stage/"}
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	parse_into parse_single_document "$file" "$label" || return 0
	run_jq "$label" make/gitops-kustomization.jq --arg file "$label" --arg dir "$(dirname "${file#"$stage/k8s/"}")"
}

# Runs one of overlay-lib.sh's functions (the code verify-images reads the overlay with) in a subshell; its output goes to $scratch/lib.out and its complaints become ERR lines.
lib_check() {
	( "$@" ) > "$scratch/lib.out" 2> "$scratch/lib.err"
	code=$?
	[ -s "$scratch/lib.err" ] && head -n 5 "$scratch/lib.err" | sed 's/^error: //' | tr -c 'A-Za-z0-9 .,:_/@()=+[]\n-' '?' | sed 's|^|ERR |'
	return $code
}

# T3: the text reading (overlay-lib: verify-images, resolve-digests) and the parsed reading (kustomize, Helm) of the overlay must agree on what is deployed.
overlay_text_problems() {
	file=$1
	grep -q '^---' "$file" && echo "ERR the overlay holds a --- document separator (exactly one document)"
	total=$(grep -c '^images:' "$file") || true
	block=$(grep -c '^images:[[:space:]]*$' "$file") || true
	if [ "$total" -eq 0 ]; then echo "ERR no images: block"
	elif [ "$total" -ne 1 ] || [ "$block" -ne 1 ]; then echo "ERR the overlay must hold exactly one block-style images: line at column 0, found $total ($block block-style)"
	fi
	# T23: every top-level line is a comment, blank, indented, or a plain lower-camel key, so no tag, anchor, quote, ? key or flow form hides a key from the duplicate scan below.
	grep -n -v -e '^#' -e '^ ' -e '^$' -e '^[a-z][A-Za-z]*:\( \|$\)' "$file" | cut -d: -f1 | sed 's|^|ERR the overlay has a top-level line that is not a plain key (line number): |'
	sed -n 's/^\([a-z][A-Za-z]*\):.*/\1/p' "$file" | sort | uniq -d | sed 's|^|ERR top-level key appears twice in the overlay file: |'
	lib_check assert_shop_shape "$file" || true
	grep -q '^# *bootstrap' "$file" && echo "ERR bootstrap marker no longer allowed"
	for marker in source-commit rollback-to; do
		total=$(grep -c "^# *$marker" "$file") || true
		valid=$(header_count "$file" "^# $marker: ")
		[ "$total" -eq "$valid" ] || echo "ERR a '# $marker' line is malformed or below images: (want '# $marker: <40 lowercase hex>' above images:)"
		[ "$valid" -le 1 ] || echo "ERR # $marker is duplicated or out of order (expected source-commit, rollback-to)"
	done
	source_commit=; rollback_to=
	if lib_check header_value "$file" source-commit; then source_commit=$(cat "$scratch/lib.out"); fi
	if lib_check header_value "$file" rollback-to; then rollback_to=$(cat "$scratch/lib.out"); fi
	is_commit "$source_commit" || echo "ERR missing or malformed source-commit (want '# source-commit: <40 lowercase hex>')"
	if [ -n "$rollback_to" ]; then
		is_commit "$rollback_to" || echo "ERR malformed rollback-to (want '# rollback-to: <40 lowercase hex>')"
		[ "$rollback_to" = "$source_commit" ] || echo "ERR # rollback-to must equal source-commit"
		source_line=$(grep -n '^# source-commit: ' "$file" | head -n 1 | cut -d: -f1)
		rollback_line=$(grep -n '^# rollback-to: ' "$file" | head -n 1 | cut -d: -f1)
		[ -n "$source_line" ] && [ "$source_line" -lt "$rollback_line" ] || echo "ERR # rollback-to is duplicated or out of order (expected source-commit, rollback-to)"
	fi
	lib_check assert_no_placeholders "$file" || true
}

# The shop digests as the text readers see them, as a JSON object for gitops-overlay.jq.
text_digests() {
	api=$(shop_digest "$1" api); web=$(shop_digest "$1" web); keycloak=$(shop_digest "$1" keycloak)
	jq -n -c --arg api "$api" --arg web "$web" --arg keycloak "$keycloak" '{api: $api, web: $web, keycloak: $keycloak}'
}

check_overlay() {
	file=$1; valkey=$2; mailpit=$3
	shop=null
	overlay_text_problems "$file"
	parse_into parse_single_document "$file" "overlay" || return 0
	run_jq overlay make/gitops-overlay.jq --arg valkey "$valkey" --arg mailpit "$mailpit" --argjson text "$(text_digests "$file")" > "$scratch/overlay.out"
	sed -n '/^ERR /p' "$scratch/overlay.out"
	line=$(sed -n 's/^IMG //p' "$scratch/overlay.out")
	[ -z "$line" ] || shop=$line
}

# The sorted imageName set of the CNPG Clusters of the staged base: the render's CNPG images must be one of them (T10).
base_cnpg_images() {
	cnpg='[]'
	if ! kubectl kustomize "$1" > "$scratch/base.yaml" 2> "$scratch/err"; then report_stderr "base" "$scratch/err"; return 0; fi
	parse_into parse_documents "$scratch/base.yaml" "base" || return 0
	cnpg=$(jq -c '[.items[] | select(.kind == "Cluster" and (.apiVersion | type) == "string" and (.apiVersion | startswith("postgresql.cnpg.io/")) and (.spec | type) == "object") | .spec.imageName | select(type == "string")] | unique' "$scratch/json") || { echo "ERR base: the CNPG imageName set could not be read"; cnpg='[]'; }
}

check_trust() {
	trust=$1
	whitelist=null
	if parse_into parse_documents "$trust/project.yaml" "AppProject"; then
		run_jq AppProject make/gitops-project.jq > "$scratch/project.out"
		sed -n 's/^ERR /ERR AppProject: /p' "$scratch/project.out"
		if ! grep -q '^ERR ' "$scratch/project.out"; then
			whitelist=$(sed -n 's/^WL //p' "$scratch/project.out" | jq -R -s -c 'split("\n") | map(select(length > 0))')
		fi
	fi
	if parse_into parse_documents "$trust/application.yaml" "Application"; then
		run_jq Application make/gitops-application.jq | sed 's/^ERR /ERR Application: /'
	fi
}

check_tree() {
	stage=$1; trust=$2; valkey=$3; mailpit=$4
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	. deploy/k8s-tools/overlay-lib.sh
	overlay=$stage/k8s/overlays/gitops/kustomization.yaml
	check_overlay "$overlay" "$valkey" "$mailpit"
	find "$stage/k8s" -type f \( -name kustomization.yaml -o -name kustomization.yml -o -name Kustomization \) -exec sh -c '
		stage=$1; shift
		for file; do
			sh make/gitops-yaml-tools.sh check-kustomization "$stage" "$file" ||
				printf "ERR %s: the kustomization check did not finish\n" "$(printf "%s" "${file#"$stage/"}" | tr -c "A-Za-z0-9 .,:_/@()=+[]-" "?")"
		done' sh "$stage" {} +
	check_trust "$trust"
	base_cnpg_images "$stage/k8s/base"
	if ! kubectl kustomize "$stage/k8s/overlays/gitops" > "$scratch/render.yaml" 2> "$scratch/err"; then
		report_stderr "kustomize failed on the overlay" "$scratch/err"
		return 0
	fi
	parse_into parse_documents "$scratch/render.yaml" "render" || return 0
	run_jq render make/gitops-render.jq --arg valkey "$valkey" --arg mailpit "$mailpit" --argjson shop "$shop" --argjson cnpg "$cnpg" --argjson whitelist "$whitelist"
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
check-tree)
	[ $# -eq 5 ] || die "usage: check-tree <stage> <trust dir> <valkey image> <mailpit image>"
	check_tree "$2" "$3" "$4" "$5" ;;
check-kustomization)
	[ $# -eq 3 ] || die "usage: check-kustomization <stage> <file>"
	check_kustomization "$2" "$3" ;;
*) die "unknown command '$command'" ;;
esac
