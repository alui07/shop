# Reads the output of helm template for the argo-cd chart and prints the data of the ConfigMaps Argo CD reads its security settings from, in a fixed order, verbatim:
# argocd-rbac-cm (RBAC policy), argocd-cm (auth, anonymous, admin) and argocd-cmd-params-cm (server flags). make argocd-config-check diffs this text with
# deploy/gitops/argocd-config.expected.yaml, so any added, removed or re-indented line fails (brief amendment M44). POSIX awk only.
# Every rendered document is also written to <dir>/doc.N, and "kind/namespace/name N" lines go to <dir>/objects (run with -v dir=<existing directory>), so the caller can hash each
# object (M52); a cluster-scoped object has namespace "-". The caller prints the sorted "kind/namespace/name sha256:<hash>" lines.
# A name that is missing prints "MISSING"; a name that appears twice prints both bodies (extraObjects could add a second ConfigMap of the same name).
function flush(    text) {
	if (kind != "") {
		object_count++
		print kind "/" (namespace == "" ? "-" : namespace) "/" name, object_count > (dir "/objects")
		printf "%s", document > (dir "/doc." object_count)
		close(dir "/doc." object_count)
	}
	if (kind == "ConfigMap" && (name in wanted)) {
		text = section
		sub(/\n+$/, "\n", text)
		count[name]++
		body[name] = body[name] (count[name] > 1 ? "# duplicate ConfigMap " name "\n" : "") text
	}
	kind = name = namespace = section = document = ""; in_metadata = in_data = 0
}
BEGIN {
	order[1] = "argocd-rbac-cm"; order[2] = "argocd-cm"; order[3] = "argocd-cmd-params-cm"
	for (i = 1; i <= 3; i++) wanted[order[i]] = 1
}
/^---[ \t]*$/ { flush(); next }
{ document = document $0 "\n" }
/^kind:/ { kind = $2 }
/^[A-Za-z]/ { in_metadata = ($0 == "metadata:"); in_data = ($0 ~ /^data:/) }
in_metadata && /^  name:/ { name = $2; gsub(/["']/, "", name) }
in_metadata && /^  namespace:/ { namespace = $2; gsub(/["']/, "", namespace) }
in_data { section = section $0 "\n" }
END {
	flush()
	for (i = 1; i <= 3; i++) printf "---\nConfigMap %s\n%s", order[i], (order[i] in body ? body[order[i]] : "MISSING\n")
	close(dir "/objects")
}
