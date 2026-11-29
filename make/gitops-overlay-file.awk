# Static checks of the gitops overlay file (brief amendment A0, A5). Reads the kustomization.yaml text.
# Variables: valkey_image and mailpit_image, the VALKEY_IMAGE and MAILPIT_IMAGE values of deploy/versions.mk (repository:tag@sha256:digest).
# Every failure prints one line to stderr beginning "gitops-guard:" and the exit status is 1. Standard output lists the three shop newName@digest values (POSIX awk only).
function fail(message) { print "gitops-guard: " message > "/dev/stderr"; bad = 1 }
function is_hex(text, size) { return length(text) == size && text ~ /^[0-9a-f]+$/ }
function is_zeros(text) { return text ~ /^0+$/ }
function value_of(line) { sub(/^[ \t]*(-[ \t]+)?[A-Za-z]+:[ \t]*/, "", line); return line }
function unquote(text) { gsub(/^["']|["']$/, "", text); return text }
function split_image(image, into,    at, colon, name) {
	at = index(image, "@")
	into["digest"] = at ? substr(image, at + 1) : ""
	name = at ? substr(image, 1, at - 1) : image
	colon = match(name, /:[^:\/]*$/)
	into["tag"] = colon ? substr(name, colon + 1) : ""
	into["repository"] = colon ? substr(name, 1, colon - 1) : name
}
function check_marker(rank, label) {
	if (seen_images) fail(label " must be above images:")
	if (rank <= last_rank) fail(label " is duplicated or out of order (expected bootstrap, source-commit, rollback-to)")
	last_rank = rank
}
function close_entry() {
	if (!in_entry) return
	entries++
	names[entries] = entry_name; new_names[entries] = entry_new_name; tags[entries] = entry_tag; digests[entries] = entry_digest
	in_entry = 0
}
BEGIN {
	expected[1] = "shop-api"; expected[2] = "shop-web"; expected[3] = "shop-keycloak"
	expected[4] = "valkey-image-placeholder"; expected[5] = "mailpit-image-placeholder"
	suffix[1] = "api"; suffix[2] = "web"; suffix[3] = "keycloak"
	split("apiVersion kind namespace resources components images labels commonLabels patches", allowed_keys, " ")
	for (k in allowed_keys) allowed[allowed_keys[k]] = 1
}
/^# *bootstrap/ {
	if ($0 != "# bootstrap") fail("malformed bootstrap marker: " $0)
	else { bootstrap = 1; check_marker(1, "# bootstrap") }
	next
}
/^# *source-commit/ {
	if ($0 !~ /^# source-commit: / || !is_hex(substr($0, 18), 40)) fail("missing or malformed source-commit (want '# source-commit: <40 lowercase hex>'): " $0)
	else { source_commit = substr($0, 18); check_marker(2, "# source-commit") }
	next
}
/^# *rollback-to/ {
	if ($0 !~ /^# rollback-to: / || !is_hex(substr($0, 16), 40)) fail("malformed rollback-to (want '# rollback-to: <40 lowercase hex>'): " $0)
	else { rollback_to = substr($0, 16); check_marker(3, "# rollback-to") }
	next
}
/^[A-Za-z]/ {
	top_key = $0; sub(/:.*/, "", top_key)
	if (!(top_key in allowed)) fail("top-level key not allowed in the overlay file: " top_key " (allowed: apiVersion, kind, namespace, resources, components, images, labels, commonLabels, patches)")
	close_entry()
	in_images = ($0 ~ /^images:[ \t]*$/)
	if (in_images) seen_images = 1
	next
}
in_images && /^[ \t]*#/ { next }
in_images && /^[ \t]*-[ \t]+name:/ {
	close_entry()
	in_entry = 1; entry_name = unquote(value_of($0)); entry_new_name = entry_tag = entry_digest = ""
	next
}
in_images && in_entry && /^[ \t]+[A-Za-z]+:/ {
	key = $1; sub(/:$/, "", key)
	value = unquote(value_of($0))
	if (key == "newName") entry_new_name = value
	else if (key == "newTag") entry_tag = value
	else if (key == "digest") entry_digest = value
	else fail("images entry " entry_name " has an unexpected key: " key)
	next
}
in_images && NF { fail("unexpected line in images: " $0) }
END {
	close_entry()
	if (!seen_images) fail("no images: block")
	if (source_commit == "") fail("missing or malformed source-commit")
	if (entries != 5) fail("images: must hold exactly 5 entries (shop-api, shop-web, shop-keycloak, valkey-image-placeholder, mailpit-image-placeholder), found " entries)
	zero_digests = 0
	for (i = 1; i <= entries && i <= 5; i++) {
		if (names[i] != expected[i]) fail("images entry " i " must be " expected[i] ", found " names[i])
	}
	for (i = 1; i <= 3 && i <= entries; i++) {
		if (new_names[i] != "ghcr.io/alui07/shop/" suffix[i]) fail(names[i] ": newName must be ghcr.io/alui07/shop/" suffix[i] ", found " new_names[i])
		if (tags[i] != "") fail(names[i] ": newTag is not allowed, shop images are pinned by digest only")
		if (digests[i] !~ /^sha256:/ || !is_hex(substr(digests[i], 8), 64)) fail(names[i] ": digest must be sha256: plus 64 lowercase hex, found " digests[i])
		else if (is_zeros(substr(digests[i], 8))) zero_digests++
	}
	split_image(valkey_image, valkey); split_image(mailpit_image, mailpit)
	for (i = 4; i <= 5 && i <= entries; i++) {
		if (i == 4) { want["repository"] = valkey["repository"]; want["tag"] = valkey["tag"]; want["digest"] = valkey["digest"] }
		else { want["repository"] = mailpit["repository"]; want["tag"] = mailpit["tag"]; want["digest"] = mailpit["digest"] }
		if (want["repository"] == "" || want["tag"] == "" || want["digest"] == "") fail("versions.mk image for " names[i] " must be repository:tag@digest")
		if (new_names[i] != want["repository"] || tags[i] != want["tag"] || digests[i] != want["digest"])
			fail(names[i] " must equal deploy/versions.mk: " want["repository"] ":" want["tag"] "@" want["digest"])
	}
	if (zero_digests > 0 && zero_digests < 3) fail("some but not all shop digests are zeros")
	if (zero_digests == 3 && !bootstrap) fail("every shop digest is zeros but the # bootstrap marker is missing")
	if (bootstrap && zero_digests != 3) fail("# bootstrap marker present while a shop digest is not zeros")
	if (bootstrap && source_commit != "" && !is_zeros(source_commit)) fail("# bootstrap marker present with a non-zero source-commit")
	if (!bootstrap && source_commit != "" && is_zeros(source_commit)) fail("source-commit is zeros without the # bootstrap marker")
	if (rollback_to != "" && bootstrap) fail("# rollback-to is not allowed while bootstrapped")
	if (rollback_to != "" && rollback_to != source_commit) fail("# rollback-to must equal source-commit")
	for (i = 1; i <= 3 && i <= entries; i++) print new_names[i] "@" digests[i]
	exit bad
}
