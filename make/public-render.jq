# Checks the parsed render of overlays/public and the files platform.sh applies (slice 7 brief "Guard", amendments A13, A14, A27, A35, A38).
# Input: the v1 List of the render. Arguments: $mode (update prints the new expected file; check prints "ERR <reason>" per violation),
# $server ({"<folder>/<file>": [documents]} of the files platform.sh applies), and in check mode $expected,
# $realm_duplicates (not empty: the realm file repeats a key), $gitops and $public (the two overlay files) and their markers $gitops_commit, $public_commit, $gitops_rollback, $public_rollback.
# The expected file holds the whole render but the image references, and those files (A38). The rules here must hold even
# after a reviewer regenerates it. Attacker strings enter messages through show only; regexes are anchored with \A and \z.
include "k8s-render-lib";
include "public-expected-lib";
include "public-workload-lib";

def of_kind($items; $kind): [$items[] | select(.kind == $kind)];

def gateway_problems($items):
  ({shop: "shop-proxy", "shop-admin": "shop-admin-proxy"} | to_entries[] | .key as $gateway | .value as $proxy
    | named($items; "Gateway"; $gateway) as $found
    | if ($found | length) != 1 or $found[0].spec.infrastructure.parametersRef != {group: "gateway.envoyproxy.io", kind: "EnvoyProxy", name: $proxy}
      then "Gateway \($gateway) must exist and reference EnvoyProxy \($proxy) through spec.infrastructure.parametersRef" else empty end),
  (of_kind($items; "Gateway")[] | (.metadata.name | show) as $name
    | (if .metadata.name | IN("shop", "shop-admin") then empty else "unexpected Gateway: \($name)" end),
      (.spec.listeners | list[] | select(.allowedRoutes != {namespaces: {from: "Same"}})
        | "Gateway \($name) listener \(.name | show): allowedRoutes must be exactly namespaces from Same")),
  (named($items; "Gateway"; "shop")[] | [.spec.listeners | list[] | {name, port}] | sort_by(.port)
    | select(. != [{name: "http", port: 80}, {name: "https", port: 443}]) | "Gateway shop must listen on http 80 and https 443 only, found \(tojson | brief | show)");

