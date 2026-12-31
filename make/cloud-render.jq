# Checks the kustomize render of overlays/cloud-checked (the cloud overlay with the gitops digests, staged by make/cloud-guard.sh) as parsed JSON.
# Brief section "Cloud guard", amendments E1 to E42 and the clean-up's D1 to D3, K1 to K8.
# Input: the v1 List of make/yaml-lib.sh. Arguments, all slurped:
#   $shop      {api, web, keycloak} newName@digest values
#   $realm     the realm file as Keycloak reads it (E32, see make/cloud-env-lib.jq)
#   $expected  make/cloud-render.expected.json: every object but the EnvoyProxy, Deployments without image and env (D1, E22, E33)
#   $envoy     make/cloud-envoyproxy.expected.json, hand-maintained and never regenerated (K2)
# The expected file holds the exact content of the render. The rules here are the properties that must hold even after a reviewer regenerates it,
# and the checks of what it does not hold (env, digests, the realm). The committed kustomization has its own program, make/cloud-kustomization.jq.
# Prints "ERR <reason>" per violation. Attacker strings enter messages through show only; regexes are anchored with \A and \z
# (jq's $ matches before a final newline).
include "k8s-render-lib";
include "cloud-common-lib";
include "cloud-expected-lib";
include "cloud-env-lib";
include "cloud-secrets-lib";
include "cloud-gateway-lib";
include "cloud-net-lib";

# E1, E5, K1: the exact strings of the two Keycloak commands (base's start command, and the import command with --override false).
def start_command: [": \"${KC_DB_PASSWORD:?}\" \"${KC_HOSTNAME:?}\"; exec /opt/keycloak/bin/kc.sh start --optimized"];
def import_command: ["bash", "-c",
  ": \"${SHOP_AUTH_CLIENT_SECRET:?}\" \"${SHOP_PUBLIC_ORIGIN:?}\" \"${SHOP_SMTP_HOST:?}\"; unset username email firstName lastName; "
  + "exec /opt/keycloak/bin/kc.sh import --file /opt/keycloak/data/import/shop-realm.json --override false --optimized --spi-connections-jpa--quarkus--migration-strategy=update"];

def malformed($items):
  [$items[] | select((.apiVersion | type) != "string" or (.kind | type) != "string" or (.metadata | type) != "object" or (.metadata.name | type) != "string")];

# E3: the exact (apiVersion, kind) allow-list; the namespace of every object but the Namespace is shop.
def pairs: ["v1 Namespace", "apps/v1 Deployment", "v1 Service", "autoscaling/v2 HorizontalPodAutoscaler", "policy/v1 PodDisruptionBudget",
  "gateway.networking.k8s.io/v1 Gateway", "gateway.networking.k8s.io/v1 HTTPRoute", "gateway.envoyproxy.io/v1alpha1 HTTPRouteFilter",
  "gateway.envoyproxy.io/v1alpha1 BackendTrafficPolicy", "gateway.envoyproxy.io/v1alpha1 ClientTrafficPolicy", "gateway.envoyproxy.io/v1alpha1 EnvoyProxy",
  "networking.k8s.io/v1 NetworkPolicy", "external-secrets.io/v1 ExternalSecret", "external-secrets.io/v1 SecretStore", "cert-manager.io/v1 Certificate",
    "v1 ConfigMap"];
def kind_problems:
  .items[] | select("\(.apiVersion) \(.kind)" as $pair | pairs | index($pair) | not)
  | "kind not allowed in the cloud render (E3): \(.apiVersion | show) \(.kind | show) \(.metadata.name | show)";
def namespace_problems: .items[] | select(.kind != "Namespace" and .metadata.namespace != "shop") | "\(ident): metadata.namespace must be shop";

# D1, E22, E33, K8: every object of the render but the EnvoyProxy equals the committed expected file, Deployments without image and env, whatever its kind (a
# new kind or a duplicate is a difference).
def expected_problems:
  . as $c
  | (. | expected) as $have
  | ((($have | keys) + ($c.expected | keys) | unique)[] as $kind | select($have[$kind] != $c.expected[$kind])
     | "\($kind | show) objects differ from make/cloud-render.expected.json (E22): a base or overlay edit changed them; "
       + "review it, then make cloud-guard-expected-update");

def workload_problems:
  .items as $items
  | ($items[] | containers | (.id | show) as $id | .container
      | (select(has("args")) | "container \($id): args are not allowed (E22)"),
        (select(has("envFrom")) | "container \($id): envFrom is not allowed (E1, K7)")),
    (named($items; "Deployment"; "keycloak")[] | .spec.template.spec.initContainers | arr | .[] | select(.name == "import")
      | if .command == import_command then empty else "Keycloak import command must be exactly the pinned --override false command (E5)" end),
    (named($items; "Deployment"; "keycloak")[] | .spec.template.spec.containers | arr | .[] | select(.name == "keycloak")
      | if .command == ["bash", "-c"] + start_command then empty else "Keycloak start command differs from base's (E1)" end);

