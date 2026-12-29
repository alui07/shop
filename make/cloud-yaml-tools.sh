#!/bin/sh
# The part of make/cloud-guard.sh that runs inside the k8s-tools image: offline, with only the mounts of make/tools-run.sh isolated_tools
# (the tooling at /tools, the current directory).
# Usage: cloud-yaml-tools.sh check-cloud <stage> <out dir> <realm file> <gitops overlay file> [update]
#        cloud-yaml-tools.sh render-check <context dir> <render json>
# Standard output: every line is "ERR <reason>" (none: the input passed).
# check-cloud leaves render.yaml, render.json, shop.json and realm.json in <out dir>;
# with update it writes expected.json (make/cloud-expected.jq over the render) and runs no property check.
set -u
tool_prefix=cloud-guard
. make/yaml-lib.sh
. deploy/k8s-tools/overlay-lib.sh

# The stage-only wrapper kustomization (D84, E6): the three shop repositories of the cloud overlay with the digests of the gitops overlay.
# Digests are read the way verify-images reads them (overlay-lib) and must equal the parsed reading.
# Prints the wrapper as one JSON line, or ERR lines (and returns 1).
cloud_wrapper() {
	parse_into parse_single_document "$1" "gitops overlay" || return 1
	api=$(shop_digest "$1" api); web=$(shop_digest "$1" web); keycloak=$(shop_digest "$1" keycloak)
	jq -r --arg api "$api" --arg web "$web" --arg keycloak "$keycloak" '
		def digest: test("\\Asha256:[0-9a-f]{64}\\z") and (. != "sha256:" + ("0" * 64));
		{api: $api, web: $web, keycloak: $keycloak} as $text
		| (.items[0].images | if type == "array" then . else [] end | map(select(type == "object"))
			| map({key: (.name | tostring | ltrimstr("shop-")), value: .digest}) | from_entries) as $parsed
		| if ($text | to_entries | all(.value | digest)) and ($text == ($parsed | {api, web, keycloak})) then
			{apiVersion: "kustomize.config.k8s.io/v1beta1", kind: "Kustomization", resources: ["../cloud"],
			 images: [{name: "ghcr.io/alui07/shop/api", digest: $api}, {name: "ghcr.io/alui07/shop/web", digest: $web},
			          {name: "ghcr.io/alui07/shop/keycloak", digest: $keycloak}]} | tojson
		  else "ERR the gitops overlay digests are missing, zero, malformed, or read differently as text and as parsed YAML" end' \
		"$scratch/json" > "$scratch/wrapper.out" 2> "$scratch/err" || { report_jq_failure "gitops overlay" "$scratch/err"; return 1; }
	cat "$scratch/wrapper.out"
	case "$(cat "$scratch/wrapper.out")" in 'ERR '*) return 1 ;; esac
}

# E6: the folder holds YAML files only, so no generator input, script or nested overlay joins the render unseen.
check_cloud_folder() {
	find "$1" -mindepth 1 \( ! -type f -o ! -name '[a-z]*.yaml' \) | sed "s|^$1/||" | tr -c 'A-Za-z0-9 .,:_/@()=+[]\n-' '?' \
		| sed 's|^|ERR overlays/cloud holds something that is not a regular .yaml file: |'
}

# E35: the expected file is written only after the program ran and its output is a JSON object (an ERR line or a jq error never reaches the committed file).
write_expected() {
	if ! jq -L make -f make/cloud-expected.jq "$scratch/json" > "$scratch/expected.json" 2> "$scratch/err"; then
		report_jq_failure "expected file" "$scratch/err"
		return 0
	fi
	if ! jq -e 'type == "object"' "$scratch/expected.json" > /dev/null 2>&1; then
		echo "ERR the expected file program did not print a JSON object"
		return 0
	fi
	cp "$scratch/expected.json" "$1"
}

