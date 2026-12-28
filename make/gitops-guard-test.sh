#!/bin/sh
# Runs the cases of deploy/k8s/testdata/gitops-guard/cases/*.json (one file per rule group, each a JSON list) through make/gitops-guard.sh with make/run-fixtures.sh (brief D3, T4, T6, T7, T15).
# Called by make gitops-guard-test, and with GUARD_OVERLAY=public by make public-guard-test (cases of deploy/k8s/testdata/public-guard, run with
# gitops-guard.sh --overlay public; "the real overlay" below is then overlays/public). Usage: gitops-guard-test.sh <cases directory> <guard trust dir>
# A case is {name, expect, ...}: name starts with good- (expect "pass") or bad- (expect: text the guard must print). Inputs, all optional and relative to the real tree:
#   overlay_jq     jq expression over the parsed real overlay (helpers in lib.jq in the fixtures directory; body("<file>") is the text of files/<file>); the result is written in the overlay's block layout
#   format         "json": write the result of overlay_jq as JSON instead (the guard must refuse that form)
#   overlay_sed    sed script over the real overlay text (comment markers, syntax variants); overlay_sed_file: the script is files/<name>
#   overlay_text   name of a full overlay file in the fixtures' overlays/ directory (hand-written attack files)
#   files          {path below deploy/k8s: file text} laid over the staged copy of deploy/k8s; files_from: {path: name of a file in files/} the same, from files
#   base_edit      {path below deploy/k8s: sed script} applied to the real file, laid over the staged copy
#   versions_sed   sed script over deploy/versions.mk, passed as the versions file of the tree under test
#   versions_path  path passed as the versions file; k8s_dir  path passed as the k8s directory (symlink and path-safety cases)
#   trust_sed      {project.yaml or application.yaml: sed script} over the trust copy in <guard trust dir>
#   deploy_sed     (public) {path below deploy/ in server, kind or gitops: sed script} over a copy of those three folders
#   deploy_files   (public) {path: file text} added to or replacing files in that copy
#   expected_sed   (public) sed script over a copy of make/public-render.expected.json
# The public cases all run in one tools container, which keeps each parsed file for the next case (make/gitops-parse-cache.sh).
# The texts in files/ are .txt, so the Trivy configuration scan does not read them as manifests. Case names are unique across all the group files. Every case's inputs are built under build/gitops-guard-cases/<name>/ inside one k8s-tools container (jq and sed from the image), never under the guard's stage directory.
# Environment: K8S_TOOLS_IMAGE, RUN_USER, GITOPS_BASE_VERSIONS_FILE (default deploy/versions.mk), GITOPS_VERSIONS_FILE (default deploy/versions.mk).
set -eu

guard_overlay=${GUARD_OVERLAY:-gitops}
cases_dir=build/$guard_overlay-guard-cases
real_overlay=deploy/k8s/overlays/$guard_overlay/kustomization.yaml

