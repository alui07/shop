#!/bin/sh
# Runs the cases of deploy/k8s/testdata/cloud-guard/ through make/run-fixtures.sh (the same model as make/gitops-guard-test.sh). Called by make cloud-guard-test. Usage: cloud-guard-test.sh <fixtures directory>
# A case is {name, expect, ...}: name starts with good- (expect "pass") or bad- (expect: text the guard must print). Names are unique across both files.
# render-cases.json: {jq}  a jq expression (helpers in lib.jq) over the good parsed render. The edited render runs through make/cloud-render.jq only,
#   with the good run's digests and realm fields (make/cloud-guard.sh render-check).
# tree-cases.json: edits of a copy of deploy/ (k8s/base, k8s/overlays/cloud, k8s/overlays/gitops, keycloak/, versions.mk)
#   that the whole guard then stages, renders and checks. Inputs, all optional:
#   cloud_jq      jq over the parsed cloud kustomization (helpers in lib.jq); the result is written as JSON (kustomize reads it)
#   cloud_sed     sed script over the text of overlays/cloud/kustomization.yaml (duplicate keys, documents, anchors, quoting)
#   files         {path below deploy/k8s: file text} laid over the copy
#   base_edit     {path below deploy/k8s: sed script} applied to the real file
#   remove        [paths below deploy/k8s] deleted from the copy
#   symlinks      {path below deploy/k8s: target}
#   realm_sed, gitops_sed   sed scripts over deploy/keycloak/shop-realm.json and overlays/gitops/kustomization.yaml
#   dockerfile_sed, versions_sed   sed scripts over deploy/keycloak/Dockerfile and deploy/versions.mk
#                 (the grammar cases of the versions file are deploy/testdata/versions-lint/cases.tsv)
#   keycloak_files     {name: text} added to deploy/keycloak
#   keycloak_symlinks  {name: target} links added there
#   deploy_path: the deploy directory argument (path-safety cases)
# Every case's inputs are built under build/cloud-guard-cases/<name>/ inside one k8s-tools container.
# Environment: K8S_TOOLS_IMAGE, RUN_USER.
set -eu

cases_dir=build/cloud-guard-cases
context=build/cloud-guard/context
real_overlay=deploy/k8s/overlays/cloud/kustomization.yaml

