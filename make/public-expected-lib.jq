# The expected file of overlays/public (A13): which parsed objects it holds and how a difference is printed. Included by make/public-render.jq.
include "k8s-render-lib";

def object_key: "\(.kind)/\(.metadata.namespace // "-")/\(.metadata.name)";

# The three shop images are what a Deploy pull request changes. Valkey and Mailpit are bound to versions.mk by make/gitops-render.jq; the databases'
# imageName stays in the expected file.
def without_images:
  if .kind == "Deployment" then
    (.spec.template.spec | .containers, .initContainers) |= (if . == null then . else map(if has("image") then .image = "(image)" else . end) end)
  else . end;

# $render: every object of the render; $server: {"<folder>/<file>": [documents]} of the files platform.sh applies (a Helm values file or
# k3s-config.yaml is one plain mapping). Images and source commit are in neither, so a Deploy pull request never changes the expected file.
def plain_mapping: endswith("-values.yaml") or endswith("/k3s-config.yaml");
def entries($render; $server):
  ($render[] | {key: object_key, value: without_images}),
  ($server | to_entries[] | .key as $file | .value[]
    | {key: (if $file | plain_mapping then $file else "\($file) \(object_key)" end), value: .});
def duplicate_keys($render; $server): [entries($render; $server).key] | group_by(.) | map(select(length > 1) | .[0]);
def snapshot($render; $server): [entries($render; $server)] | from_entries;

# The leaves are only for the message: the verdict is the equality of the two values. A leaf is keyed by its path as JSON, so a key that holds a
# dot cannot stand for two steps.
def leaves: . as $root
  | [paths((type != "object" and type != "array") or length == 0) as $path
     | {key: ($path | tojson), value: ($root | getpath($path))}] | from_entries;
def value_text: tojson | brief;
def path_text: fromjson | map(if type == "number" then tostring elif test("\\A[A-Za-z0-9_/-]+\\z") then . else tojson end) | join(".");
def differences($want; $have):
  ($want | leaves) as $w | ($have | leaves) as $h
  | [(($w | keys_unsorted) + ($h | keys_unsorted) | unique)[] as $path
     | if ($w | has($path) | not) then "\($path | path_text): unexpected \($h[$path] | value_text)"
       elif ($h | has($path) | not) then "\($path | path_text): missing, expected \($w[$path] | value_text)"
       elif $w[$path] != $h[$path] then "\($path | path_text): expected \($w[$path] | value_text), found \($h[$path] | value_text)"
       else empty end]
  | if length == 0 then ["differs from the expected file"] else .[:8] end | .[];

def expected_problems($expected; $found):
  if $expected == $found then empty
  else
    ((($expected | keys) + ($found | keys) | unique)[] as $key
     | if ($expected | has($key) | not) then "\($key | show): not in the expected file"
       elif ($found | has($key) | not) then "\($key | show): in the expected file, missing from the tree"
       elif $expected[$key] != $found[$key] then "\($key | show) \(differences($expected[$key]; $found[$key]))"
       else empty end),
    "the render or a file platform.sh applies differs from the expected file: review the change, then make public-guard-expected-update"
  end;
