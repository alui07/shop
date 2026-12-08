# Checks one kustomization file of the tree the gitops and cloud overlays render from, as parsed JSON (brief amendments A18, A19, A48, T1, T11).
# Arguments: $file, the path shown in the messages, and $dir, the kustomization's directory below the staged k8s root ("." for the root). Prints "ERR <reason>" per violation.
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ \\[\\]-]*\\z") then . else tojson end;
def list_keys: ["resources", "components", "bases", "generators", "transformers", "validators"];

# T11: positive allow-list. An entry is a string naming a relative local path; kustomize also runs an inline transformer or generator config given as a map.
def entry_problem($key; $entry):
  if ($entry | type) != "string" then "\($key): entry must be a relative local path string, found \($entry | show)"
  elif $entry | test("//|git@|\\?|:|\\.git(/|\\z)") then "remote entry in resources/components/bases: \($entry | show)"
  elif $entry | test("\\A/") then "absolute path in resources/components/bases: \($entry | show)"
  elif $entry | test("\\A[^/]*\\.[^/]*/") and ($entry | test("\\A\\.\\.?/") | not) then "host-like first segment in resources/components/bases (a scheme-less remote?): \($entry | show)"
  elif $entry | test("\\A[A-Za-z0-9._/-]+\\z") | not then "\($key): entry is not an allowed relative local path (letters, digits and . _ - / only): \($entry | show)"
  else empty end;

# T22: lexical resolution of an entry against $dir; the staged tree holds no symlink (A35). An entry that leaves the k8s root would resolve to other files in Argo CD than in the guard.
def escapes_root($entry):
  reduce (($dir | split("/")) + ($entry | split("/")))[] as $segment ({depth: 0, escaped: false};
    if $segment == "" or $segment == "." then .
    elif $segment == ".." then (if .depth == 0 then .escaped = true else .depth -= 1 end)
    else .depth += 1 end)
  | .escaped;

# T25, R2-1: kustomize matches field names case-insensitively, so only exact field names pass; a variant such as RESOURCES would bypass the exact-name rules below.
def kustomize_fields: ["apiVersion", "kind", "metadata", "resources", "components", "bases", "generators", "transformers", "validators", "patches", "patchesStrategicMerge", "patchesJson6902", "images", "replicas", "replacements",
  "namespace", "namePrefix", "nameSuffix", "commonLabels", "labels", "commonAnnotations", "configMapGenerator", "secretGenerator", "generatorOptions", "crds", "configurations", "vars", "openapi",
  "helmCharts", "helmGlobals", "helmChartInflationGenerator", "buildMetadata", "sortOptions", "originAnnotations"];

def problems:
  if (.items | length) != 1 then "must hold exactly one YAML document, found \(.items | length)"
  else
    .items[0] as $kustomization
    # A18: no entry may reach outside the repository (URL, scheme, git address, ?ref=, absolute or host-like path).
    | (list_keys[] as $key | select($kustomization | has($key))
        | if ($kustomization[$key] | type) != "array" then "\($key): must be a list"
          else $kustomization[$key][] as $entry
            | entry_problem($key; $entry),
              (select(($entry | type) == "string" and escapes_root($entry)) | "\($key): entry leaves the k8s directory, which Argo CD resolves to files the guard does not check: \($entry | show)") end),
      (($kustomization | keys[]) as $field | select((kustomize_fields | index($field)) == null)
        | if (kustomize_fields | map(ascii_downcase) | index($field | ascii_downcase)) != null
          then "key \($field | show) differs only in case from a kustomize field (kustomize matches case-insensitively)"
          # R2-1: Go's encoding/json also folds Unicode (reſources is read as resources), so only exact field names pass.
          else "key \($field | show) is not a kustomize field" end),
      # A19: no Helm chart inflation and no secretGenerator.
      (("helmCharts", "helmChartInflationGenerator", "helmGlobals") as $key | select($kustomization | has($key)) | "Helm chart inflation is not allowed: \($key)"),
      (select($kustomization | has("secretGenerator")) | "secretGenerator is not allowed")
  end;

problems | "ERR \($file | show): " + .