build_cases() {
	fixtures=$1
	work=$(mktemp -d); trap 'rm -rf -- "$work"' EXIT
	: > "$cases_dir/cases.tsv"
	helm template probe make/yaml-probe --set-file "input=$real_overlay" | grep '^{' | jq -c '.items[0]' > "$work/overlay.json"
	for kind in render tree; do
		jq -c '.[]' "$fixtures/$kind-cases.json" | while IFS= read -r line; do printf '%s\n' "$line" | jq -c --arg kind "$kind" '. + {kind: $kind}'; done
	done > "$work/cases.jsonl"
	duplicates=$(jq -r '.name' "$work/cases.jsonl" | sort | uniq -d)
	[ -z "$duplicates" ] || { echo "duplicate case names: $duplicates" >&2; exit 1; }
	while IFS= read -r line; do
		printf '%s\n' "$line" > "$work/case.json"
		name=$(jq -r '.name' "$work/case.json")
		field() { jq -r --arg field "$1" '.[$field] // empty' "$work/case.json"; }
		case $name in '' | *[!a-z0-9-]*) echo "invalid case name '$name': use [a-z0-9-]+" >&2; exit 1 ;; esac
		expect=$(field expect)
		case $name in good-*) [ "$expect" = pass ] || { echo "$name: a good case expects pass" >&2; exit 1; }; expect= ;; bad-*) [ -n "$expect" ] && [ "$expect" != pass ] || { echo "$name: a bad case needs expected text" >&2; exit 1; } ;; *) echo "$name: names start with good- or bad-" >&2; exit 1 ;; esac
		problems=$(jq -r 'def relative: (startswith("/") | not) and (split("/") | all(. != "" and . != ".."));
			([.files, .base_edit, .symlinks, .keycloak_files, .keycloak_symlinks][] | select(. != null) | keys[] | select(relative | not) | "path \(tojson)"),
			((.remove // [])[] | select(relative | not) | "path \(tojson)")' "$work/case.json")
		[ -z "$problems" ] || { printf '%s: invalid %s\n' "$name" "$problems" >&2; exit 1; }
		dir=$cases_dir/$name; rm -rf "$dir"; mkdir -p "$dir"
		if [ "$(field kind)" = render ]; then
			{ cat "$fixtures/lib.jq"; field jq; } > "$work/edit.jq"
			jq -c -f "$work/edit.jq" "$context/render.json" > "$dir/render.json"
			printf '%s\t%s\tsh\tmake/cloud-guard.sh\trender-check\t%s\t%s\n' "$name" "$expect" "$context" "$dir/render.json" >> "$cases_dir/cases.tsv"
			continue
		fi
		deploy=$dir/deploy
		mkdir -p "$deploy/k8s/overlays" "$deploy/keycloak"
		cp -R deploy/k8s/base "$deploy/k8s/"; cp -R deploy/k8s/overlays/cloud deploy/k8s/overlays/gitops "$deploy/k8s/overlays/"; cp -R deploy/keycloak/. "$deploy/keycloak/"; cp deploy/versions.mk "$deploy/"
		cloud_file=$deploy/k8s/overlays/cloud/kustomization.yaml
		if [ -n "$(field cloud_jq)" ]; then
			{ cat "$fixtures/lib.jq"; field cloud_jq; } > "$work/edit.jq"
			jq -c -f "$work/edit.jq" "$work/overlay.json" > "$cloud_file"
		elif [ -n "$(field cloud_sed)" ]; then
			field cloud_sed > "$work/edit.sed"; sed -f "$work/edit.sed" "$real_overlay" > "$cloud_file" || { echo "$name: cloud_sed failed" >&2; exit 1; }
		fi
		jq -r '(.files // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do
			mkdir -p "$deploy/k8s/$(dirname "$path")"; jq -j --arg path "$path" '.files[$path]' "$work/case.json" > "$deploy/k8s/$path"
		done
		jq -r '(.base_edit // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do
			jq -j --arg path "$path" '.base_edit[$path]' "$work/case.json" > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$deploy/k8s/$path"
		done
		jq -r '(.remove // [])[]' "$work/case.json" | while IFS= read -r path; do rm -rf "${deploy:?}/k8s/$path"; done
		jq -r '(.symlinks // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do ln -s "$(jq -r --arg path "$path" '.symlinks[$path]' "$work/case.json")" "$deploy/k8s/$path"; done
		if [ -n "$(field realm_sed)" ]; then field realm_sed > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$deploy/keycloak/shop-realm.json"; fi
		if [ -n "$(field dockerfile_sed)" ]; then field dockerfile_sed > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$deploy/keycloak/Dockerfile"; fi
		if [ -n "$(field versions_sed)" ]; then field versions_sed > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$deploy/versions.mk"; fi
		jq -r '(.keycloak_files // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do jq -j --arg path "$path" '.keycloak_files[$path]' "$work/case.json" > "$deploy/keycloak/$path"; done
		jq -r '(.keycloak_symlinks // {}) | keys[]' "$work/case.json" | while IFS= read -r path; do ln -s "$(jq -r --arg path "$path" '.keycloak_symlinks[$path]' "$work/case.json")" "$deploy/keycloak/$path"; done
		if [ -n "$(field gitops_sed)" ]; then field gitops_sed > "$work/edit.sed"; sed -i -f "$work/edit.sed" "$deploy/k8s/overlays/gitops/kustomization.yaml"; fi
		deploy_arg=$(field deploy_path); : "${deploy_arg:=$deploy}"
		printf '%s\t%s\tsh\tmake/cloud-guard.sh\t%s\n' "$name" "$expect" "$deploy_arg" >> "$cases_dir/cases.tsv"
	done < "$work/cases.jsonl"
}

run_cases() {
	fixtures=$1
	: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
	run_user=${RUN_USER:-$(id -u):$(id -g)}
	mkdir -p "$cases_dir"
	K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE RUN_USER=$run_user CLOUD_GUARD_CONTEXT=$context sh make/cloud-guard.sh deploy > /dev/null || { echo "cloud-guard-test: the real tree does not pass the guard, so no case can be built" >&2; exit 1; }
	docker run --rm --pull=never --network none --user "$run_user" -e HOME=/tmp -v "$PWD:/work:ro" -v "$PWD/$cases_dir:/work/$cases_dir" -w /work "$K8S_TOOLS_IMAGE" sh make/cloud-guard-test.sh build "$fixtures"
	sh make/run-fixtures.sh "cloud guard" build/cloud-guard-results 6 "$cases_dir/cases.tsv" -- env "K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE" "RUN_USER=$run_user"
}

case ${1:-} in
build) build_cases "$2" ;;
*) run_cases "$1" ;;
esac
