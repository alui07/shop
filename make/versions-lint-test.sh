#!/bin/sh
# Builds the versions-lint cases (run in the k8s-tools image, repository read-only, build/ writable).
# Usage: versions-lint-test.sh <cases.tsv> <out dir>
# A case line is <name><TAB><expected text, or pass for a good-* case><TAB><sed expression>[<TAB><printf format>].
# The case's file is deploy/versions.mk with that edit applied, then the printf output appended (the way to write a NUL or a high byte, which sed cannot).
# Writes <out dir>/cases.tsv in the make/run-fixtures.sh format: <name><TAB><expected text, empty for good-*><TAB><versions file>.
set -eu
cases=$1; out=$2
tab=$(printf '\t')
: > "$out/cases.tsv"
while IFS=$tab read -r name expect script bytes; do
	mkdir -p "$out/$name"
	sed -e "$script" deploy/versions.mk > "$out/$name/versions.mk"
	[ -z "$bytes" ] || printf "$bytes" >> "$out/$name/versions.mk"
	[ "$expect" != pass ] || expect=
	printf '%s\t%s\t%s\n' "$name" "$expect" "$out/$name/versions.mk" >> "$out/cases.tsv"
done < "$cases"
