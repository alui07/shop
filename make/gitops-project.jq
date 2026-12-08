# Checks deploy/gitops/project.yaml as parsed JSON (the v1 List of make gitops-yaml-json; brief amendments R5, M9, M58).
# Prints "ERR <reason>" per violation and "WL <group><TAB><kind>" per namespaceResourceWhitelist item (read by the whitelist join in gitops-render.jq).
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+* -]*\\z") then . else tojson end;
def forbidden: ["Namespace", "Secret", "ServiceAccount", "Role", "RoleBinding", "ClusterRole", "ClusterRoleBinding", "EnvoyProxy", "EnvoyExtensionPolicy", "Backend", "SecurityPolicy", "EnvoyPatchPolicy"];
def allowed_spec_keys: ["description", "sourceRepos", "destinations", "clusterResourceWhitelist", "namespaceResourceWhitelist"];
def items_of($name): (.spec[$name] // []) | if type == "array" then . else [] end;
def whitelist_item_errors:
  (.group // "") as $group | .kind as $kind
  | if (keys - ["group", "kind"] | length) > 0 then "whitelist key not allowed: \(keys - ["group", "kind"] | tojson)"
    elif ($kind | type) != "string" or $kind == "" then "a whitelist item has no kind (group \($group | tojson))"
    elif ($group | type) != "string" then "whitelist group must be a string: \($group | tojson)"
    elif $group == "*" or $kind == "*" then "wildcard in the whitelist: \($group | show)/\($kind | show)"
    elif ($group | test("\\A[a-z0-9.-]*\\z") | not) then "whitelist group has characters outside [a-z0-9.-] (Argo CD matches globs): \($group | tojson)"
    elif ($kind | test("\\A[A-Za-z0-9]+\\z") | not) then "whitelist kind has characters outside [A-Za-z0-9] (Argo CD matches globs): \($kind | tojson)"
    elif (forbidden | index($kind)) != null then "the whitelist must not contain \($kind | show)"
    else empty end;

(.items // []) as $objects
| (if ($objects | length) == 1 then $objects[0] else null end) as $p
| if $p == null then "ERR the file must hold exactly one AppProject, found \($objects | length) objects"
  else $p | (
    (if (keys - ["apiVersion", "kind", "metadata", "spec"] | length) == 0 then empty else "top-level key not allowed: \(keys - ["apiVersion", "kind", "metadata", "spec"] | tojson)" end),
    (if .apiVersion == "argoproj.io/v1alpha1" then empty else "apiVersion must be argoproj.io/v1alpha1" end),
    (if .kind == "AppProject" then empty else "kind must be AppProject" end),
    (if .metadata == {name: "shop", namespace: "argocd"} then empty else "metadata must be exactly name shop, namespace argocd (metadata.name must be shop)" end),
    ([.. | strings, (objects | keys[])] | .[] | select(contains("*")) | "wildcard '*' not allowed: \(tojson)"),
    (if (.spec | type) != "object" then "spec must be a mapping" else
      (.spec | keys - allowed_spec_keys | .[] | "spec key not allowed: \(. | show)"),
      (if (.spec.description // "" | type) == "string" then empty else "spec.description must be a string" end),
      (items_of("sourceRepos") as $repos
       | (if ($repos | length) == 1 then (if $repos[0] == "https://github.com/alui07/shop.git" then empty else "sourceRepos must be exactly https://github.com/alui07/shop.git" end) else "sourceRepos must hold exactly one repository, found \($repos | length)" end)),
      (items_of("destinations") as $destinations
       | (if ($destinations | length) == 1 then
            ($destinations[0] | if type != "object" then "destination must be a mapping" else
              (keys - ["server", "namespace"] | .[] | "destination key not allowed: \(. | show)"),
              (if .server == "https://kubernetes.default.svc" then empty else "destination server must be https://kubernetes.default.svc" end),
              (if .namespace == "shop" then empty else "destination namespace must be shop" end) end)
          else "destinations must hold exactly one destination, found \($destinations | length)" end)),
      (if (.spec | has("clusterResourceWhitelist") | not) then "clusterResourceWhitelist: [] is required"
       elif .spec.clusterResourceWhitelist != [] then "clusterResourceWhitelist must be []" else empty end),
      (items_of("namespaceResourceWhitelist") as $whitelist
       | if ($whitelist | length) == 0 then "namespaceResourceWhitelist must list at least one kind"
         else ($whitelist[] | if type == "object" then whitelist_item_errors else "a whitelist item must be a mapping" end) end)
    end)
  ) | "ERR " + .
  end,
  (if $p != null and ($p.spec.namespaceResourceWhitelist | type) == "array" then $p.spec.namespaceResourceWhitelist[] | select(type == "object" and ([whitelist_item_errors] | length) == 0) | "WL \(.group // "")\t\(.kind)" else empty end)
