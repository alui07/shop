#!/bin/sh
# Runs the cases of deploy/k8s/testdata/loadtest-guard/cases.tsv through make/run-fixtures.sh. Called by make loadtest-guard-test with the overlay names.
# A case line is <name> TAB <expected text> TAB <overlay rendered> TAB <overlay name the guard is told> TAB <jq edit of the parsed render> (helpers in lib.jq).
# Usage: loadtest-guard-test.sh <overlay>...   Environment: K8S_TOOLS_IMAGE, RUN_USER.
set -eu

fixtures=deploy/k8s/testdata/loadtest-guard
renders=build/loadtest-guard-cases

check_case() {
	edited=$(mktemp)
	{ cat "$fixtures/lib.jq"; printf '%s\n' "$3"; } > "$edited.jq"
	jq -c -f "$edited.jq" "$renders/$1.json" > "$edited"
	problems=$(jq -r --arg overlay "$2" -f make/loadtest-guard.jq "$edited")
	rm -f "$edited" "$edited.jq"
	[ -z "$problems" ] || { printf '%s\n' "$problems"; exit 1; }
}

if [ "${1:-}" = check ]; then check_case "$2" "$3" "$4"; exit 0; fi

: "${K8S_TOOLS_IMAGE:?K8S_TOOLS_IMAGE is required}"
run_user=${RUN_USER:-$(id -u):$(id -g)}
for overlay in "$@"; do
	K8S_TOOLS_IMAGE=$K8S_TOOLS_IMAGE RUN_USER=$run_user sh make/render-json.sh deploy "k8s/overlays/$overlay" "$renders/$overlay.json"
done
docker run --rm --pull=never --network none --user "$run_user" -e HOME=/tmp -v "$PWD:/work:ro" -v "$PWD/build:/work/build" -w /work "$K8S_TOOLS_IMAGE" \
	sh make/run-fixtures.sh "loadtest guard" build/loadtest-guard-results 6 "$fixtures/cases.tsv" -- sh make/loadtest-guard-test.sh check
