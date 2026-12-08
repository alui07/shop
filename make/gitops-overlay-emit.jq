# Writes a parsed overlay (one object) as block-style YAML in the layout of deploy/k8s/overlays/gitops/kustomization.yaml, so fixture overlays keep the
# text format the overlay-lib.sh readers expect: `images:` at column 0, list items indented by two, entry fields by four (T4).
# Argument: $header, the comment lines of the real overlay. Helm sorts keys, so the real key order is restored from the priority list.
def priority: ["apiVersion", "group", "kind", "namespace", "resources", "components", "images", "name", "newName", "newTag", "digest", "patches", "target", "patch"];
def ordered_keys: keys | sort_by(. as $key | [(priority | index($key)) // 99, $key]);
def plain: type == "string" and test("\\A[A-Za-z0-9_./^][A-Za-z0-9_./:@=,+^()|$-]*\\z")
  and (test("\\A[-+]?[0-9.]+([eE][-+]?[0-9]+)?\\z") | not) and (IN("true", "false", "null", "yes", "no", "on", "off", "y", "n") | not);
def block_string: type == "string" and contains("\n") and (test("\\A[ \n]|\n\\z|[^\n -~]") | not);
def pad($n): " " * $n;
def inline: if type == "string" and plain then . elif type == "object" and length == 0 then "{}" elif type == "array" and length == 0 then "[]" else tojson end;
def nonempty_container: (type == "object" or type == "array") and length > 0;
# The lines of an object or list written at $indent.
def lines($indent):
  if type == "object" then
    . as $object | ordered_keys[] as $key | $object[$key] as $value | ($key | inline) as $name
    | if $value | block_string then
        "\(pad($indent))\($name): |-", ($value | split("\n")[] | if . == "" then "" else "\(pad($indent + 2))\(.)" end)
      elif $value | nonempty_container then "\(pad($indent))\($name):", ($value | lines($indent + 2))
      else "\(pad($indent))\($name): \($value | inline)" end
  else
    .[] | if type == "object" and length > 0 then [lines($indent + 2)] as $body | "\(pad($indent))- \($body[0] | ltrimstr(pad($indent + 2)))", $body[1:][]
      elif nonempty_container then "\(pad($indent))-", lines($indent + 2)
      else "\(pad($indent))- \(inline)" end
  end;
($header | rtrimstr("\n")), lines(0)
