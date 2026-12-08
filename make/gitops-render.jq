# Checks the kustomize render of overlays/gitops as parsed JSON (the v1 List of gitops-yaml-tools.sh; brief amendments M2, M8, M31, M45, A34, A43, A48, A52, R5, M9, T8 to T10).
# Arguments: $valkey and $mailpit (versions.mk images), $shop ({api, web, keycloak} newName@digest values of the overlay, or null when the overlay check failed),
# $cnpg (the sorted imageName set of the base's CNPG Clusters), $whitelist (the AppProject whitelist as "<group>\t<kind>" strings, or null when the project check failed).
# Prints "ERR <reason>" per violation. Every "anywhere" rule scans every key and every string value at any depth, line by line where the rule is line-anchored (T8).
# Attacker strings enter messages through show only; regexes are anchored with \A and \z (jq's $ matches before a final newline).
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def brief: if type == "string" and length > 120 then .[:120] + "..." else . end;
def group: .apiVersion | if contains("/") then split("/")[0] else "" end;
def ident: "\(.kind | show)/\(.metadata.name | show)";
def every_text: (.. | objects | keys[]), (.. | strings);
def lines: strings | split("\n")[];
def cnpg_cluster: .kind == "Cluster" and group == "postgresql.cnpg.io";
def database_cluster: .kind == "Cluster" and (.metadata.name | IN("shop-db", "keycloak-db"));
def sync_options: {key: "argocd.argoproj.io/sync-options", value: "Prune=false,Delete=false"};
def has_sync_options: database_cluster and (.metadata.annotations | type) == "object" and .metadata.annotations[sync_options.key] == sync_options.value;

# M2: no argocd.argoproj.io text anywhere except the sync-options annotation on the two database Clusters, which must carry it.
def argocd_problems:
  ident as $id
  | ([.. | objects | to_entries[] | select(.key | contains("argocd.argoproj.io"))]) as $entries
  | (if has_sync_options then ($entries | index([sync_options]) as $at | .[:$at] + .[$at + 1:]) else $entries end) as $offending
  | ($offending[] | "argocd.argoproj.io annotation not allowed: \($id) \(.key | show): \(.value | show)"),
    ([.. | strings | select(contains("argocd.argoproj.io"))][] | "argocd.argoproj.io annotation not allowed: \($id) \(. | brief | show)"),
    (if cnpg_cluster and database_cluster and (has_sync_options | not) then "CNPG Cluster \(.metadata.name | show) lacks argocd.argoproj.io/sync-options: Prune=false,Delete=false" else empty end);

# M31: no helm.sh/ text anywhere (Argo CD maps helm.sh/hook and resource-policy annotations on any manifest).
def helm_problems: ident as $id | [every_text | select(contains("helm.sh/"))] | unique | .[:3][] | "helm.sh/ key not allowed (Argo CD maps it to hooks and resource policy): \($id) \(. | brief | show)";

# M45: a ClientTrafficPolicy keeps Envoy's path normalisation: escapedSlashesAction absent or UnescapeAndRedirect, disableMergeSlashes absent or false, no other normalisation text.
def ctp_problems:
  select(.kind == "ClientTrafficPolicy")
  | (.metadata.name | show) as $name
  | ([.. | objects | to_entries[] | select(.key == "escapedSlashesAction" and .value != "UnescapeAndRedirect")][] | "ClientTrafficPolicy \($name): escapedSlashesAction \(.value | show) not allowed (default UnescapeAndRedirect only)"),
    ([.. | objects | to_entries[] | select(.key == "disableMergeSlashes" and .value != false)][] | "ClientTrafficPolicy \($name): disableMergeSlashes \(.value | show) not allowed"),
    ([every_text | select(test("[Nn]ormali[sz]|escapedSlashesAction|disableMergeSlashes") and (. != "escapedSlashesAction") and (. != "disableMergeSlashes"))] | unique | .[:3][] | "ClientTrafficPolicy \($name): path normalisation setting not allowed: \(. | brief | show)");

# M8: a Service is ClusterIP only (a missing type is ClusterIP), without externalIPs or externalName; a CNPG Cluster has no backup, externalClusters, managed or plugins and bootstraps with initdb only.
def service_problems:
  select(.apiVersion == "v1" and .kind == "Service" and (.spec | type) == "object")
  | (.metadata.name | show) as $name
  | (if (.spec | has("type")) and .spec.type != "ClusterIP" then "Service \($name): type \(.spec.type | show) not allowed (ClusterIP only)" else empty end),
    (if (.spec | has("externalIPs")) then "Service \($name): externalIPs not allowed" else empty end),
    (if (.spec | has("externalName")) then "Service \($name): externalName not allowed" else empty end);
def cnpg_problems:
  select(cnpg_cluster and (.spec | type) == "object")
  | (.metadata.name | show) as $name
  | (("backup", "externalClusters", "managed", "plugins") as $key | select(.spec | has($key)) | "CNPG Cluster \($name): spec.\($key) not allowed"),
    (select(.spec | has("bootstrap"))
      | if (.spec.bootstrap | type) != "object" then "CNPG Cluster \($name): spec.bootstrap must be a mapping"
        else (.spec.bootstrap | keys[] | select(. != "initdb") | "CNPG Cluster \($name): spec.bootstrap.\(. | show) not allowed") end);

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
def registry_problem($image):
  if $image | startswith("ghcr.io/alui07/shop/") then
    (if $shop == null or any($shop[]; . == $image) then empty else "shop image is not one of the overlay's newName@digest values: \($image | show)" end)
  elif $image == $valkey or $image == $mailpit then empty
  elif $image | startswith("ghcr.io/cloudnative-pg/postgresql:") then
    (if any($cnpg[]; . == $image) then empty else "CNPG Postgres image differs from the imageName in the tree's base: \($image | show)" end)
  else "image outside the allowed registries and names (shop images only from ghcr.io/alui07/shop/): \($image | show)" end;