def parents($route): [$route.spec.parentRefs | list[] | select(.name == "shop" and (.kind // "Gateway") == "Gateway")];
def backends($route): [$route.spec.rules | list[] | .backendRefs | list[]];
def policy_targets: [(.spec.targetRefs | list[]), (.spec.targetRef // empty)];

def route_problems($items):
  named($items; "BackendTrafficPolicy"; "shop") as $shop_policy
  | ([$shop_policy[] | policy_targets[] | select(.kind == "HTTPRoute" and (has("sectionName") | not)) | .name]) as $limited
  | of_kind($items; "HTTPRoute")[] | select(parents(.) | length > 0) | . as $route | (.metadata.name | show) as $name
  | (backends($route)) as $backends
  | select($backends | length > 0)
  | (if $route.metadata.name | IN($limited[]) then empty
     else "HTTPRoute \($name) has a backend on Gateway shop and BackendTrafficPolicy shop does not target it (no per-IP limit)" end),
    (of_kind($items; "BackendTrafficPolicy")[] | select(.metadata.name != "shop")
      | select(any(policy_targets[]; .kind == "HTTPRoute" and .name == $route.metadata.name) or (.spec | has("targetSelectors")))
      | "BackendTrafficPolicy \(.metadata.name | show) may override BackendTrafficPolicy shop on HTTPRoute \($name)"),
    ($backends[] | select((.name | IN("web", "api") | not) or (.kind // "Service") != "Service" or has("namespace"))
      | "HTTPRoute \($name) on Gateway shop may reach only Services web and api, found \(.name | show)"),
    (if any(parents($route)[]; .sectionName != "https") then "HTTPRoute \($name) has a backend and must attach to listener https of Gateway shop only" else empty end);

def node_port_problems($items):
  named($items; "EnvoyProxy"; "shop-proxy") as $found
  | ($found[0].spec.provider.kubernetes.envoyService // {}) as $service
  | (if $service.type == "NodePort" then empty else "shop-proxy: envoyService type must be NodePort" end),
    (if $service.externalTrafficPolicy == "Local" then empty else "shop-proxy: externalTrafficPolicy must be Local (per-IP limits count the client address)" end),
    (if $service.patch == {type: "StrategicMerge", value: {spec: {ports: [{port: 80, nodePort: 80}, {port: 443, nodePort: 443}]}}} then empty
     else "shop-proxy: the Service patch must set exactly NodePorts 80 and 443" end);

# platform.sh applies these two files itself and Argo CD never does (it deletes both objects from its render), so each must be what the render was
# checked as. The overlay adds the admission label to the Namespace; kubectl gives the server the file without it.
def applied_problems($items; $server):
  (if ($server["components/public/envoy-proxy.yaml"]) == named($items; "EnvoyProxy"; "shop-proxy") then empty
   else "components/public/envoy-proxy.yaml (applied by platform.sh) differs from EnvoyProxy shop-proxy of the render" end),
  (if ($server["base/namespace.yaml"]) == [named($items; "Namespace"; "shop")[] | del(.metadata.labels["policy.sigstore.dev/include"])] then empty
   else "base/namespace.yaml (applied by platform.sh) differs from Namespace shop of the render" end);

def admin_proxy_problems($server):
  ($server["server/envoy-proxy-admin.yaml"] // []) as $documents
  | if ($documents | length) == 1 and ($documents[0] | .kind == "EnvoyProxy" and .metadata.name == "shop-admin-proxy" and .metadata.namespace == "shop"
      and .spec.provider.kubernetes.envoyService == {type: "ClusterIP"})
    then empty else "server/envoy-proxy-admin.yaml must be exactly EnvoyProxy shop-admin-proxy with envoyService type ClusterIP and nothing else" end;

# The env entries of a Deployment whose name Spring or Keycloak would read as $name, with the container.
def env_entries($items; $deployment; $name):
  [named($items; "Deployment"; $deployment)[] | containers(.)[] | .name as $container | .env | list[]
   | select((.name | tostring | normalized_name) == ($name | normalized_name)) | {container: $container, name, value}];
def env_is($items; $deployment; $container; $name; $value):
  if env_entries($items; $deployment; $name) == [{container: $container, name: $name, value: $value}] then empty
  else "Deployment \($deployment) container \($container) must set \($name) exactly once, to \($value | show)" end;

def hostname($items):
  [named($items; "Gateway"; "shop")[] | .spec.listeners | list[] | select(.name == "https") | .hostname | select(type == "string")]
  | if length == 1 and (.[0] | test("\\A[a-z0-9-]+(\\.[a-z0-9-]+)+\\z")) then .[0] else null end;

def hostname_problems($items; $server):
  hostname($items) as $host
  | if $host == null then "Gateway shop listener https needs one DNS hostname"
    else
      (of_kind($items; "Gateway")[] | .metadata.name as $gateway | .spec.listeners | list[] | select(.hostname != $host)
        | "Gateway \($gateway | show) listener \(.name | show): hostname must be \($host)"),
      (of_kind($items; "HTTPRoute")[] | select(.spec.hostnames != [$host]) | "HTTPRoute \(.metadata.name | show): hostnames must be exactly \($host)"),
      env_is($items; "api"; "api"; "SHOP_PUBLIC_ORIGIN"; "https://\($host)"),
      env_is($items; "api"; "api"; "SHOP_AUTH_ISSUER"; "https://\($host):8089/realms/shop"),
      env_is($items; "keycloak"; "keycloak"; "KC_HOSTNAME"; "https://\($host):8089"),
      env_is($items; "keycloak"; "import"; "SHOP_PUBLIC_ORIGIN"; "https://\($host)"),
      (if [$server["server/certificate.yaml"] // [] | .[] | .spec.dnsNames] == [[$host]] then empty
       else "server/certificate.yaml: dnsNames must be exactly \($host)" end)
    end;

def api_problems($items):
  named($items; "Deployment"; "api") as $found
  | (if ($found | length) == 1 and $found[0].spec.replicas == 1 then empty else "Deployment api must have exactly one replica" end),
    (of_kind($items; "HorizontalPodAutoscaler")[] | "no HorizontalPodAutoscaler is allowed on the one-node server: \(.metadata.name | show)"),
    env_is($items; "api"; "api"; "SPRING_PROFILES_ACTIVE"; "seed"),
    env_is($items; "api"; "api"; "SHOP_PAYMENT_PROVIDER"; "fake"),
    env_is($items; "api"; "api"; "SHOP_DEMO_ENABLED"; "true"),
    env_is($items; "keycloak"; "import"; "SHOP_REGISTRATION_ALLOWED"; "false"),
    api_pod_problems($found);

# No development leftovers: localhost addresses, the kind stack's test users and their Secret.
def word_problems($items; $server):
  [($items, $server) | every_text | select(test("localhost|127\\.0\\.0\\.1|::1|shop_test_|keycloak-test-users|keycloak-users|@example\\.test"; "i"))]
  | unique[] | "localhost or test user text is not allowed on the public server: \(brief | show)";

def keycloak_sources:
  [{namespaceSelector: {matchLabels: {"kubernetes.io/metadata.name": "envoy-gateway-system"}},
    podSelector: {matchLabels: {"gateway.envoyproxy.io/owning-gateway-name": "shop-admin", "gateway.envoyproxy.io/owning-gateway-namespace": "shop"}}},
   {podSelector: {matchLabels: {"app.kubernetes.io/name": "api"}}}];
# A selector with matchExpressions counts as selecting Keycloak: the guard does not evaluate it.
def selects($labels): (has("matchExpressions")) or ((.matchLabels // {}) | to_entries | all(. as $e | $labels[$e.key] == $e.value));

def keycloak_policy_problems($items):
  (named($items; "Deployment"; "keycloak")[0].spec.template.metadata.labels // {}) as $labels
  | (if [named($items; "NetworkPolicy"; "keycloak-ingress")[] | .spec.ingress] == [[{from: keycloak_sources, ports: [{protocol: "TCP", port: 8080}]}]]
     then empty else "NetworkPolicy keycloak-ingress must admit exactly the shop-admin Envoy and the api pods on TCP 8080" end),
    (of_kind($items; "NetworkPolicy")[] | select(.metadata.name != "keycloak-ingress" and ((.spec.ingress | list | length) > 0))
      | select(.spec.podSelector // {} | selects($labels))
      | "NetworkPolicy \(.metadata.name | show) also allows ingress to the Keycloak pods; only keycloak-ingress may");

def overlay_problems($gitops; $public):
  ($gitops.images | list) as $theirs | ($public.images | list) as $mine
  | (if $theirs == $mine then empty else
       (range([($theirs | length), ($mine | length)] | max) as $i | select($theirs[$i] != $mine[$i])
        | "the images differ from overlays/gitops: \(($mine[$i] // $theirs[$i]) | .name? | show)") end),
    (if $ARGS.named.public_commit == $ARGS.named.gitops_commit then empty else "source-commit differs from overlays/gitops" end),
    (if $ARGS.named.public_rollback == $ARGS.named.gitops_rollback then empty else "rollback-to differs from overlays/gitops" end);

.items as $items
| $server[0] as $server
| if $mode == "update" then snapshot($items; $server)
  elif any($items[]; (.kind | type) != "string" or (.metadata | type) != "object" or (.metadata.name | type) != "string") then "ERR public: a rendered object lacks a kind or metadata.name"
  else
    [ (duplicate_keys($items; $server)[] | "two objects share a kind, namespace and name: \(show)"),
      expected_problems($ARGS.named.expected[0]; snapshot($items; $server)),
      overlay_problems($ARGS.named.gitops[0].items[0]; $ARGS.named.public[0].items[0]),
      gateway_problems($items), route_problems($items), node_port_problems($items),
      applied_problems($items; $server), admin_proxy_problems($server),
      hostname_problems($items; $server), api_problems($items), word_problems($items; $server),
      keycloak_pod_problems($items), realm_problems($items; hostname($items); $ARGS.named.realm_duplicates != ""), keycloak_policy_problems($items)
    ] | unique | .[] | "ERR public: " + .
  end