# E32: reads the realm the way Keycloak does.
# Keycloak replaces ${NAME:default} in the raw file bytes with the environment of the import container, and only then parses the JSON, so this reads
# the raw text:
#   - it refuses \u escapes, which hide a placeholder from the byte-level replacer;
#   - it resolves each placeholder with the import container's env (a secretKeyRef value stands in as a fixed word; an unset name without a default
#     stays as written, as in Keycloak);
#   - it walks the resolved text with jq --stream, which reports duplicate keys that a plain parse resolves silently.
# Writes {exact, placeholders, escape, duplicates, resolved} to <target>; prints ERR lines when the file is not exactly one JSON value.
read_realm() {
	realm=$1; render=$2; target=$3
	jq -Rrs --slurpfile render "$render" '
		($render[0]
		 | [.items[]? | select(.kind == "Deployment" and .metadata.name == "keycloak")
		    | .spec.template.spec.initContainers[]? | select(.name == "import")
		    | .env[]? | select(type == "object" and (.name | type) == "string")
		    | {key: .name, value: (if (.value | type) == "string" then .value elif has("valueFrom") then "secret-value" else "" end)}]
		 | from_entries) as $env
		| gsub("\\$\\{(?<n>[A-Za-z0-9_]+)(:(?<d>[^${}\\\\]*))?\\}"; if $env[.n] != null then $env[.n] else (.d // "${\(.n)}") end)' \
		"$realm" > "$scratch/resolved.json" 2> "$scratch/err" || { report_jq_failure "realm file" "$scratch/err"; return 1; }
	# A key path is a duplicate when it starts a second time.
	# The position is the container the next event sits in: after a leaf, the leaf's parent (so a repeated key whose value is an empty container or an
	# object starts again); after a closing event, whose path is the last key of the closed container, the parent of that container.
	# Closing events start no key (E37).
	jq -c -n --stream '
		def common($a; $b): ([$a, $b] | map(length) | min) as $m | ([range(0; $m) | select($a[.] != $b[.])] | first) // $m;
		reduce inputs as $event ({seen: {}, position: [], duplicates: []};
			$event[0] as $path | .seen as $seen
			| if ($event | length) == 1 then .position = $path[:-2]
			  else
				([range(common($path; .position) + 1; ($path | length) + 1) | $path[:.]]) as $started
				| .duplicates += ([$started[] | select($seen[tojson])] | map(tojson))
				| .seen += ($started | map({key: tojson, value: true}) | from_entries)
				| .position = $path[:-1]
			  end)
		| .duplicates | unique' "$scratch/resolved.json" > "$scratch/duplicates.json" 2> "$scratch/err" \
		|| { report_jq_failure "realm file" "$scratch/err"; return 1; }
	jq -c -n --rawfile raw "$realm" --rawfile resolved "$scratch/resolved.json" --slurpfile duplicates "$scratch/duplicates.json" '
		{exact: ($raw | fromjson | {sslRequired, registrationAllowed, smtpServer}),
		 placeholders: ([$raw | scan("\\$\\{([^}]*)\\}") | .[0]] | unique),
		 escape: ($raw | test("\\\\u")),
		 duplicates: $duplicates[0],
		 resolved: ($resolved | fromjson
			| {sslRequired, smtpServer, users: has("users"), credentials: ([.. | objects | select(has("credentials"))] | length > 0)})}' \
		> "$target" 2> "$scratch/err" || { report_jq_failure "realm file" "$scratch/err"; return 1; }
}

# make/cloud-render.jq over <render json> with shop.json and realm.json of <context dir>.
render_problems() {
	cp "$2" "$scratch/json"
	run_jq cloud make/cloud-render.jq --slurpfile shop "$1/shop.json" --slurpfile realm "$1/realm.json" \
		--slurpfile envoy make/cloud-envoyproxy.expected.json --slurpfile expected make/cloud-render.expected.json
}

# The cloud guard in one container (stage read-only at <stage>, results in <out dir>): checks the committed cloud kustomization
# (make/cloud-kustomization.jq) and the folder, renders the overlay with the digests filled in, parses the render (Helm plus the kyaml count)
# and runs make/cloud-render.jq.
check_cloud() {
	stage=$1; out=$2; realm=$3; gitops=$4; mode=${5:-check}
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	cloud_dir=$stage/k8s/overlays/cloud
	[ -f "$cloud_dir/kustomization.yaml" ] || { echo "ERR overlays/cloud/kustomization.yaml does not exist"; return 0; }
	stray=$(check_cloud_folder "$cloud_dir")
	if [ -n "$stray" ]; then printf '%s\n' "$stray"; [ "$mode" != update ] || return 0; fi
	if [ "$mode" != update ]; then
		if parse_into parse_single_document "$cloud_dir/kustomization.yaml" "cloud kustomization"; then run_jq "cloud kustomization" make/cloud-kustomization.jq; fi
	fi
	tree=$scratch/tree
	cp -R "$stage/k8s" "$tree"
	mkdir -p "$tree/overlays/cloud-checked"
	wrapper=$(cloud_wrapper "$gitops") || { printf '%s\n' "$wrapper"; return 0; }
	printf '%s\n' "$wrapper" > "$tree/overlays/cloud-checked/kustomization.yaml"
	printf '%s\n' "$wrapper" \
		| jq -c '.images | map({key: (.name | ltrimstr("ghcr.io/alui07/shop/")), value: "\(.name)@\(.digest)"}) | from_entries' > "$out/shop.json"
	if ! kubectl kustomize "$tree/overlays/cloud-checked" > "$out/render.yaml" 2> "$scratch/err"; then
		echo "ERR kustomize failed on the cloud overlay"
		report_stderr "kustomize" "$scratch/err"
		rm -f "$out/render.yaml"
		return 0
	fi
	parse_into parse_documents "$out/render.yaml" "cloud render" || return 0
	cp "$scratch/json" "$out/render.json"
	if [ "$mode" = update ]; then write_expected "$out/expected.json"; return 0; fi
	read_realm "$realm" "$out/render.json" "$out/realm.json" || return 0
	render_problems "$out" "$out/render.json"
}

render_check() {
	scratch=$(mktemp -d) || die "cannot create a scratch directory"
	trap 'rm -rf -- "$scratch"' EXIT
	render_problems "$1" "$2"
}

case "${1:-}" in
check-cloud)
	[ $# -ge 5 ] && [ $# -le 6 ] || die "usage: check-cloud <stage> <out dir> <realm file> <gitops overlay file> [update]"
	check_cloud "$2" "$3" "$4" "$5" "${6:-check}" ;;
render-check)
	[ $# -eq 3 ] || die "usage: render-check <context dir> <render json>"
	render_check "$2" "$3" ;;
*) die "unknown command '${1:-}'" ;;
esac
