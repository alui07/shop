# Lists every image of a kustomize render, one line per container or Cluster: "<kind> <metadata.name> <container or -> <image>". POSIX awk only.
# Containers and init containers are list items holding image: and name: (kustomize sorts keys, so either may come first); a CNPG Cluster carries spec.imageName.
# A list item is identified by the column of its dash; its own keys sit two columns further right.
function indent_of(text) { match(text, /^ */); return RLENGTH }
function value_of(line) { sub(/^[ \t]*(-[ \t]+)?[A-Za-z]+:[ \t]*/, "", line); gsub(/["']/, "", line); return line }
function close_items(limit,    depth, doomed, count, i) {
	count = 0
	for (depth in open) if (depth + 0 >= limit) doomed[++count] = depth
	for (i = 1; i <= count; i++) {
		depth = doomed[i]
		if (item_image[depth] != "") print kind, workload, (item_name[depth] == "" ? "-" : item_name[depth]), item_image[depth]
		delete open[depth]; delete item_image[depth]; delete item_name[depth]
	}
}
function key_line(line, depth,    key) {
	key = line; sub(/^[ \t]*(-[ \t]+)?/, "", key); sub(/:.*/, "", key)
	if (key == "image") { item_image[depth] = value_of(line); open[depth] = 1 }
	else if (key == "name") { item_name[depth] = value_of(line); open[depth] = 1 }
}
/^---[ \t]*$/ { close_items(0); kind = ""; workload = ""; in_metadata = 0; next }
/^kind:/ { kind = value_of($0); next }
/^metadata:/ { in_metadata = 1; next }
in_metadata && /^  name:/ { workload = value_of($0); in_metadata = 0; next }
/^[A-Za-z]/ { in_metadata = 0 }
/^[ \t]*#/ || NF == 0 { next }
/^  imageName:/ { print kind, workload, "-", value_of($0); next }
{
	column = indent_of($0)
	if ($0 ~ /^[ \t]*- /) { close_items(column); key_line($0, column) }
	else { close_items(column - 1); if (column >= 2) key_line($0, column - 2) }
}
END { close_items(0) }