# Images (A34, A43): the three shop digests bound to their workloads, nothing else; no :dev, no imagePullPolicy Never.
def image_problems:
  . as $c
  | $c.shop as $shop
  | {"Deployment api": $shop.api, "Deployment web": $shop.web, "Deployment keycloak": $shop.keycloak} as $wanted
  | ($c.items[] | (stray_problems, nonscalar_problems)),
    ([$c.items[] | (key_refs, text_refs) | select(.value | type == "string")]) as $refs
    | ($refs[] | "\(.kind) \(.workload)" as $w | .value as $image
        | (if ($wanted | has($w)) and $wanted[$w] == $image and ($image | digest_pinned) then empty
           else "image \($image | show) is not the overlay's digest for \($w | show) (container \(.container | show))" end)),
      (("api", "web", "keycloak") as $n | select($refs | any(.value == $shop[$n]) | not) | "the \($n) digest does not appear in the render"),
      (select($shop | .api == null or .web == null or .keycloak == null) | "the shop digests are missing");

# Words anywhere (T8, E2): every key and string of every object; the base's loadtest route strings are the only exceptions. The ${ and $( of the two pinned
# Keycloak commands are the only expansion text (K1).
def words: "seed|fake|mailpit|localhost|127\\.0\\.0\\.1|::1|loadtest|nodeport|hostnetwork|hostpid|hostipc|hostpath|hostport|placeholder"
  + "|shop_test_|keycloak-test-users|keycloak-users";
def word_problems:
  .items[] | ident as $id | [every_text | select(IN("/api/loadtest", "Shop-Loadtest-Token") | not)] | unique[]
  | (select(test(words; "i")) |
    "forbidden word \(ascii_downcase | [scan(words)] | first | if type == "array" then first else . end | show) in \($id): \(. | brief | show)"),
    (select(test("spring[._-]?profiles|spring[._-]?config|spring[._-]?application[._-]?json"; "i")) |
      "profile or config injection text in \($id) (E2): \(. | brief | show)"),
    (select(test("\\$\\{|\\$\\(") and (. as $s | [import_command[2], start_command[0]] | index($s) | not)) |
      "\($id): variable expansion text not allowed (E1): \(. | brief | show)");

# Privilege (E18): structural rules on every pod of every Deployment.
def privilege_problems:
  (.items[] | select(.kind == "Deployment") | .metadata.name as $d | (pod_spec | .securityContext | obj) as $pod
   | if $pod.runAsNonRoot != true or ($pod.runAsUser // 1) == 0
     then "Deployment \($d | show): the pod needs runAsNonRoot: true and a non-zero runAsUser (E18)" else empty end),
  (.items[] | containers | (.id | show) as $id | .container | (.securityContext | obj) as $sc
   | if $sc.allowPrivilegeEscalation != false or $sc.readOnlyRootFilesystem != true or ($sc.privileged // false) != false
        or ($sc | has("capabilities") and (.capabilities | obj | has("add"))) or (($sc.capabilities | obj | .drop) != ["ALL"])
        or ($sc | has("runAsNonRoot") and .runAsNonRoot != true) or (($sc.runAsUser // 1) == 0)
     then "container \($id): securityContext must drop ALL, add nothing, forbid privilege escalation, "
          + "keep a read-only root and never run as root or privileged (E18)"
     else empty end);

# K6: exactly one Namespace, shop, with the six pod-security labels at restricted/v1.36 and the policy.sigstore.dev/include label.
def namespace_label_problems:
  of_kind(.items; "Namespace") as $namespaces
  | (if ($namespaces | length) != 1 or $namespaces[0].metadata.name != "shop" then "exactly one Namespace named shop is required (K6)" else empty end),
    ($namespaces[] | (.metadata.name | show) as $name | (.metadata.labels | obj) as $labels
      | (if $labels["policy.sigstore.dev/include"] != "true" then "Namespace \($name) lacks the label policy.sigstore.dev/include: \"true\"" else empty end),
        (if (["enforce", "audit", "warn"]
             | all(. as $m | $labels["pod-security.kubernetes.io/\($m)"] == "restricted" and $labels["pod-security.kubernetes.io/\($m)-version"] == "v1.36"))
         then empty else "Namespace \($name) must keep the six pod-security labels at restricted/v1.36" end));

{items: .items, shop: $shop[0], realm: $realm[0], expected: $expected[0], envoy: $envoy[0]}
| if (malformed(.items) | length) > 0 then
  ["a rendered object lacks a string apiVersion, kind or metadata.name: \(malformed(.items)[0] | tojson | brief | show)"]
  else [kind_problems, namespace_problems, expected_problems, workload_problems, image_problems, word_problems, privilege_problems,
    env_problems, realm_problems, host_problems, es_problems, store_problems, secret_problems,
    gateway_problems, route_problems, envoy_problems, service_problems, namespace_label_problems, np_problems] end
| unique | .[] | "ERR " + .
