# Lists every object of a kustomize render, one tab-separated line per document: "<group>\t<kind>\t<name>" (the group is empty for the core API). POSIX awk only.
# Kustomize sorts keys, so apiVersion, kind and metadata.name can arrive in any order; each document is flushed at its "---" and at the end.
function flush() {
	if (kind != "") print group "\t" kind "\t" name
	group = kind = name = ""; in_metadata = 0
}
/^---[ \t]*$/ { flush(); next }
/^apiVersion:/ { value = $2; group = (index(value, "/") ? substr(value, 1, index(value, "/") - 1) : ""); next }
/^kind:/ { kind = $2; next }
/^metadata:/ { in_metadata = 1; next }
in_metadata && /^  name:/ { name = $2; next }
/^[A-Za-z]/ { in_metadata = 0 }
END { flush() }
