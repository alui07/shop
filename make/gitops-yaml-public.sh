# The checks of overlays/public that run inside the k8s-tools image; sourced by make/gitops-yaml-tools.sh check-tree, after the shared checks have
# left the parsed render in $scratch/json. make/public-render.jq holds the rules.

# parse_to <parse function> <file> <label> <JSON file>: parse_into, with the result moved aside.
parse_to() {
	parse_into "$1" "$2" "$3" || return 1
	cp "$scratch/json" "$4"
}

# k3s-config.yaml and the Helm values files are plain mappings, not Kubernetes objects. A ConfigMap header lets kustomize read one, so a duplicate key
# (which Helm's parser resolves silently) is refused, and a second document or an apiVersion, kind or metadata key of its own fails too.
parse_mapping() {
	{ printf 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: mapping\n'; cat "$1"; } > "$scratch/mapping.yaml" || die "cannot read $1"
	json=$(parse_documents "$scratch/mapping.yaml") || exit 1
	printf '%s\n' "$json" | jq -c 'if (.items | length) == 1 then {apiVersion: "v1", kind: "List", items: [.items[0] | del(.apiVersion, .kind, .metadata)]} else error("not one document") end'
}

# The files platform.sh applies as one object {"<folder>/<file>": [documents]}, the two from the k8s tree read raw; returns 1 when one does not parse.
server_documents() {
	printf '{}' > "$scratch/server.json"
	for path in "$1"/files/*/*.yaml "$1/k8s/base/namespace.yaml" "$1/k8s/components/public/envoy-proxy.yaml"; do
		file=${path#"$1/files/"}
		file=${file#"$1/k8s/"}
		case $file in *-values.yaml | server/k3s-config.yaml) parser=parse_mapping ;; *) parser=parse_documents ;; esac
		parse_to "$parser" "$path" "$file" "$scratch/one.json" || return 1
		jq -c --arg file "$file" --slurpfile one "$scratch/one.json" '.[$file] = $one[0].items' "$scratch/server.json" > "$scratch/server.next" \
			|| { echo "ERR $file: could not be collected"; return 1; }
		mv "$scratch/server.next" "$scratch/server.json"
	done
}

# A38: one JSON object in the form jq -S writes, so the reviewed diff holds what the guard compares: no padding and no key twice.
canonical_expected() {
	jq -e -s 'length == 1 and (.[0] | type == "object")' "$1" > /dev/null 2>&1 && jq -S . "$1" 2> /dev/null | cmp -s - "$1"
}

# Prints yes unless the realm file repeats no key at any depth: jq's streaming parser reports every occurrence, the parsed value keeps one, and each
# occurrence holds at least one event, so the two counts differ exactly when a key is repeated. A file jq cannot read counts as repeating one.
realm_duplicates() {
	jq -r '[.items[] | select(.kind == "ConfigMap") | .data["shop-users-0.json"] | strings] | first // empty' "$1" > "$scratch/realm.json" || { echo yes; return; }
	jq -c --stream . "$scratch/realm.json" > "$scratch/realm.raw" 2> /dev/null && jq -c tostream "$scratch/realm.json" > "$scratch/realm.parsed" 2> /dev/null \
		&& [ "$(wc -l < "$scratch/realm.raw")" = "$(wc -l < "$scratch/realm.parsed")" ] || echo yes
}

# The source-commit and rollback-to markers of an overlay, read the way verify-images reads them (overlay-lib.sh; their shape is checked above).
marker() { ( header_value "$1" "$2" ) 2> /dev/null || echo unreadable; }

check_public() {
	stage=$1; update=$2
	cp "$scratch/json" "$scratch/render.json"
	server_documents "$stage" || return 0
	if [ -n "$update" ]; then
		if ! jq -S -L make -f make/public-render.jq --arg mode update --slurpfile server "$scratch/server.json" "$scratch/render.json" > "$scratch/snapshot" 2> "$scratch/err"; then
			report_jq_failure "expected file" "$scratch/err"
			return 0
		fi
		sed 's/^/SNAP /' "$scratch/snapshot"
		return 0
	fi
	gitops=$stage/k8s/overlays/gitops/kustomization.yaml
	public=$stage/k8s/overlays/public/kustomization.yaml
	parse_to parse_single_document "$gitops" "gitops overlay" "$scratch/gitops.json" || return 0
	parse_to parse_single_document "$public" "public overlay" "$scratch/public.json" || return 0
	if ! canonical_expected "$stage/expected.json"; then
		echo "ERR public: the expected file is not in its canonical form (jq -S ., no duplicate keys): run make public-guard-expected-update"
		return 0
	fi
	cp "$scratch/render.json" "$scratch/json"
	run_jq "public render" make/public-render.jq --arg mode check --arg realm_duplicates "$(realm_duplicates "$scratch/render.json")" \
		--arg gitops_commit "$(marker "$gitops" source-commit)" --arg public_commit "$(marker "$public" source-commit)" \
		--arg gitops_rollback "$(marker "$gitops" rollback-to)" --arg public_rollback "$(marker "$public" rollback-to)" \
		--slurpfile server "$scratch/server.json" --slurpfile gitops "$scratch/gitops.json" --slurpfile public "$scratch/public.json" \
		--slurpfile expected "$stage/expected.json"
}
