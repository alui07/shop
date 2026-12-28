# Sourced by make/gitops-yaml-tools.sh only when GUARD_PARSE_CACHE is set (make public-guard-test): the cases share almost every file, so a file
# already parsed is read back by the hash of its content and the parser used. Failures are never kept.
parse_into() {
	cached=$GUARD_PARSE_CACHE/$1-$(sha256sum < "$2" | cut -d' ' -f1)
	if [ -f "$cached" ]; then cp "$cached" "$scratch/json" && return 0; fi
	if ( "$1" "$2" ) > "$scratch/json" 2> "$scratch/err"; then
		mkdir -p "$GUARD_PARSE_CACHE" && cp "$scratch/json" "$cached.$$" && mv "$cached.$$" "$cached"
		return 0
	fi
	report_stderr "$3" "$scratch/err"
	return 1
}
