# Secrets (E7, E8, E24, T8, D3): no Secret; ExternalSecret and SecretStore keep their properties (the exact content is the expected file's);
# every secret reference is produced by exactly one ExternalSecret. Included by make/cloud-render.jq.
include "k8s-render-lib";
include "cloud-common-lib";

def external_secrets($items): of_kind($items; "ExternalSecret");
def target_of: .spec | obj | .target | obj | .name;

def data_entry_problem($name):
  if type == "object" and keys == ["remoteRef", "secretKey"] and (.secretKey | type) == "string"
     and (.remoteRef | obj | keys) == ["key"] and (.remoteRef.key | type) == "string"
     and (.remoteRef.key | test("\\Ashop/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*\\z")) and (.remoteRef.key | test("(\\A|/)\\.\\.?(/|\\z)") | not) then empty
  else "ExternalSecret \($name): every data entry must be exactly {secretKey, remoteRef: {key: shop/...}} (E7): \(. | tojson | brief | show)" end;

def es_problems:
  .items | external_secrets(.)[] | (.metadata.name | show) as $name | (.spec | obj) as $spec
  | (if ($spec | keys) != ["data", "refreshInterval", "secretStoreRef", "target"]
     then "ExternalSecret \($name): spec keys must be exactly data, refreshInterval, secretStoreRef, target "
          + "(no dataFrom, sourceRef, template or generatorRef)" else empty end),
    (if $spec.secretStoreRef != {kind: "SecretStore", name: "cloud"} then
      "ExternalSecret \($name): secretStoreRef must be exactly {kind: SecretStore, name: cloud} (E7)" else empty end),
    (if $spec.target != {name: .metadata.name, creationPolicy: "Owner"}
     then "ExternalSecret \($name): target must be exactly {name: <metadata.name>, creationPolicy: Owner}" else empty end),
    (if ($spec.data | type) != "array" or ($spec.data | length) == 0 then "ExternalSecret \($name): data must be a non-empty list"
     else ($spec.data[] | data_entry_problem($name)),
          (($spec.data | map(.secretKey?) | group_by(.) | map(select(length > 1) | .[0]))[] | "ExternalSecret \($name): secretKey \(. | show) twice") end);

def store_problems:
  .items as $items
  | (if (named($items; "SecretStore"; "cloud") | length) != 1 then "exactly one SecretStore named cloud is required (E7)" else empty end),
    ($items[] | select(.kind == "SecretStore") | (.spec | obj) as $spec
      | (if ($spec | keys) != ["provider"] or ($spec.provider | obj | keys | length) != 1
            or ($spec.provider | keys[0] | IN("aws", "gcp", "azurekv", "vault") | not)
         then "SecretStore: spec must be exactly one provider of aws, gcp, azurekv or vault, nothing else" else empty end),
        ([$spec | .. | objects | keys[] | select(test("secret"; "i"))][]
          | "SecretStore: key \(. | show) references a Secret (the store authenticates with the workload identity)"));

def secret_problems:
  .items as $items
  | ($items[] | select(.kind == "Secret") | "the render holds a Secret: \(ident)"),
    (external_secrets($items) | map(target_of) | group_by(.) | map(select(length > 1) | .[0])[] | "two ExternalSecrets produce the Secret \(. | show)"),
    (external_secrets($items) | map({key: (target_of | tostring), value: [.spec.data | arr | .[] | .secretKey?]}) | from_entries) as $produced
    | ($items[] | select(.kind | IN("ExternalSecret", "SecretStore", "Certificate") | not) | . as $o
        | (.. | objects | select(has("secretKeyRef")) | .secretKeyRef) as $ref
        | if ($ref | type) != "object" or ($ref | keys) != ["key", "name"]
          then "\($o | ident): secretKeyRef must be exactly {name, key} (no optional): \($ref | tojson | brief | show)"
          elif $produced[$ref.name] == null then "\($o | ident): secretKeyRef names \($ref.name | show), which no ExternalSecret produces (E8)"
          elif ($produced[$ref.name] | index($ref.key)) == null
          then "\($o | ident): secretKeyRef key \($ref.key | show) is not a data key of ExternalSecret \($ref.name | show) (E8)" else empty end),
      ($items[] | select(.kind | IN("ExternalSecret", "SecretStore", "Certificate") | not) | . as $o
        | [.. | objects | keys[] | select(test("secret"; "i") and . != "secretKeyRef")][] |
          "\($o | ident): secret reference the guard does not model: \(. | show)");
