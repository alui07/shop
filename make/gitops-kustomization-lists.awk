# Checks one kustomization file of the tree the gitops and cloud overlays render from (brief amendments A18, A19, A48; fix round 1: R5, S4); quoted top-level keys count like bare ones:
# every entry of resources:, components:, bases:, generators:, transformers: and validators: is a relative local path (no URL, scheme, "//", scp-style git address, ?ref=, .git,
# absolute path or host-like first segment such as github.com/org/repo), and there is no secretGenerator or Helm chart inflation (helmCharts, helmChartInflationGenerator). POSIX awk only.
# Variable: file, printed in the messages. Prints "gitops-guard: ..." lines to stderr and exits 1 on any failure.
function fail(message) { print "gitops-guard: " file ": " message > "/dev/stderr"; bad = 1 }
function check_entry(entry,    first) {
	gsub(/^[ \t]+|[ \t]+$/, "", entry)
	gsub(/^["']|["']$/, "", entry)
	if (entry == "") return
	first = entry; sub(/\/.*/, "", first)
	if (entry ~ /:/ || entry ~ /\/\// || entry ~ /git@/ || entry ~ /\?/ || entry ~ /\.git(\/|$)/) fail("remote entry in resources/components/bases: " entry)
	else if (entry ~ /^\//) fail("absolute path in resources/components/bases: " entry)
	else if (entry ~ /\// && first ~ /\./ && first != "." && first != "..") fail("host-like first segment in resources/components/bases (a scheme-less remote?): " entry)
}
function check_text(text,    count, parts, i) {
	sub(/[ \t]#.*/, "", text)
	sub(/^[ \t]*-[ \t]*/, "", text)
	gsub(/[][]/, "", text)
	count = split(text, parts, ",")
	for (i = 1; i <= count; i++) check_entry(parts[i])
}
/^[ \t]*#/ { next }
/^["'"'"'A-Za-z]/ {
	top = $0
	sub(/^["'"'"']/, "", top)
	sub(/["'"'"'][ \t]*:/, ":", top)
	sub(/[ \t]+:/, ":", top)
	in_list = (top ~ /^(resources|components|bases|generators|transformers|validators):/)
	if (top ~ /^(helmCharts|helmChartInflationGenerator|helmGlobals):/) fail("Helm chart inflation is not allowed: " $0)
	if (top ~ /^secretGenerator:/) fail("secretGenerator is not allowed")
	if (in_list) { line = top; sub(/^[A-Za-z]+:/, "", line); check_text(line) }
	next
}
in_list { check_text($0) }
END { exit bad }
