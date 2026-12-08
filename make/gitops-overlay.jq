# Checks overlays/gitops/kustomization.yaml as parsed JSON (the v1 List of gitops-yaml-tools.sh; brief amendments A0, A5, T2, T3, T9).
# Arguments: $valkey and $mailpit (VALKEY_IMAGE and MAILPIT_IMAGE of versions.mk), $text (the shop digests the text readers of overlay-lib.sh see, as {api, web, keycloak}).
# Prints "ERR <reason>" per violation; when there is none, one line "IMG <json>" holding the three shop newName@digest values as {api, web, keycloak}.
# Attacker strings enter messages through show only, and regexes are anchored with \A and \z (jq's $ matches before a final newline).
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def split_image: (index("@")) as $at
  | (if $at == null then {name: ., digest: ""} else {name: .[:$at], digest: .[$at + 1:]} end)
  | .digest as $digest
  | (.name | capture("\\A(?<repository>.*?)(:(?<tag>[^:/]*))?\\z")) + {digest: $digest};
def expected_names: ["shop-api", "shop-web", "shop-keycloak", "valkey-image-placeholder", "mailpit-image-placeholder"];
def shop_suffixes: ["api", "web", "keycloak"];
def allowed_top_keys: ["apiVersion", "kind", "namespace", "resources", "components", "images", "labels", "commonLabels", "patches"];
def entry_keys: ["name", "newName", "newTag", "digest"];

def entry_problems($index; $entry):
  if ($entry | type) != "object" then "images entry \($index + 1) must be a mapping"
  else
    ($entry.name | show) as $name
    # A0: an images entry holds name, newName, newTag and digest only, all strings (Helm turns newTag: 1.10 into a number).
    | (($entry | keys) - entry_keys | .[] | "images entry \($name) has an unexpected key: \(. | show)"),
      ($entry | to_entries[] | select(.key as $k | entry_keys | index($k) != null) | select(.value | type != "string") | "images entry \($name): \(.key) must be a string, found \(.value | show)")
  end;

def shop_problems($index; $entry):
  ($entry.name | show) as $name
  | (shop_suffixes[$index]) as $suffix
  # A0: a shop image is ghcr.io/alui07/shop/<suffix> pinned by a lowercase sha256 digest that is not all zeros, with no newTag.
  | (if $entry.newName == "ghcr.io/alui07/shop/\($suffix)" then empty else "\($name): newName must be ghcr.io/alui07/shop/\($suffix), found \($entry.newName | show)" end),
    (if ($entry | has("newTag")) then "\($name): newTag is not allowed, shop images are pinned by digest only" else empty end),
    (if ($entry.digest | type) == "string" and ($entry.digest | test("\\Asha256:[0-9a-f]{64}\\z")) then
       (if ($entry.digest | test("\\Asha256:0{64}\\z")) then "zero digest no longer allowed: \($name)" else empty end)
     else "\($name): digest must be sha256: plus 64 lowercase hex, found \($entry.digest | show)" end),
    # T3: the digest the parsed overlay gives (what kustomize deploys) equals the one overlay-lib reads as text (what verify-images checks).
    (if $text[$suffix] == $entry.digest then empty else "the overlay's text and parsed images differ: \($name) digest is \($text[$suffix] | show) in the text reading and \($entry.digest | show) in the parsed reading" end);

# A5: Valkey and Mailpit equal versions.mk.
def pin_problems($index; $entry; $image):
  ($entry.name | show) as $name
  | ($image | split_image) as $want
  | if $want.repository == "" or $want.tag == null or $want.digest == "" then "versions.mk image for \($name) must be repository:tag@digest"
    elif $entry.newName == $want.repository and $entry.newTag == $want.tag and $entry.digest == $want.digest then empty
    else "\($name) must equal deploy/versions.mk: \($image | show)" end;

def problems:
  if (.items | length) != 1 then "the overlay must hold exactly one YAML document, found \(.items | length)"
  else
    .items[0] as $overlay
    # A0: only the overlay keys the bump script and the guard know.
    | (($overlay | keys) - allowed_top_keys | .[] | "top-level key not allowed in the overlay file: \(. | show) (allowed: \(allowed_top_keys | join(", ")))"),
      if ($overlay | has("images") | not) then "no images: block"
      elif ($overlay.images | type) != "array" then "images: must be a list"
      else
        $overlay.images as $images
        | (if ($images | length) == 5 then empty else "images: must hold exactly 5 entries (\(expected_names | join(", "))), found \($images | length)" end),
          ($images | to_entries[] | .key as $i | .value as $entry
            | entry_problems($i; $entry),
              if $i < 5 and ($entry | type) == "object" and $entry.name != expected_names[$i] then "images entry \($i + 1) must be \(expected_names[$i]), found \($entry.name | show)" else empty end,
              if $i < 3 and ($entry | type) == "object" then shop_problems($i; $entry) else empty end,
              if $i == 3 and ($entry | type) == "object" then pin_problems($i; $entry; $valkey) else empty end,
              if $i == 4 and ($entry | type) == "object" then pin_problems($i; $entry; $mailpit) else empty end)
      end
  end;

[problems] as $found
| if ($found | length) > 0 then $found[] | "ERR " + .
  else .items[0].images[:3] | map("\(.newName)@\(.digest)") | {api: .[0], web: .[1], keycloak: .[2]} | "IMG " + tojson
  end
