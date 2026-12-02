# Contract-rule scan of one SQL migration (M10). Prints the name of each matching rule, one per line.
# The text is read with whole-line -- comments and /* */ blocks outside single quotes removed, then folded to single spaces and lower-cased.
# POSIX awk (BusyBox awk runs it in the k8s-tools image).
function word_at(s, pattern) {
	return (" " s " ") ~ ("[^a-z0-9_]" pattern "[^a-z0-9_]")
}
# The depth-0 text of the column definition that starts at index start (up to the next , or ; outside parentheses and quotes).
function depth_zero_definition(s, start,    j, ch, depth, quote, out) {
	depth = 0; quote = ""; out = ""
	for (j = start; j <= length(s); j++) {
		ch = substr(s, j, 1)
		if (quote != "") {
			if (ch == quote) { quote = ""; out = out " " }
			continue
		}
		if (ch == "'" || ch == "\"") { quote = ch; out = out " "; continue }
		if (ch == "(") { depth++; continue }
		if (ch == ")") { depth--; continue }
		if (depth == 0 && (ch == "," || ch == ";")) break
		if (depth == 0) out = out ch
	}
	return out
}
function adds_not_null_without_default(s,    pos, start, definition, found) {
	pos = 1; found = 0
	while (match(substr(s, pos), /[^a-z0-9_]add /)) {
		start = pos + RSTART + RLENGTH - 1
		pos = start
		if (substr(s, start, 7) == "column ") start += 7
		if (substr(s, start, 20) ~ /^(constraint|primary|foreign|check|unique|exclude)[^a-z0-9_]/) continue
		definition = depth_zero_definition(s, start)
		if (word_at(definition, "not null") && !word_at(definition, "default")) found = 1
	}
	return found
}
# Any DROP is a contract change except the ALTER [COLUMN] <name> forms that only relax a column: DROP NOT NULL, DEFAULT, IDENTITY, EXPRESSION.
# The relaxing word counts only right after the column name, so ALTER TABLE t DROP identity (a column named identity) is still a drop.
function drops_object(s,    pos, before, rest, found) {
	pos = 1; found = 0
	while (match(substr(s, pos), /[^a-z0-9_]drop /)) {
		before = substr(s, 1, pos + RSTART - 1)
		rest = substr(s, pos + RSTART + RLENGTH - 1, 20)
		pos += RSTART + RLENGTH - 1
		if (rest !~ /^(not null|default|identity|expression)[^a-z0-9_]/ || before !~ /[^a-z0-9_]alter (column )?[^ ]+ $/) found = 1
	}
	return found
}
{
	if (!in_quote && !in_block && $0 ~ /^[ \t\r]*--/) next
	n = length($0)
	for (i = 1; i <= n; i++) {
		c = substr($0, i, 1)
		if (in_block) {
			if (c == "*" && substr($0, i + 1, 1) == "/") { in_block = 0; i++; text = text " " }
			continue
		}
		if (in_quote) {
			text = text c
			if (c == "'") in_quote = 0
			continue
		}
		if (c == "'") { in_quote = 1; text = text c; continue }
		if (c == "/" && substr($0, i + 1, 1) == "*") { in_block = 1; i++; continue }
		text = text c
	}
	text = text " "
}
END {
	text = tolower(text)
	gsub(/[ \t\r\n]+/, " ", text)
	if (drops_object(" " text " ")) print "DROP"
	if (word_at(text, "rename")) print "RENAME"
	if (word_at(text, "set not null")) print "SET NOT NULL"
	if (word_at(text, "alter (column )?[^ ]+ (set data )?type")) print "ALTER COLUMN TYPE"
	if (adds_not_null_without_default(" " text " ")) print "ADD COLUMN NOT NULL without DEFAULT"
}
