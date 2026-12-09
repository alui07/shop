#!/bin/sh
# The grammar of deploy/versions.mk (amendments E41, E42, K20 of the slice 6c brief).
# versions.mk is make code that every build and publish run executes with other goals, and the Makefile includes it first,
# so a target-specific assignment, a goal conditional, an include, a $(shell ...), a computed name or a pre-set variable such as MAKEFLAGS, SHELL
# or a ?= default of make/*.mk could change what another run builds.
# Usage: versions-lint.sh <versions file>
# Exit 0, or messages prefixed versions-lint: on stderr and exit 1. Plain text checks: the file is make code, not YAML.
set -u
[ $# -eq 1 ] || { echo "versions-lint: usage: versions-lint.sh <versions file>" >&2; exit 1; }
file=$1
[ -f "$file" ] || { printf '%s\n' "versions-lint: $file is not a regular file" >&2; exit 1; }
status=0
fail() { printf '%s\n' "versions-lint: $1" >&2; status=1; }

# E41: every line is blank, a # comment without a backslash (one at the end continues the comment over the next line in make),
# or NAME := <pin> with plain characters only.
# E42: names end in a pin suffix, so the file cannot set make's own variables or pre-set a ?= default of make/*.mk; each name appears once.
pin_line='(#[^\]*|[A-Z0-9_]+_(IMAGE|VERSION|REF|SHA256) := [A-Za-z0-9._:/@+-]*)?'
# K20: a NUL or other binary byte makes GNU grep print no lines, so the check would pass while make still reads what follows.
stray_bytes=$(LC_ALL=C tr -d '\011\012\040-\176' < "$file" | wc -c)
[ "$stray_bytes" -eq 0 ] || fail "$file holds bytes outside printable ASCII, tab and newline (K20)"
other_line=$(LC_ALL=C grep -avnxE "$pin_line" "$file" | head -1 | cut -d: -f1)
[ -z "$other_line" ] \
	|| fail "$file lines must be blank, a # comment without a backslash or <NAME>_(IMAGE|VERSION|REF|SHA256) := <pin> (E41, E42), first other line: $other_line"
# MAIN_REF fits the grammar but is a verify-images input, not a pin (SR5 m1).
! LC_ALL=C grep -aq '^MAIN_REF ' "$file" || fail "$file must not set MAIN_REF, an input of verify-images (E42)"
repeated=$(sed -n 's/^\([A-Z0-9_]*\) := .*/\1/p' "$file" | sort | uniq -d | head -1)
[ -z "$repeated" ] || fail "$file sets $repeated more than once (E42)"
exit "$status"
