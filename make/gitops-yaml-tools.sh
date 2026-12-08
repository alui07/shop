#!/bin/sh
# The part of make/gitops-yaml.sh that runs inside the k8s-tools image (offline, read-only mounts). Except for check-tree, the repository is mounted at /work, current directory /work;
# check-tree sees the tooling at /tools (current directory), the staged k8s tree at /stage and the trust files at /trust, and nothing else of the repository (T22).
# Usage: gitops-yaml-tools.sh yaml-json <in.yaml> | check <route|project|application> <in.yaml> | values-json <values.yaml>
#        | check-tree <stage> <trust dir> <valkey image> <mailpit image> | check-kustomization <stage> <file>
#        | check-cloud <stage> <out dir> <realm file> <gitops overlay file> | cloud-render-check <context dir> <render json>   (make/cloud-guard.sh)
# Standard output: for yaml-json, check and values-json the first line is the JSON (a v1 List of the documents, or the merged values); the following lines are "ERR <reason>" and, for project, "WL <group><TAB><kind>".
# For check-tree, check-cloud and cloud-render-check every line is "ERR <reason>" (none: the input passed).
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
	if jq -r -L make -f "$program" "$@" "$scratch/json" > "$scratch/jq.out" 2> "$scratch/err"; then cat "$scratch/jq.out"; else report_stderr "$label" "$scratch/err"; fi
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

# The stage-only wrapper kustomization of the cloud guard (D84, E6): the three shop repositories of the cloud overlay with the digests of the gitops overlay. Digests are read the way verify-images reads them (overlay-lib)
# and must equal the parsed reading. Prints the wrapper as JSON on one line, or ERR lines (and returns 1).
cloud_wrapper() {
	file=$1
	if ! parse_into parse_single_document "$file" "gitops overlay"; then return 1; fi
	api=$(shop_digest "$file" api); web=$(shop_digest "$file" web); keycloak=$(shop_digest "$file" keycloak)
	jq -c --arg api "$api" --arg web "$web" --arg keycloak "$keycloak" '
		def digest: test("\\Asha256:[0-9a-f]{64}\\z") and (. != "sha256:" + ("0" * 64));
		{api: $api, web: $web, keycloak: $keycloak} as $text
		| (.items[0].images | if type == "array" then . else [] end | map(select(type == "object")) | map({key: (.name | tostring | ltrimstr("shop-")), value: .digest}) | from_entries) as $parsed
		| if ($text | to_entries | all(.value | digest)) and ($text == ($parsed | {api, web, keycloak})) then
			{apiVersion: "kustomize.config.k8s.io/v1beta1", kind: "Kustomization", resources: ["../cloud"],
			 images: [{name: "ghcr.io/alui07/shop/api", digest: $api}, {name: "ghcr.io/alui07/shop/web", digest: $web}, {name: "ghcr.io/alui07/shop/keycloak", digest: $keycloak}]}
		  else "ERR the gitops overlay digests are missing, zero, malformed, or read differently as text and as parsed YAML" end' "$scratch/json" > "$scratch/wrapper.out" 2> "$scratch/err" || { report_stderr "gitops overlay" "$scratch/err"; return 1; }
	case "$(cat "$scratch/wrapper.out")" in
	'"ERR '*) sed 's/^"//; s/"$//' "$scratch/wrapper.out"; return 1 ;;
	esac
	cat "$scratch/wrapper.out"
}

# The cloud guard in one container (stage read-only at <stage>, results in <out dir>): renders the base and the cloud overlay with the digests filled in, parses both (Helm plus the kyaml count), checks the committed
# cloud kustomization and the folder, and runs make/cloud-render.jq. Leaves render.yaml, render.json, base.json, shop.json, realm.json and kustomization.json in <out dir>.
# With mode update it writes expected.json (make/cloud-expected.jq over the render) after the render is parsed, and runs no check.
check_calico() {
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	parse_into parse_single_document "$1" "calico kustomization" || return 0
	run_jq calico make/calico-pins.jq
}

