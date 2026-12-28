# The host side of gitops-guard.sh --overlay public (sourced; POSIX sh; needs make/tree-paths.sh and the guard's fail()).
# Stages the server files of the tree under test and the expected file, as data, beside the staged k8s tree.
# The folders are siblings of PUBLIC_SERVER_DIR, so a tree under test cannot be checked against this checkout's values files by leaving one out.
public_server_files="k3s-config.yaml envoy-proxy-admin.yaml network-policies-admin.yaml certificate.yaml issuer-selfsigned.yaml issuer-staging.yaml issuer-production.yaml cert-manager-values.yaml"
public_kind_files="cnpg-values.yaml envoy-gateway-values.yaml gatewayclass.yaml"
public_gitops_files="argocd-values.yaml network-policies.yaml project.yaml application.yaml"

# stage_folder <folder> <name below the stage> <files...>
stage_folder() {
	source_dir=$1 target=$2
	shift 2
	safe_path "a directory of the files platform.sh applies" "$source_dir"
	reject_symlinks "$source_dir"
	mkdir -p "$target"
	for staged_file in "$@"; do
		[ -f "$source_dir/$staged_file" ] || { printf '%s\n' "gitops-guard: $source_dir/$staged_file does not exist" >&2; exit 1; }
		cp "$source_dir/$staged_file" "$target/"
	done
}

stage_public() {
	server_dir=${PUBLIC_SERVER_DIR:-deploy/server}
	expected_file=${PUBLIC_EXPECTED:-make/public-render.expected.json}
	safe_path "the server directory" "$server_dir"
	deploy_root=$(dirname "$server_dir")
	stage_folder "$server_dir" "$1/files/server" $public_server_files
	stage_folder "$deploy_root/kind" "$1/files/kind" $public_kind_files
	stage_folder "$deploy_root/gitops" "$1/files/gitops" $public_gitops_files
	# A manifest nobody checks must not appear beside the checked ones.
	unchecked=$(find "$server_dir" -name '*.yaml' -o -name '*.yml' -o -name '*.json' | sed "s|^$server_dir/||")
	for server_file in $public_server_files; do
		unchecked=$(printf '%s\n' "$unchecked" | grep -vxF -- "$server_file")
	done
	[ -z "$unchecked" ] || fail "unchecked manifest in $server_dir: $(printf '%s' "$unchecked" | tr '\n' ' ' | tr -c 'A-Za-z0-9 ._/-' '?')"
	if [ -z "$update" ]; then
		safe_path "the expected file" "$expected_file"
		cp "$expected_file" "$1/expected.json"
	fi
}
