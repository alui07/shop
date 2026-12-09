# Helpers shared by the render guards (make/gitops-render.jq, make/cloud-render.jq; brief D86), included with -L make. Attacker strings enter messages through show only;
# regexes are anchored with \A and \z (jq's $ matches before a final newline). Every "anywhere" rule scans every key and every string value at any depth, line by line where it is line-anchored (T8).
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def brief: if type == "string" and length > 120 then .[:120] + "..." else . end;
def ident: "\(.kind | show)/\(.metadata.name | show)";
def every_text: (.. | objects | keys[]), (.. | strings);
def lines: strings | split("\n")[];

# A34, A43: images of any kind at any depth. key_refs are image: and imageName: keys, text_refs are image: lines inside string values (ConfigMap text, patch bodies).
def key_refs: . as $o | (.. | objects) as $x | ("image", "imageName") as $key | select($x | has($key))
  | {key: $key, value: $x[$key], container: ($x.name | if type == "string" then . else "-" end), kind: $o.kind, workload: $o.metadata.name};
def text_refs: . as $o | (.. | lines | capture("\\A\\s*(- )?(?<key>image|imageName):\\s+(?<value>.*)\\z"))
  | {key: .key, value: (.value | gsub("[\"']"; "")), container: "-", kind: $o.kind, workload: $o.metadata.name};
def stray_problems:
  ident as $id
  | ((.. | objects | keys[] | select(test("[Ii]mage|[Rr]eference") and (IN("image", "imageName", "imagePullPolicy", "imagePullSecrets") | not))) | "the render holds an image field the guard cannot bind (image volume, extension image, EnvoyProxy image or a reference key): \($id) \(. | show)"),
    ((.. | lines | sub("\\A\\s*(- )?[\"']?(image|imageName|imagePullPolicy|imagePullSecrets)[\"']?:(\\s|\\z)"; "")
        | select(test("(\\A|[^A-Za-z0-9_])[A-Za-z0-9_]*([Ii]mage|[Rr]eference)[A-Za-z0-9_]*[\"']?\\s*:")))
      | "the render holds an image field the guard cannot bind (image volume, extension image, EnvoyProxy image or a reference key): \($id) \(. | brief | show)");
def nonscalar_problems: key_refs | select(.value | type != "string") | "the render holds an image: key without a scalar value (image volume or extension image): \(.kind) \(.workload) \(.key) \(.value | brief | show)";

# T18: a digest is sha256: plus exactly 64 lowercase hex, for third-party images as for shop images.
def digest_pinned: test("\\A[^@\\s]+@sha256:[0-9a-f]{64}\\z");