build_cases() {
	cases=$1; trust=$2; fixtures=$(dirname "$cases")
	work=$(mktemp -d); trap 'rm -rf -- "$work"' EXIT
	helm template probe make/yaml-probe --set-file "input=$real_overlay" | grep '^{' | jq -c '.items[0]' > "$work/real.json"
	sed '/^[^#]/,$d' "$real_overlay" > "$work/header.txt"
	: > "$cases_dir/cases.tsv"
	jq -c '.[]' "$cases"/*.json > "$work/cases.jsonl"
	duplicates=$(jq -r '.name' "$work/cases.jsonl" | sort | uniq -d)
	[ -z "$duplicates" ] || { echo "duplicate case names: $duplicates" >&2; exit 1; }
	for body in "$fixtures"/files/*; do [ -e "$body" ] || continue; jq -Rs --arg name "$(basename "$body")" '{($name): .}' "$body"; done | jq -s 'add' > "$work/bodies.json"
	while IFS= read -r line; do
		printf '%s\n' "$line" > "$work/case.json"
		name=$(jq -r '.name' "$work/case.json")
		field() { jq -r --arg field "$1" '.[$field] // empty' "$work/case.json"; }
		case $name in '' | *[!a-z0-9-]*) echo "invalid case name '$name': use [a-z0-9-]+" >&2; exit 1 ;; esac
		# R2-2: fixture file names and the paths a case writes stay inside its own directories.
		problems=$(jq -r 'def file_name: type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9._-]*\\z");
			def relative: (startswith("/") | not) and (split("/") | all(. != "" and . != ".."));
			((.overlay_sed_file, .overlay_text, (.files_from // {} | .[])) | select(. != null) | select(file_name | not) | "file name \(tojson)"),
			([.files, .files_from, .base_edit][] | select(. != null) | keys[] | select(relative | not) | "path \(tojson)"),
			(.trust_sed // {} | keys[] | select(IN("project.yaml", "application.yaml") | not) | "trust file \(tojson)"),
			([.deploy_sed, .deploy_files][] | select(. != null) | keys[] | select((relative and test("\\A(server|kind|gitops)/")) | not) | "deploy file \(tojson)")' "$work/case.json")
		[ -z "$problems" ] || { printf '%s: invalid %s\n' "$name" "$problems" >&2; exit 1; }
		dir=$cases_dir/$name; rm -rf "$dir"; mkdir -p "$dir"
		expect=$(field expect)
		case $name in good-*) [ "$expect" = pass ] || { echo "$name: a good case expects pass" >&2; exit 1; } ;; bad-*) [ -n "$expect" ] && [ "$expect" != pass ] || { echo "$name: a bad case needs expected text" >&2; exit 1; } ;; *) echo "$name: names start with good- or bad-" >&2; exit 1 ;; esac
		overlay=$real_overlay
		if [ -n "$(field overlay_jq)" ]; then
			{ cat "$fixtures/lib.jq"; field overlay_jq; } > "$work/edit.jq"
			if [ "$(field format)" = json ]; then
				{ cat "$work/header.txt"; jq -c --slurpfile bodies "$work/bodies.json" -f "$work/edit.jq" "$work/real.json"; } > "$dir/overlay.yaml"
			else
				jq -c --slurpfile bodies "$work/bodies.json" -f "$work/edit.jq" "$work/real.json" | jq -r --rawfile header "$work/header.txt" -f make/gitops-overlay-emit.jq > "$dir/overlay.yaml"
			fi
			overlay=$dir/overlay.yaml
		elif [ -n "$(field overlay_sed)" ]; then
			field overlay_sed > "$work/edit.sed"; sed -f "$work/edit.sed" "$real_overlay" > "$dir/overlay.yaml" || { echo "$name: overlay_sed failed" >&2; exit 1; }; overlay=$dir/overlay.yaml
		elif [ -n "$(field overlay_sed_file)" ]; then
			sed -f "$fixtures/files/$(field overlay_sed_file)" "$real_overlay" > "$dir/overlay.yaml" || { echo "$name: overlay_sed_file failed" >&2; exit 1; }; overlay=$dir/overlay.yaml
		elif [ -n "$(field overlay_text)" ]; then
			cp "$fixtures/overlays/$(field overlay_text)" "$dir/overlay.yaml"; overlay=$dir/overlay.yaml
		fi
		jq -r '(.files // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do
			mkdir -p "$dir/tree/$(dirname "$path")"; jq -j --arg path "$path" '.files[$path]' "$work/case.json" > "$dir/tree/$path"
		done
		jq -r '(.files_from // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do
			mkdir -p "$dir/tree/$(dirname "$path")"; cp "$fixtures/files/$(jq -r --arg path "$path" '.files_from[$path]' "$work/case.json")" "$dir/tree/$path"
		done
		jq -r '(.base_edit // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do
			mkdir -p "$dir/tree/$(dirname "$path")"
			jq -j --arg path "$path" '.base_edit[$path]' "$work/case.json" > "$work/edit.sed"; sed -f "$work/edit.sed" "deploy/k8s/$path" > "$dir/tree/$path"
		done
		versions=${GITOPS_VERSIONS_FILE:-deploy/versions.mk}
		if [ -n "$(field versions_sed)" ]; then field versions_sed > "$work/edit.sed"; sed -f "$work/edit.sed" deploy/versions.mk > "$dir/versions.mk"; versions=$dir/versions.mk; fi
		[ -z "$(field versions_path)" ] || versions=$(field versions_path)
		trust_dir=$trust
		if [ "$(jq '.trust_sed // {} | length' "$work/case.json")" -gt 0 ]; then
			mkdir -p "$dir/trust"; cp "$trust/project.yaml" "$trust/application.yaml" "$dir/trust/"
			jq -r '.trust_sed | keys[]' "$work/case.json" | while IFS= read -r file; do
				jq -j --arg file "$file" '.trust_sed[$file]' "$work/case.json" > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$dir/trust/$file"
			done
			trust_dir=$dir/trust
		fi
		server_dir=deploy/server
		if [ "$(jq '(.deploy_sed // {}) + (.deploy_files // {}) | length' "$work/case.json")" -gt 0 ]; then
			server_dir=$dir/deploy/server; mkdir -p "$dir/deploy"; cp -R deploy/server deploy/kind deploy/gitops "$dir/deploy/"
			jq -r '(.deploy_sed // {}) | keys[]' "$work/case.json" | while IFS= read -r file; do
				jq -j --arg file "$file" '.deploy_sed[$file]' "$work/case.json" > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$dir/deploy/$file"
			done
			jq -r '(.deploy_files // {}) | keys[]' "$work/case.json" | while IFS= read -r file; do
				jq -j --arg file "$file" '.deploy_files[$file]' "$work/case.json" > "$dir/deploy/$file"
			done
		fi
		expected_file=make/public-render.expected.json
		if [ -n "$(field expected_sed)" ]; then
			field expected_sed > "$work/edit.sed"; sed -f "$work/edit.sed" "$expected_file" > "$dir/expected.json"; expected_file=$dir/expected.json
		fi
		k8s_dir=$(field k8s_dir); : "${k8s_dir:=deploy/k8s}"
		tree=; [ ! -d "$dir/tree" ] || tree=$dir/tree
		[ "$expect" != pass ] || expect=
		printf '%s\t%s\tVERSIONS_FILE=%s\tTRUST_DIR=%s\tPUBLIC_SERVER_DIR=%s\tPUBLIC_EXPECTED=%s\tsh\tmake/gitops-guard.sh\t--overlay\t%s\t%s\tbuild/gitops-guard/%s-case-%s\t%s%s\n' \
			"$name" "$expect" "$versions" "$trust_dir" "$server_dir" "$expected_file" "$guard_overlay" "$k8s_dir" "$guard_overlay" "$name" "$overlay" "${tree:+	$tree}" >> "$cases_dir/cases.tsv"
	done < "$work/cases.jsonl"
}

run_cases() {
	cases=$1; trust=$2
	: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
	run_user=${RUN_USER:-$(id -u):$(id -g)}
	mkdir -p "$cases_dir"
	# The symlink inputs of the gitops cases; the public run must not rebuild them while those cases read them.
	if [ "$guard_overlay" = gitops ]; then
		links=build/gitops-guard-links
		mkdir -p "$links"
		ln -sfn ../../deploy/k8s "$links/k8s"; ln -sfn ../../deploy/versions.mk "$links/versions.mk"
		rm -rf "$links/k8s-with-link"; mkdir -p "$links/k8s-with-link"; cp -R deploy/k8s/. "$links/k8s-with-link/"; ln -sfn /etc "$links/k8s-with-link/base/link"
	fi
	docker run --rm --pull=never --network none --user "$run_user" -e HOME=/tmp -e GUARD_OVERLAY="$guard_overlay" -e GITOPS_VERSIONS_FILE="${GITOPS_VERSIONS_FILE:-deploy/versions.mk}" \
		-v "$PWD:/work:ro" -v "$PWD/$cases_dir:/work/$cases_dir" -w /work "$K8S_TOOLS_IMAGE" sh make/gitops-guard-test.sh build "$cases" "$trust"
	base_versions=${GITOPS_BASE_VERSIONS_FILE:-deploy/versions.mk}
	if [ "$guard_overlay" = public ]; then
		mkdir -p build/gitops-guard
		docker run --rm --pull=never --network none --user "$run_user" -e HOME=/tmp -v "$PWD:/work:ro" -v "$PWD/build:/work/build" -w /work "$K8S_TOOLS_IMAGE" \
			sh make/run-fixtures.sh "public guard" build/public-guard-results "$(nproc)" "$cases_dir/cases.tsv" -- \
			env "K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE" GUARD_IN_TOOLS=1 GUARD_PARSE_CACHE=/tmp/parsed "BASE_VERSIONS_FILE=$base_versions"
	else
		sh make/run-fixtures.sh "gitops guard" build/gitops-guard-results 6 "$cases_dir/cases.tsv" -- \
			env "K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE" "RUN_USER=$run_user" "BASE_VERSIONS_FILE=$base_versions"
	fi
}

case ${1:-} in
build) build_cases "$2" "$3" ;;
*) run_cases "$1" "$2" ;;
esac
