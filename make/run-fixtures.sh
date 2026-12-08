#!/bin/sh
# Runs fixture cases in parallel and checks each against its name: good-* must pass, bad-* must fail with the expected text in its output.
#
#   sh make/run-fixtures.sh <label> <results dir> <parallelism> <cases> -- <command and arguments...>
#
# <results dir>  repo-relative path under build/ (no '..'); deleted and recreated before the run. Each case leaves <name>.out and <name>.code there.
# <cases>        a directory of flat fixtures: for every <name>.yaml the command runs as `<command...> <dir>/<name>.yaml`; a bad-* case's expected text
#                is the first line of <dir>/<name>.expected,
#                or a file with one case per line: <name><TAB><expected text><TAB><argument><TAB><argument>...; the command runs as `<command...> <argument>...`.
#                The expected text is empty for a good-* case and needed for a bad-* case; arguments are never empty.
# Commands are argv: the command and the case arguments are passed to exec as they are, never through eval or a shell, so a case cannot inject code.
# Case names match [a-z0-9-]+ and start with good- or bad-. An empty expected text, an empty good set or an empty bad set is an error.
# Prints `<label> fixtures ok (N good, M bad)` and exits 0 only when every case behaved.

set -u

fail() { echo "run-fixtures: $*" >&2; exit 2; }

[ $# -ge 6 ] || fail "usage: run-fixtures.sh <label> <results dir> <parallelism> <cases> -- <command...>"
label=$1; results=$2; parallelism=$3; cases=$4; shift 4
[ "$1" = "--" ] || fail "expected -- before the command"
shift

case $results in
	build/?*) ;;
	*) fail "results dir must be repo-relative and under build/: $results" ;;
esac
case $results in
	*..*|*[!A-Za-z0-9._/-]*) fail "results dir has a '..' or an unsafe character: $results" ;;
esac
case $parallelism in
	''|*[!0-9]*|0) fail "parallelism must be a positive number: $parallelism" ;;
esac

tab=$(printf '\t')
queue=$results.queue
rm -rf "$results" "$queue" && mkdir -p "$results" || fail "cannot create $results"

# queue lines: <name><TAB><expected text><TAB><argument>...
if [ -d "$cases" ]; then
	for file in "$cases"/*.yaml; do
		[ -e "$file" ] || continue
		name=$(basename "$file" .yaml)
		expected=
		case $name in bad-*)
			[ -f "$cases/$name.expected" ] || fail "$name: no $cases/$name.expected"
			IFS= read -r expected < "$cases/$name.expected" || [ -n "$expected" ] || fail "$name: empty expected file"
		;; esac
		printf '%s\t%s\t%s\n' "$name" "$expected" "$file"
	done > "$queue"
elif [ -f "$cases" ]; then
	cp "$cases" "$queue"
else
	fail "cases is neither a directory nor a file: $cases"
fi

good=0; bad=0; failed=0; seen=
while IFS= read -r line; do
	name=${line%%"$tab"*}
	case $name in ''|*[!a-z0-9-]*) fail "invalid case name '$name': use [a-z0-9-]+" ;; esac
	case $seen in *" $name "*) fail "duplicate case name: $name" ;; esac
	seen="$seen $name "
	case $name in
		good-*) good=$((good + 1)) ;;
		bad-*) bad=$((bad + 1)); rest=${line#*"$tab"}; expected=${rest%%"$tab"*}; [ -n "$expected" ] || fail "$name: empty expected text" ;;
		*) fail "$name: case names start with good- or bad-" ;;
	esac
	case $line in *"$tab"*"$tab"?*) ;; *) fail "$name: no command arguments" ;; esac
done < "$queue"
[ "$good" -gt 0 ] && [ "$bad" -gt 0 ] || fail "$label: need good and bad cases (got $good good, $bad bad)"

running=0
while IFS= read -r line; do
	name=${line%%"$tab"*}; rest=${line#*"$tab"}; arguments=${rest#*"$tab"}
	(
		IFS=$tab; set -f
		# shellcheck disable=SC2086 # splitting on tabs is the argument list
		set -- "$@" $arguments
		code=0; "$@" > "$results/$name.out" 2>&1 || code=$?
		echo "$code" > "$results/$name.code"
	) &
	running=$((running + 1)); [ $((running % parallelism)) -ne 0 ] || wait
done < "$queue"
wait

while IFS= read -r line; do
	name=${line%%"$tab"*}; rest=${line#*"$tab"}; expected=${rest%%"$tab"*}
	code=$(cat "$results/$name.code" 2>/dev/null) || code=missing
	case $name in
	good-*)
		[ "$code" = 0 ] || { echo "$name: expected a pass, got:" >&2; cat "$results/$name.out" >&2; failed=1; } ;;
	bad-*)
		if [ "$code" = 0 ]; then echo "$name: expected a failure, the command passed" >&2; failed=1
		elif [ "$code" = missing ]; then echo "$name: the command did not finish" >&2; failed=1
		elif ! grep -qF -- "$expected" "$results/$name.out"; then
			echo "$name: failed for another reason than '$expected':" >&2; cat "$results/$name.out" >&2; failed=1
		fi ;;
	esac
done < "$queue"
rm -f "$queue"

[ "$failed" -eq 0 ] || exit 1
echo "$label fixtures ok ($good good, $bad bad)"
