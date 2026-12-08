# Checks the fields of the render that reach outside the shop namespace or steer Argo CD (brief amendments M2, M8). POSIX awk only.
# Prints "gitops-guard: ..." lines to stderr and exits 1 on any failure. Each document is judged at its "---" because metadata.name may follow spec in the stream.
#   M2: the only argocd.argoproj.io text anywhere is the annotation sync-options: Prune=false,Delete=false under metadata.annotations of Cluster shop-db and keycloak-db,
#       and those two Clusters must carry it.
#   M31: no text helm.sh/ anywhere (Argo CD maps helm.sh/hook and resource-policy annotations on any manifest).
#   M45: a ClientTrafficPolicy keeps Envoy's path normalisation: escapedSlashesAction absent, or UnescapeAndRedirect (the default), disableMergeSlashes absent or false, no other normalisation key.
#   M8: a Service is ClusterIP only, without externalIPs or externalName; a CNPG Cluster has no backup, externalClusters, managed or plugins, and bootstrap holds only initdb.
function fail(message) { print "gitops-guard: " message > "/dev/stderr"; bad = 1 }
function setting_value(text, key,    value) {
	value = text; sub(".*" key "[\"']?[ \t]*:[ \t]*[\"']?", "", value); sub(/[^A-Za-z0-9].*$/, "", value); return value
}
function check_path_setting(text,    value) {
	if (text ~ /escapedSlashesAction/ && (value = setting_value(text, "escapedSlashesAction")) != "UnescapeAndRedirect") fail("ClientTrafficPolicy " name ": escapedSlashesAction '" value "' not allowed (default UnescapeAndRedirect only): " text)
	if (text ~ /disableMergeSlashes/ && (value = setting_value(text, "disableMergeSlashes")) != "false") fail("ClientTrafficPolicy " name ": disableMergeSlashes '" value "' not allowed: " text)
	if (text !~ /escapedSlashesAction|disableMergeSlashes/) fail("ClientTrafficPolicy " name ": path normalisation setting not allowed: " text)
}
function report(text) { pending[++pending_count] = text }
function flush(    i, kind_name) {
	kind_name = kind "/" name
	for (i = 1; i <= argo_count; i++) {
		if (argo_allowed_here[i] && kind == "Cluster" && (name == "shop-db" || name == "keycloak-db")) { argo_ok = 1; continue }
		fail("argocd.argoproj.io annotation not allowed: " kind_name " " argo_text[i])
	}
	if (kind == "Cluster" && group == "postgresql.cnpg.io" && (name == "shop-db" || name == "keycloak-db") && !argo_ok)
		fail("CNPG Cluster " name " lacks argocd.argoproj.io/sync-options: Prune=false,Delete=false")
	for (i = 1; i <= helm_count; i++) fail("helm.sh/ key not allowed (Argo CD maps it to hooks and resource policy): " kind_name " " helm_text[i])
	for (i = 1; i <= pending_count; i++) fail(sprintf(pending[i], name))
	if (kind == "ClientTrafficPolicy") for (i = 1; i <= path_count; i++) check_path_setting(path_text[i])
	group = kind = name = ""; in_metadata = in_annotations = in_spec = in_bootstrap = argo_ok = 0
	argo_count = pending_count = helm_count = path_count = 0
	delete argo_text; delete argo_allowed_here; delete pending; delete helm_text; delete path_text
}
/^---[ \t]*$/ { flush(); next }
/helm\.sh\// { text = $0; sub(/^[ \t]*(-[ \t]+)?/, "", text); helm_text[++helm_count] = text }
/escapedSlashesAction|disableMergeSlashes|[Nn]ormali[sz]/ { text = $0; sub(/^[ \t]*(-[ \t]+)?/, "", text); path_text[++path_count] = text }
/^apiVersion:/ { value = $2; group = (index(value, "/") ? substr(value, 1, index(value, "/") - 1) : "") }
/^kind:/ { kind = $2 }
/^[A-Za-z]/ { in_metadata = ($0 == "metadata:"); in_spec = ($0 == "spec:"); in_annotations = in_bootstrap = 0 }
in_metadata && /^  name:/ { name = $2 }
in_metadata && /^  [A-Za-z]/ { in_annotations = ($0 == "  annotations:") }
/argocd\.argoproj\.io/ {
	text = $0; sub(/^[ \t]*(-[ \t]+)?/, "", text); gsub(/["']/, "", text)
	argo_count++
	argo_text[argo_count] = text
	argo_allowed_here[argo_count] = (in_annotations && $0 == "    argocd.argoproj.io/sync-options: Prune=false,Delete=false")
}
in_spec && /^  [A-Za-z]/ {
	key = $1; sub(/:$/, "", key)
	in_bootstrap = (key == "bootstrap")
	if (kind == "Service" && group == "") {
		if (key == "type" && $2 != "ClusterIP") report("Service %s: type " $2 " not allowed (ClusterIP only)")
		if (key == "externalIPs") report("Service %s: externalIPs not allowed")
		if (key == "externalName") report("Service %s: externalName not allowed")
	}
	if (kind == "Cluster" && group == "postgresql.cnpg.io" && (key == "backup" || key == "externalClusters" || key == "managed" || key == "plugins"))
		report("CNPG Cluster %s: spec." key " not allowed")
	next
}
in_spec && in_bootstrap && /^    [A-Za-z]/ {
	key = $1; sub(/:$/, "", key)
	if (kind == "Cluster" && key != "initdb") report("CNPG Cluster %s: spec.bootstrap." key " not allowed")
}
END { flush(); exit bad }