check_cloud() {
	stage=$1; out=$2; realm=$3; gitops=$4; mode=${5:-check}
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	. deploy/k8s-tools/overlay-lib.sh
	cloud_dir=$stage/k8s/overlays/cloud
	[ -f "$cloud_dir/kustomization.yaml" ] || { echo "ERR overlays/cloud/kustomization.yaml does not exist"; return 0; }
	# E6: the folder holds YAML files only, so no generator input, script or nested overlay joins the render unseen.
	find "$cloud_dir" -mindepth 1 \( ! -type f -o ! -name '[a-z]*.yaml' \) | sed "s|^$cloud_dir/||" | tr -c 'A-Za-z0-9 .,:_/@()=+[]\n-' '?' | sed 's|^|ERR overlays/cloud holds something that is not a regular .yaml file: |'
	tree=$scratch/tree
	cp -R "$stage/k8s" "$tree"
	mkdir -p "$tree/overlays/cloud-checked"
	wrapper=$(cloud_wrapper "$gitops") || { printf '%s\n' "$wrapper"; return 0; }
	printf '%s\n' "$wrapper" > "$tree/overlays/cloud-checked/kustomization.yaml"
	printf '%s\n' "$wrapper" | jq -c '.images | map({key: (.name | ltrimstr("ghcr.io/alui07/shop/")), value: "\(.name)@\(.digest)"}) | from_entries' > "$out/shop.json"
	if ! kubectl kustomize "$tree/base" > "$scratch/base.yaml" 2> "$scratch/err"; then report_stderr "kustomize failed on the base" "$scratch/err"; return 0; fi
	parse_into parse_documents "$scratch/base.yaml" "base" || return 0
	cp "$scratch/json" "$out/base.json"
	parse_into parse_single_document "$cloud_dir/kustomization.yaml" "cloud kustomization" || return 0
	jq -c '.items[0]' "$scratch/json" > "$out/kustomization.json"
	if ! kubectl kustomize "$tree/overlays/cloud-checked" > "$out/render.yaml" 2> "$scratch/err"; then
		report_stderr "kustomize failed on the cloud overlay" "$scratch/err"
		rm -f "$out/render.yaml"
		printf '{"items": []}\n' > "$out/render.json"
		printf '{}\n' > "$out/realm.json"
		cloud_render_check "$out" "$out/render.json" true
		return 0
	fi
	parse_into parse_documents "$out/render.yaml" "cloud render" || return 0
	cp "$scratch/json" "$out/render.json"
	if [ "$mode" = update ]; then write_expected "$out/expected.json"; return 0; fi
	read_realm "$realm" "$out/render.json" "$out/realm.json" || return 0
	cloud_render_check "$out" "$out/render.json"
}

# E35: the expected file is written only after the program ran and its output is a JSON object (an ERR line or a jq error never reaches the committed file).
write_expected() {
	if ! jq -L make -f make/cloud-expected.jq "$scratch/json" > "$scratch/expected.json" 2> "$scratch/err"; then report_stderr "expected file" "$scratch/err"; return 0; fi
	if ! jq -e 'type == "object"' "$scratch/expected.json" > /dev/null 2>&1; then echo "ERR the expected file program did not print a JSON object"; return 0; fi
	cp "$scratch/expected.json" "$1"
}

