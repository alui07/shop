# Checks deploy/gitops/argocd-route.yaml as parsed JSON (the v1 List of make gitops-yaml-json; brief amendments M43, M45, M48, M54, M58, M62).
# Prints one "ERR <reason>" line per violation; nothing when the file is acceptable. Every object, rule, match and backend has an exact key set,
# because Gateway API defaults a missing path to PathPrefix / and a missing method to every method.
# The forwarding matches are pinned as data in pinned below: the route must hold a subset (any order, no duplicate), so removing an endpoint works
# and adding or changing one needs an earlier reviewed pull request that changes this list. Re-check it against the Argo CD UI endpoints on every Argo CD bump.
def keyset: if type == "object" then keys else null end;
def exact($want): keyset == ($want | sort);
def at($path): try getpath($path) catch null;

# Each entry is "<rule kind> <path type> <path value>"; every match is method GET.
def pinned: [
  "forward Exact /",
  "forward PathPrefix /assets",
  "forward RegularExpression /[A-Za-z0-9._-]+\\.(js|css)",
  "forward PathPrefix /applications",
  "forward PathPrefix /settings",
  "forward PathPrefix /user-info",
  "forward Exact /api/version",
  "forward Exact /api/v1/settings",
  "forward Exact /api/v1/session/userinfo",
  "forward RegularExpression /api/v1/account/can-i/[a-z0-9]([-a-z0-9]*[a-z0-9])?/[a-z0-9]([-a-z0-9]*[a-z0-9])?/[a-z0-9]([-a-z0-9]*[a-z0-9])?/[a-z0-9]([-a-z0-9]*[a-z0-9])?(/[a-z0-9]([-a-z0-9]*[a-z0-9])?)?",
  "forward Exact /api/v1/projects",
  "forward RegularExpression /api/v1/projects/[a-z0-9]([-a-z0-9]*[a-z0-9])?(/detailed|/globalprojects)?",
  "forward Exact /api/v1/applications",
  "forward RegularExpression /api/v1/applications/[a-z0-9]([-a-z0-9]*[a-z0-9])?",
  "forward RegularExpression /api/v1/applications/[a-z0-9]([-a-z0-9]*[a-z0-9])?/(resource-tree|managed-resources|events|syncwindows|links)",
  "stream Exact /api/v1/stream/applications",
  "stream RegularExpression /api/v1/stream/applications/[a-z0-9]([-a-z0-9]*[a-z0-9])?/resource-tree"
];

def filter_expected: {apiVersion: "gateway.envoyproxy.io/v1alpha1", kind: "HTTPRouteFilter", metadata: {name: "not-found", namespace: "argocd"}, spec: {directResponse: {statusCode: 404}}};
def catch_all: {matches: [{path: {type: "PathPrefix", value: "/"}}], filters: [{type: "ExtensionRef", extensionRef: {group: "gateway.envoyproxy.io", kind: "HTTPRouteFilter", name: "not-found"}}]};

def rule_kind:
  if exact(["backendRefs", "matches"]) then "forward"
  elif exact(["backendRefs", "matches", "timeouts"]) and .timeouts == {request: "0s"} then "stream"
  else null end;

def match_errors($where):
  if exact(["method", "path"]) | not then "\($where): a match must have exactly the keys method and path: \(tojson)"
  elif .method != "GET" then "\($where): a forwarding match must have method GET: \(tojson)"
  elif (.path | exact(["type", "value"])) | not then "\($where): a path must have exactly the keys type and value: \(.path | tojson)"
  elif ((.path.type | type) != "string") or ((.path.value | type) != "string") then "\($where): path type and value must be strings: \(.path | tojson)"
  else empty end;

def rule_errors($index):
  "rule \($index + 1)" as $where
  | rule_kind as $kind
  | if $kind == null then "\($where): must be a forwarding rule (exactly matches and backendRefs), a stream rule (plus timeouts with only request: 0s) or the catch-all rule at the end: \(keyset | tojson)"
    else
      (if .backendRefs == [{name: "argocd-server", port: 80}] then empty else "\($where): backendRefs must be exactly one backend argocd-server port 80, found \(.backendRefs | tojson)" end),
      (if (.matches | type) == "array" and (.matches | length) > 0 then (.matches[] | match_errors($where)) else "\($where): matches must be a non-empty list (an empty list matches PathPrefix /)" end)
    end;

def route_errors:
  (if exact(["apiVersion", "kind", "metadata", "spec"]) then empty else "the HTTPRoute must have exactly the keys apiVersion, kind, metadata and spec" end),
  (if .apiVersion == "gateway.networking.k8s.io/v1" then empty else "apiVersion must be gateway.networking.k8s.io/v1" end),
  (if .metadata == {name: "argocd", namespace: "argocd"} then empty else "metadata must be exactly name argocd, namespace argocd" end),
  (if (.spec | exact(["hostnames", "parentRefs", "rules"])) then empty else "spec must have exactly the keys parentRefs, hostnames and rules" end),
  (if at(["spec", "parentRefs"]) == [{name: "shop", namespace: "shop", sectionName: "http"}] then empty else "spec.parentRefs must be exactly the shop gateway listener http" end),
  (if at(["spec", "hostnames"]) == ["argocd.localhost"] then empty else "spec.hostnames must be exactly argocd.localhost" end),
  (at(["spec", "rules"]) as $rules
   | if ($rules | type) != "array" or ($rules | length) < 2 then "spec.rules must hold at least one forwarding rule and the catch-all rule"
     else
       ($rules[:-1]) as $forwarding
       | (if $rules[-1] == catch_all then empty else "the last rule must be exactly PathPrefix / with the one ExtensionRef filter to the HTTPRouteFilter not-found, no backend, no timeouts" end),
         ($forwarding | to_entries[] | .key as $i | .value | rule_errors($i)),
         ([$forwarding[] | rule_kind | select(. != null)] | group_by(.)[] | select(length > 1) | "more than one \(.[0]) rule"),
         ([$forwarding[] | rule_kind as $kind | select($kind != null) | (.matches // [])[]? | select(type == "object" and ((.path | type) == "object") and (.method == "GET")) | "\($kind) \(.path.type) \(.path.value)"]
          | (.[] | select(. as $signature | pinned | index($signature) | not) | "forwarding match \(tojson) (rule kind, path type, path value) is not in the pinned set in make/gitops-route.jq; the allowed endpoints change only in an earlier reviewed pull request"),
            (group_by(.)[] | select(length > 1) | "duplicate forwarding match \(.[0] | tojson)"))
     end);

(.items // []) as $items
| ([$items[] | select(type == "object" and .kind == "HTTPRouteFilter")]) as $filters
| ([$items[] | select(type == "object" and .kind == "HTTPRoute")]) as $routes
| (
    (if ($items | length) == 2 and ($filters | length) == 1 and ($routes | length) == 1 then empty
     else "the file must hold exactly one HTTPRouteFilter and one HTTPRoute, found \($items | length) objects (\([$items[] | .kind?] | tojson))" end),
    (if ($filters | length) == 1 and $filters[0] != filter_expected then "the HTTPRouteFilter document must be exactly the not-found direct response (status 404) in namespace argocd" else empty end),
    (if ($routes | length) == 1 then $routes[0] | route_errors else empty end)
  )
| "ERR " + .