def wanted: {"Deployment valkey": $valkey, "Deployment mailpit": $mailpit}
  + (if $shop == null then {} else {"Deployment api": $shop.api, "Deployment web": $shop.web, "Deployment keycloak": $shop.keycloak} end);
def binding_problem:
  "\(.kind) \(.workload)" as $workload
  | ($workload | show) as $label
  | .value as $image
  | if $workload | IN("Cluster shop-db", "Cluster keycloak-db") then
      (if any($cnpg[]; . == $image) then empty else "\($label): CNPG image \($image | show) is not an imageName of the tree's base" end)
    elif wanted | has($workload) then
      (if wanted[$workload] == $image then empty else "\($workload) container \(.container | show): image \($image | show) must equal \(wanted[$workload] | show)" end)
    elif $shop == null and ($workload | IN("Deployment api", "Deployment web", "Deployment keycloak")) then empty
    else "unexpected workload with an image: \($label) (container \(.container | show), image \($image | show))" end;

def object_problems: argocd_problems, helm_problems, ctp_problems, service_problems, cnpg_problems, stray_problems, nonscalar_problems;

def problems:
  .items as $objects
  | ([$objects[] | select((.apiVersion | type) != "string" or (.kind | type) != "string" or (.metadata | type) != "object" or (.metadata.name | type) != "string")]) as $malformed
  | if ($malformed | length) > 0 then "a rendered object lacks a string apiVersion, kind or metadata.name: \($malformed[0] | tojson | brief)"
    else
      ([$objects[] | every_text]) as $texts
      | ([$objects[] | (key_refs, text_refs) | select(.value | type == "string")]) as $refs
      | ($refs | map(.value) | unique) as $images
      | ($objects[] | object_problems),
        # A8: the render holds no Secret, no imagePullPolicy: Never, no host namespace or host path, no privileged container and no placeholder.
        (if any($objects[]; .kind == "Secret") then "the render holds a Secret" else empty end),
        (if any($objects[] | .. | objects | select(has("imagePullPolicy")) | .imagePullPolicy; . == "Never") or any($texts[]; test("imagePullPolicy: Never")) then "the render holds imagePullPolicy: Never" else empty end),
        (("hostNetwork", "hostPID", "hostIPC", "hostPath", "hostPort") as $field | select(any($texts[]; test("(\\A|[^A-Za-z])\($field)"))) | "the render holds \($field)"),
        (select(any($objects[] | .. | objects | select(has("privileged")) | .privileged; . == true or . == "true") or any($texts[]; test("(\\A|[^A-Za-z])privileged: true"))) | "the render holds privileged: true"),
        (([$texts[] | select(test("placeholder"; "i"))] | unique) as $placeholders | select(($placeholders | length) > 0)
          | "the render still holds a placeholder: \($placeholders[:3] | map(brief | show) | join("; "))"),
        # A48, A52: the core Namespace shop carries policy.sigstore.dev/include: "true" (admission verifies only namespaces that opt in).
        (select(any($objects[]; .apiVersion == "v1" and .kind == "Namespace" and .metadata.name == "shop" and (.metadata.labels | type) == "object" and .metadata.labels["policy.sigstore.dev/include"] == "true") | not)
          | "the Namespace lacks the label policy.sigstore.dev/include: \"true\" under metadata.labels"),
        # R5, M9: every rendered kind is in the AppProject whitelist; Namespace shop and EnvoyProxy shop-proxy are exempt (the Application deletes them from Argo CD's render), any other Namespace or EnvoyProxy fails.
        ($objects[] | select(.kind | IN("Namespace", "EnvoyProxy"))
          | select((.kind == "Namespace" and group == "" and .metadata.name == "shop") or (.kind == "EnvoyProxy" and group == "gateway.envoyproxy.io" and .metadata.name == "shop-proxy") | not)
          | "unexpected Namespace or EnvoyProxy in the render: \(ident)"),
        (select($whitelist != null) | [$objects[] | select(.kind | IN("Namespace", "EnvoyProxy") | not) | {group: group, kind: .kind}] | unique[]
          | select(. as $k | any($whitelist[]; . == "\($k.group)\t\($k.kind)") | not) | "rendered kind not in the AppProject whitelist: \(.group | show)/\(.kind | show)"),
        # A34: every image is pinned by digest, from an allowed registry and bound to its own workload.
        (if ($images | length) == 0 then "the render holds no image" else empty end),
        ($images[] | ((if digest_pinned then empty else "image without a digest: \(. | show)" end), registry_problem(.))),
        ($refs[] | binding_problem),
        (select($shop != null) | ("api", "web", "keycloak") as $suffix | select(any($images[]; . == $shop[$suffix]) | not) | "the overlay's \($suffix) digest does not appear in the render")
    end;

[problems] | unique | .[] | "ERR " + .