# E32: reads the realm the way Keycloak does. Keycloak replaces ${NAME:default} in the raw file bytes with the environment of the import container, and only then parses the JSON, so this reads the raw text:
# it refuses \u escapes (they hide a placeholder from the byte-level replacer), resolves each placeholder with the import container's env (a secretKeyRef value stands in as a fixed word; an unset name without
# a default stays as written, as in Keycloak), and walks the resolved text with jq --stream, which reports duplicate keys that a plain parse resolves silently. Writes {exact, placeholders, escape, duplicates, resolved}.
# Prints ERR lines when the file is not JSON.
read_realm() {
	realm=$1; render=$2; target=$3
	jq -c '[.items[]? | select(.kind == "Deployment" and .metadata.name == "keycloak") | .spec.template.spec.initContainers[]? | select(.name == "import") | .env[]? | select(type == "object" and (.name | type) == "string")
		| {key: .name, value: (if (.value | type) == "string" then .value elif has("valueFrom") then "secret-value" else "" end)}] | from_entries' "$render" > "$scratch/import-env.json" 2> "$scratch/err" || { report_stderr "cloud render" "$scratch/err"; return 1; }
	jq -Rs 'test("\\\\u")' "$realm" > "$scratch/escape.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	jq -Rs '[scan("\\$\\{([^}]*)\\}") | .[0]] | unique' "$realm" > "$scratch/placeholders.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	jq -Rrs --slurpfile env "$scratch/import-env.json" 'gsub("\\$\\{(?<n>[A-Za-z0-9_]+)(:(?<d>[^${}\\\\]*))?\\}"; if $env[0][.n] != null then $env[0][.n] else (.d // "${\(.n)}") end)' "$realm" > "$scratch/resolved.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	# A key path is a duplicate when it starts a second time. The position is the container the next event sits in: after a leaf, the leaf's parent (so a repeated key whose value is an empty container or an object starts again);
	# after a closing event, whose path is the last key of the closed container, the parent of that container. Closing events start no key.
	jq -c -n --stream 'def common($a; $b): ([$a, $b] | map(length) | min) as $m | ([range(0; $m) | select($a[.] != $b[.])] | first) // $m;
		reduce inputs as $event ({seen: {}, position: [], duplicates: []};
			$event[0] as $path | .seen as $seen
			| if ($event | length) == 1 then .position = $path[:-2]
			else
				([range(common($path; .position) + 1; ($path | length) + 1) | $path[:.]]) as $started
				| .duplicates += ([$started[] | select($seen[tojson])] | map(tojson))
				| .seen += ($started | map({key: tojson, value: true}) | from_entries)
				| .position = $path[:-1] end)
		| .duplicates | unique' "$scratch/resolved.json" > "$scratch/duplicates.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	jq -c '{sslRequired, smtpServer}' "$realm" > "$scratch/exact.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	jq -c '{sslRequired, smtpServer, users: has("users"), credentials: ([.. | objects | select(has("credentials"))] | length > 0)}' "$scratch/resolved.json" > "$scratch/resolved-fields.json" 2> "$scratch/err" || { report_stderr "realm file" "$scratch/err"; return 1; }
	jq -c -n --slurpfile exact "$scratch/exact.json" --slurpfile placeholders "$scratch/placeholders.json" --slurpfile escape "$scratch/escape.json" --slurpfile duplicates "$scratch/duplicates.json" --slurpfile resolved "$scratch/resolved-fields.json" \
		'{exact: $exact[0], placeholders: $placeholders[0], escape: $escape[0], duplicates: $duplicates[0], resolved: $resolved[0]}' > "$target"
}

# make/cloud-render.jq over <render json> with the context files of <context dir> (the files check_cloud leaves).
cloud_render_check() {
	if [ -z "${scratch:-}" ]; then scratch=$(mktemp -d) || die "cannot create a scratch directory"; trap 'rm -rf -- "$scratch"' EXIT; fi
	cp "$2" "$scratch/json"
	run_jq cloud make/cloud-render.jq --argjson only "${3:-false}" --slurpfile base "$1/base.json" --slurpfile shop "$1/shop.json" --slurpfile realm "$1/realm.json" --slurpfile envoy make/cloud-envoyproxy.expected.json --slurpfile expected make/cloud-render.expected.json --slurpfile kustomization "$1/kustomization.json"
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
check-cloud)
	[ $# -ge 5 ] && [ $# -le 6 ] || die "usage: check-cloud <stage> <out dir> <realm file> <gitops overlay file> [update]"
	check_cloud "$2" "$3" "$4" "$5" "${6:-check}" ;;
check-calico)
	[ $# -eq 2 ] || die "usage: check-calico <kustomization file>"
	check_calico "$2" ;;
cloud-render-check)
	[ $# -eq 3 ] || die "usage: cloud-render-check <context dir> <render json>"
	cloud_render_check "$2" "$3" ;;
*) die "unknown command '$command'" ;;
esac
