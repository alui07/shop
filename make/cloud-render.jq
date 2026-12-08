# Checks the kustomize render of overlays/cloud-checked (the cloud overlay with the gitops digests, staged by make/cloud-guard.sh) as parsed JSON, against allow-lists (brief section "Cloud guard", amendments E1 to E11, E18, T8).
# Input: the v1 List of gitops-yaml-tools.sh. Arguments: $base (slurped: the List of the base's own render), $shop ({api, web, keycloak} newName@digest values),
# $realm (the realm file as Keycloak reads it, E32: see realm_problems), $envoy (the expected EnvoyProxy, make/cloud-envoyproxy.expected.json),
# $expected (make/cloud-render.expected.json, E22), $kustomization (the parsed committed cloud kustomization); all slurped. $only (true when the cloud overlay did not render: only the kustomization rules run).
# Prints "ERR <reason>" per violation. Attacker strings enter messages through show only; regexes are anchored with \A and \z (jq's $ matches before a final newline).
include "k8s-render-lib";
include "cloud-expected-lib";
def obj: if type == "object" then . else {} end;
def arr: if type == "array" then . else [] end;
def set_key: "\(.kind)/\(.metadata.name)";
def host_re: "[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+";
def tls_secret: "shop-tls";

# E1, E5: the exact strings of the two Keycloak commands (base's start command, and the import command with --override false) and the JVM flag shape.
def start_command: [": \"${KC_DB_PASSWORD:?}\" \"${KC_HOSTNAME:?}\"; exec /opt/keycloak/bin/kc.sh start --optimized"];
def import_command: ["bash", "-c", ": \"${SHOP_AUTH_CLIENT_SECRET:?}\" \"${SHOP_PUBLIC_ORIGIN:?}\" \"${SHOP_SMTP_HOST:?}\"; unset username email firstName lastName; exec /opt/keycloak/bin/kc.sh import --file /opt/keycloak/data/import/shop-realm.json --override false --optimized"];
def jvm_flags: "\\A-XX:[A-Za-z0-9=+.:-]+( -XX:[A-Za-z0-9=+.:-]+)*\\z";

# env rules per container, the whole allow-list (E1): {v: exact value} | {re: anchored regex} | {secret: [Secret name, key]}; a name not here fails.
def mail_secret($key): {secret: ["shop-mail", $key]};
def db_url($db): {re: "\\Ajdbc:postgresql://\(host_re):5432/\($db)\\?sslmode=verify-full&sslrootcert=/etc/shop/db-ca/ca\\.crt\\z"};
def https_origin: {re: "\\Ahttps://\(host_re)\\z"};
def realm_rules: {SHOP_SSL_REQUIRED: {v: "all"}, SHOP_SMTP_HOST: {re: "\\A\(host_re)\\z"}, SHOP_SMTP_PORT: {re: "\\A[0-9]{2,5}\\z"}, SHOP_SMTP_FROM: {re: "\\A[a-z0-9.-]+@\(host_re)\\z"},
  SHOP_SMTP_AUTH: {v: "true"}, SHOP_SMTP_STARTTLS: {v: "true"}, SHOP_SMTP_USER: mail_secret("SMTP_USERNAME"), SHOP_SMTP_PASSWORD: mail_secret("SMTP_PASSWORD")};
def secret($name; $key): {secret: [$name, $key]};
def jvm: {re: jvm_flags};
def cache_local: {v: "local"};
def env_rules: {
  "api/api": {SPRING_DATASOURCE_URL: db_url("shop"), SPRING_DATASOURCE_USERNAME: secret("shop-db-app"; "username"), SPRING_DATASOURCE_PASSWORD: secret("shop-db-app"; "password"),
    SPRING_DATA_REDIS_HOST: {re: "\\A\(host_re)\\z"}, SPRING_DATA_REDIS_SSL_ENABLED: {v: "true"}, SPRING_DATA_REDIS_PASSWORD: secret("valkey-auth"; "VALKEY_PASSWORD"),
    SPRING_MAIL_HOST: {re: "\\A\(host_re)\\z"}, SPRING_MAIL_PORT: {re: "\\A[0-9]{2,5}\\z"}, SPRING_MAIL_USERNAME: mail_secret("SMTP_USERNAME"), SPRING_MAIL_PASSWORD: mail_secret("SMTP_PASSWORD"),
    SPRING_MAIL_PROPERTIES_MAIL_SMTP_AUTH: {v: "true"}, SPRING_MAIL_PROPERTIES_MAIL_SMTP_STARTTLS_ENABLE: {v: "true"}, SPRING_MAIL_PROPERTIES_MAIL_SMTP_STARTTLS_REQUIRED: {v: "true"},
    SHOP_MAIL_FROM: {re: "\\A[a-z0-9.-]+@\(host_re)\\z"}, SHOP_PUBLIC_ORIGIN: https_origin, SHOP_AUTH_ISSUER: {re: "\\Ahttps://\(host_re)/realms/shop\\z"}, SHOP_AUTH_CLIENT_ID: {v: "shop-api"},
    SHOP_AUTH_CLIENT_SECRET: secret("shop-auth"; "SHOP_AUTH_CLIENT_SECRET"), SHOP_PAYMENT_WEBHOOK_SECRET: secret("shop-payment"; "SHOP_PAYMENT_WEBHOOK_SECRET"),
    SHOP_AUTH_INTERNAL_REALM_URL: {v: "http://keycloak:8080/realms/shop"}, SHOP_PAYMENT_PROVIDER: {v: "real"},
    SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES: {re: "\\A[0-9.]+/[0-9]{1,2}\\z"}, JAVA_TOOL_OPTIONS: jvm},
  "keycloak/import": ({BASH_ENV: {v: ""}, KC_DB_URL: db_url("keycloak"), KC_DB_USERNAME: secret("keycloak-db-app"; "username"), KC_DB_PASSWORD: secret("keycloak-db-app"; "password"), KC_CACHE: cache_local,
    SHOP_AUTH_CLIENT_SECRET: secret("shop-auth"; "SHOP_AUTH_CLIENT_SECRET"), JAVA_OPTS_KC_HEAP: jvm, SHOP_PUBLIC_ORIGIN: https_origin, SHOP_ACCESS_TOKEN_LIFESPAN: {re: "\\A[0-9]+\\z"}} + realm_rules),
  "keycloak/keycloak": {KC_DB_URL: db_url("keycloak"), KC_DB_USERNAME: secret("keycloak-db-app"; "username"), KC_DB_PASSWORD: secret("keycloak-db-app"; "password"), KC_HTTP_ENABLED: {v: "true"}, KC_CACHE: cache_local,
    JAVA_OPTS_KC_HEAP: jvm, KC_HOSTNAME: https_origin, KC_PROXY_HEADERS: {v: "xforwarded"}, KC_PROXY_TRUSTED_ADDRESSES: {re: "\\A[0-9.]+/[0-9]{1,2}\\z"}},
  "web/web": {}};

def parse_cidr: if type == "string" then ([capture("\\A(?<a>[0-9]{1,3})\\.(?<b>[0-9]{1,3})\\.(?<c>[0-9]{1,3})\\.(?<d>[0-9]{1,3})/(?<p>[0-9]{1,2})\\z") | map_values(tonumber)] | first) else null end
  | if . == null or .a > 255 or .b > 255 or .c > 255 or .d > 255 or .p > 32 then null
    else {start: (.a * 16777216 + .b * 65536 + .c * 256 + .d), size: pow(2; 32 - .p), prefix: .p} end;
def canonical: (.start % .size) == 0;
def overlaps($other): .start < ($other.start + $other.size) and $other.start < (.start + .size);
def inside($outer): .start >= $outer.start and (.start + .size) <= ($outer.start + $outer.size);
def private_ranges: ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"] | map(parse_cidr);

# Deployments' containers with an id such as api/import, for the deployments the guard knows.
def containers: select(.kind == "Deployment") | .metadata.name as $d | (.spec | obj | .template | obj | .spec | obj) as $pod
  | (($pod.initContainers | arr), ($pod.containers | arr)) | .[] | select(type == "object") | {id: "\($d)/\(.name)", container: .};

. as $render
| ($shop[0]) as $shop | ($realm[0]) as $realm | ($kustomization[0]) as $kustomization | ($expected[0]) as $expected
| ($render.items) as $items
| ($base[0].items) as $base_items
| def malformed: [$items[] | select((.apiVersion | type) != "string" or (.kind | type) != "string" or (.metadata | type) != "object" or (.metadata.name | type) != "string")];
  def named($kind; $name): [$items[] | select(.kind == $kind and .metadata.name == $name)];
  def base_named($kind; $name): [$base_items[] | select(.kind == $kind and .metadata.name == $name)];
  def deployment_env($dep; $container; $name): first(named("Deployment"; $dep)[] | containers | select(.id == "\($dep)/\($container)") | .container.env | arr | .[] | select(.name == $name) | .value) // null;
  def host_capture($re): if type == "string" then ([capture($re)] | if length == 1 then .[0].h else null end) else null end;
  def origin_host: deployment_env("api"; "api"; "SHOP_PUBLIC_ORIGIN") | host_capture("\\Ahttps://(?<h>\(host_re))\\z");
  def issuer_host: deployment_env("api"; "api"; "SHOP_AUTH_ISSUER") | host_capture("\\Ahttps://(?<h>\(host_re))/realms/shop\\z");
  def kc_range: deployment_env("keycloak"; "keycloak"; "KC_PROXY_TRUSTED_ADDRESSES");
  def external_secrets: [$items[] | select(.kind == "ExternalSecret")];
  def target_of: (.spec | obj | .target | obj | .name);

  # Shape, E3: every object has string apiVersion, kind, metadata.name, a namespace of shop (Namespace excepted), and its (apiVersion, kind) is on the exact list.
  def pairs: ["v1 Namespace", "apps/v1 Deployment", "v1 Service", "autoscaling/v2 HorizontalPodAutoscaler", "policy/v1 PodDisruptionBudget", "gateway.networking.k8s.io/v1 Gateway", "gateway.networking.k8s.io/v1 HTTPRoute",
    "gateway.envoyproxy.io/v1alpha1 HTTPRouteFilter", "gateway.envoyproxy.io/v1alpha1 BackendTrafficPolicy", "gateway.envoyproxy.io/v1alpha1 ClientTrafficPolicy", "gateway.envoyproxy.io/v1alpha1 EnvoyProxy", "networking.k8s.io/v1 NetworkPolicy",
    "external-secrets.io/v1 ExternalSecret", "external-secrets.io/v1 SecretStore", "cert-manager.io/v1 Certificate", "v1 ConfigMap"];
  def kind_problems: $items[] | select("\(.apiVersion) \(.kind)" as $pair | pairs | index($pair) | not) | "kind not allowed in the cloud render (E3): \(.apiVersion | show) \(.kind | show) \(.metadata.name | show)";
  def namespace_problems: $items[] | select(.kind != "Namespace" and .metadata.namespace != "shop") | "\(ident): metadata.namespace must be shop";

  # E3: the objects are base's, minus the managed-service replacements, plus the cloud additions; each object base keeps unchanged equals base's.
  def deleted: ["Cluster/shop-db", "Cluster/keycloak-db", "Deployment/valkey", "Service/valkey", "NetworkPolicy/api-to-db", "NetworkPolicy/db-ingress", "NetworkPolicy/db-egress", "NetworkPolicy/api-to-valkey", "NetworkPolicy/valkey-ingress",
    "NetworkPolicy/keycloak-to-db", "NetworkPolicy/keycloak-db-ingress", "NetworkPolicy/keycloak-db-egress"];
  def added: ["ExternalSecret/shop-db-app", "ExternalSecret/keycloak-db-app", "ExternalSecret/valkey-auth", "ExternalSecret/shop-auth", "ExternalSecret/shop-payment", "ExternalSecret/shop-mail", "SecretStore/cloud", "Certificate/shop-tls",
    "ConfigMap/db-ca", "EnvoyProxy/shop-proxy", "NetworkPolicy/api-egress", "NetworkPolicy/keycloak-egress"];
  def modified: ["Namespace/shop", "Deployment/api", "Deployment/keycloak", "Deployment/web", "Gateway/shop", "HTTPRoute/shop", "HTTPRoute/keycloak"];
  def object_set_problems:
    ([$items[] | set_key] | group_by(.) | map(select(length > 1) | .[0])[] | "object produced twice: \(. | show)"),
    ([$items[] | set_key] as $have | ($base_items | map(set_key)) as $kept_base | ($kept_base - deleted + added) as $want
      | (($have - $want)[] | "object not allowed in the cloud render (E3): \(. | show)"),
        (($want - $have)[] | "object missing from the cloud render (E3): \(. | show)"),
        (($have - ($have - deleted))[] | "object must be deleted (managed service replaces it): \(. | show)")),
    ($items[] | select(set_key as $k | ($base_items | map(set_key) | index($k)) != null and (deleted | index($k) | not) and (modified | index($k) | not))
      | . as $o | select(([$base_items[] | select(set_key == ($o | set_key))] | first) != $o) | "\(ident): differs from base's render, which the cloud overlay must keep");

  # E1, E22, E33: every object of the render equals the committed expected file, except the objects other rules check by value and the Deployments' image and env; no container has args; env is an exact allow-list per container.
  def expected_problems:
    ($render | expected) as $have
    | ((($have | keys) + ($expected | keys) | unique)[] as $part | select($have[$part] != $expected[$part])
       | "\($part) differ from make/cloud-render.expected.json (E22): a base or overlay edit changed them; review it, then make cloud-guard-expected-update");
  def workload_problems:
    ($items[] | select(.kind == "Deployment") | .metadata.name as $d | (.spec | obj | .template | obj | .spec | obj) as $pod
      | (($pod.initContainers | arr), ($pod.containers | arr)) | .[] | obj | select(has("args")) | "container \($d | show)/\(.name | show): args are not allowed (E22)"),
    (named("Deployment"; "keycloak")[] | .spec.template.spec.initContainers | arr | .[] | select(.name == "import") | if .command == import_command then empty else "Keycloak import command must be exactly the pinned --override false command (E5)" end),
    (named("Deployment"; "keycloak")[] | .spec.template.spec.containers | arr | .[] | select(.name == "keycloak") | if .command == ["bash", "-c"] + start_command then empty else "Keycloak start command differs from base's (E1)" end);

  def entry_problem($id; $rule):
    (.name | show) as $name
    | if $rule.v != null then (if keys == ["name", "value"] and .value == $rule.v then empty else "env \($id) \($name): value must be exactly \($rule.v | show) (and a plain value)" end)
      elif $rule.re != null then (if keys == ["name", "value"] and (.value | type) == "string" and (.value | test($rule.re)) then empty else "env \($id) \($name): value \(.value | brief | show) does not match the allowed shape" end)
      else (if keys == ["name", "valueFrom"] and (.valueFrom | obj | keys) == ["secretKeyRef"] and .valueFrom.secretKeyRef == {name: $rule.secret[0], key: $rule.secret[1]} then empty else "env \($id) \($name): must be secretKeyRef \($rule.secret[0])/\($rule.secret[1]) with no optional (E8)" end) end;
  def realm_names_allowed: (realm_rules | keys) + ["SHOP_PUBLIC_ORIGIN", "SHOP_AUTH_CLIENT_SECRET", "SHOP_ACCESS_TOKEN_LIFESPAN", "username", "email", "firstName", "lastName"];
  def env_problems:
    ($realm.placeholders | map(split(":")[0] | select(startswith("SHOP_")))) as $realm_names
    | ($items[] | containers) as $c
    | ([$c.container.env | arr | .[] | select(type == "object")]) as $env
    | (env_rules[$c.id] // {}) as $rules
    | ($c.id | show) as $id
    # Env names: unique per container and exactly the rule names (E1); a payment-provider spelling other than SHOP_PAYMENT_PROVIDER fails.
    | ($env | map(.name) | group_by(.) | map(select(length > 1) | .[0]) | .[] | "env \($id): duplicate name \(. | show) (the kubelet keeps the last)"),
      (($env | map(.name)) as $names | ($rules | keys) as $want | (($names - $want)[] | "env \($id): name not on the allow-list (E1): \(. | show)"), (($want - $names)[] | "env \($id): missing env \(. | show)")),
      ($env[] | select(.name | type == "string" and (ascii_downcase | gsub("[._-]"; "") == "shoppaymentprovider") and . != "SHOP_PAYMENT_PROVIDER") | "env \($id): payment provider spelled \(.name | show)"),
      ($env[] | select(.name | type == "string") | (.name | ascii_downcase | gsub("[._-]"; "")) as $n | select($n | test("\\A(springprofiles|springconfig|springapplicationjson)")) | "env \($id): profile or config injection name \(.name | show) (D89)"),
      ($env[] | .name as $n | select($n | type == "string" and $rules[$n] != null) | entry_problem($id; $rules[$n])),
      (if $c.id == "keycloak/keycloak" then ($realm_names[] as $n | select($env | any(.name == $n)) | "env \($id): realm variable \($n | show) belongs on the import container only (E10)") else empty end),
      (if $c.id == "keycloak/import" then (realm_names_allowed[] | select(startswith("SHOP_")) as $n | select($env | any(.name == $n) | not) | "env \($id): realm placeholder \($n | show) must be set on the import container, or the image ENV supplies it (E36)") else empty end);
  # E10, E23, E32: Keycloak substitutes ${NAME:default} in the raw realm bytes before it parses them. The tools therefore resolve the placeholders of the raw text with the import container's env and parse the result
  # (make/gitops-yaml-tools.sh, read_realm): $realm is {exact: the guarded fields as the file reads, placeholders: every ${...} body of the raw text, escape: the raw text holds a \u escape, duplicates: key paths that
  # occur twice after the substitution, resolved: {sslRequired, smtpServer, users, credentials}}.
  def smtp_expected: {host: "${SHOP_SMTP_HOST}", port: "${SHOP_SMTP_PORT:587}", from: "${SHOP_SMTP_FROM:no-reply@shop.test}", fromDisplayName: "Shop", auth: "${SHOP_SMTP_AUTH:true}", user: "${SHOP_SMTP_USER:}", password: "${SHOP_SMTP_PASSWORD:}", ssl: "false", starttls: "${SHOP_SMTP_STARTTLS:true}"};
  def smtp_resolved_problems($smtp):
    ($smtp | obj) as $s
    | (if ($s | keys) != ["auth", "from", "fromDisplayName", "host", "password", "port", "ssl", "starttls", "user"] then "the resolved realm smtpServer must hold exactly the nine contract fields (E32)" else empty end),
      (if ($s.host | type) == "string" and ($s.host | test("\\A\(host_re)\\z")) then empty else "the resolved realm smtpServer host must be a host name (E32)" end),
      (if ($s.port | type) == "string" and ($s.port | test("\\A[0-9]{2,5}\\z")) then empty else "the resolved realm smtpServer port must be a number (E32)" end),
      (if ($s.from | type) == "string" and ($s.from | test("\\A[a-z0-9.-]+@\(host_re)\\z")) then empty else "the resolved realm smtpServer from must be an address (E32)" end),
      (if $s.auth == "true" and $s.starttls == "true" and $s.ssl == "false" then empty else "the resolved realm smtpServer must have auth true, starttls true and ssl false (E32)" end);
  def realm_problems:
    (if $realm.escape then "the realm file holds a \\u escape: Keycloak substitutes placeholders before it decodes escapes (E32)" else empty end),
    ($realm.duplicates[] | "the realm file holds a duplicate key once placeholders are substituted (E32): \(. | show)"),
    (if $realm.exact.sslRequired == "${SHOP_SSL_REQUIRED:all}" then empty else "the realm's sslRequired must be exactly \"${SHOP_SSL_REQUIRED:all}\" (E23)" end),
    (if $realm.exact.smtpServer == smtp_expected then empty else "the realm's smtpServer must be exactly the placeholder fields of the contract (E23)" end),
    ($realm.placeholders[] | select(test("\\A[A-Za-z0-9_]+(:[^${}\\\\]*)?\\z") | not) | "the realm file has a placeholder of a form the guard does not model (E32): \(. | brief | show)"),
    ($realm.placeholders[] | split(":")[0] | select(. as $n | realm_names_allowed | index($n) | not) | "the realm file has a placeholder the guard has no rule for (E23): \(. | show)"),
    (if $realm.resolved.sslRequired == "all" then empty else "the resolved realm sslRequired must be \"all\" (E32): \($realm.resolved.sslRequired | tojson | brief | show)" end),
    smtp_resolved_problems($realm.resolved.smtpServer),
    (if $realm.resolved.users then "the realm file has a users key: test users live only in the local overlay (E32)" else empty end),
    (if $realm.resolved.credentials then "the realm file holds a credentials key (E32)" else empty end),
    (if deployment_env("keycloak"; "import"; "SHOP_PUBLIC_ORIGIN") == deployment_env("api"; "api"; "SHOP_PUBLIC_ORIGIN") then empty else "the import's SHOP_PUBLIC_ORIGIN must equal the api's (E10)" end);

  # Hosts and ranges (R4, R67): shop and identity hosts differ, KC_HOSTNAME is the issuer's host, the trusted range is a canonical private pod range that Tomcat's internal-proxies repeats exactly.
  def host_problems:
    (if origin_host == null or issuer_host == null then "SHOP_PUBLIC_ORIGIN and SHOP_AUTH_ISSUER must be https URLs of hosts (a dotted name, no port)" elif origin_host == issuer_host then "shop and identity hosts must differ (R4)" else empty end),
    (if (deployment_env("keycloak"; "keycloak"; "KC_HOSTNAME") | host_capture("\\Ahttps://(?<h>\(host_re))\\z")) == issuer_host and issuer_host != null then empty else "KC_HOSTNAME must be https:// plus the issuer's host (R4)" end),
    (kc_range as $range | ($range | parse_cidr) as $cidr
      | if $cidr == null then "KC_PROXY_TRUSTED_ADDRESSES must be an IPv4 CIDR (R67)"
        elif ($cidr | canonical | not) then "KC_PROXY_TRUSTED_ADDRESSES is not a canonical CIDR (R67)"
        elif $cidr.prefix < 12 then "KC_PROXY_TRUSTED_ADDRESSES must be /12 or longer, the cluster's real pod range (E26): \($range | show)"
        elif $range == "10.244.0.0/16" or (private_ranges | any(. as $p | $cidr | inside($p)) | not) then "KC_PROXY_TRUSTED_ADDRESSES must be a private pod range other than kind's 10.244.0.0/16 (R67): \($range | show)"
        elif deployment_env("api"; "api"; "SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES") != $range then "SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES must equal KC_PROXY_TRUSTED_ADDRESSES (A27, R67)"
        else empty end);

  # Secrets (E7, E8, T8): no Secret; ExternalSecret and SecretStore have closed shapes; every secret reference is produced by exactly one ExternalSecret.
  def es_problems:
    external_secrets[] | (.metadata.name | show) as $name | (.spec | obj) as $spec
    | (if (keys - ["apiVersion", "kind", "metadata", "spec"]) != [] then "ExternalSecret \($name): unexpected top-level key" else empty end),
      (if (.metadata | keys) - ["name", "namespace"] != [] then "ExternalSecret \($name): metadata holds more than name and namespace" else empty end),
      (if ($spec | keys) != ["data", "refreshInterval", "secretStoreRef", "target"] then "ExternalSecret \($name): spec keys must be exactly data, refreshInterval, secretStoreRef, target (no dataFrom, sourceRef, template or generatorRef)" else empty end),
      (if $spec.refreshInterval != "1h" then "ExternalSecret \($name): refreshInterval must be 1h" else empty end),
      (if $spec.secretStoreRef != {kind: "SecretStore", name: "cloud"} then "ExternalSecret \($name): secretStoreRef must be exactly {kind: SecretStore, name: cloud} (E7)" else empty end),
      (if $spec.target != {name: .metadata.name, creationPolicy: "Owner"} then "ExternalSecret \($name): target must be exactly {name: <metadata.name>, creationPolicy: Owner}" else empty end),
      (if ($spec.data | type) != "array" or ($spec.data | length) == 0 then "ExternalSecret \($name): data must be a non-empty list" else
         ($spec.data[] | if (type == "object" and (keys == ["remoteRef", "secretKey"]) and (.secretKey | type) == "string" and (.remoteRef | obj | keys) == ["key"] and (.remoteRef.key | type) == "string"
                and (.remoteRef.key | test("\\Ashop/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*\\z")) and (.remoteRef.key | test("(\\A|/)\\.\\.?(/|\\z)") | not)) then empty
            else "ExternalSecret \($name): every data entry must be exactly {secretKey, remoteRef: {key: shop/...}} (E7): \(. | tojson | brief | show)" end),
         (($spec.data | map(.secretKey?) | group_by(.) | map(select(length > 1) | .[0]))[] | "ExternalSecret \($name): secretKey \(. | show) twice") end);
  def store_problems:
    (if (named("SecretStore"; "cloud") | length) != 1 then "exactly one SecretStore named cloud is required (E7)" else empty end),
    ($items[] | select(.kind == "SecretStore") | (.spec | obj) as $spec
      | (if ($spec | keys) != ["provider"] or ($spec.provider | obj | keys | length) != 1 or ($spec.provider | keys[0] | IN("aws", "gcp", "azurekv", "vault") | not) then "SecretStore: spec must be exactly one provider of aws, gcp, azurekv or vault, nothing else" else empty end),
        (if (.metadata | keys) - ["name", "namespace"] != [] then "SecretStore: metadata holds more than name and namespace" else empty end),
        ([$spec | .. | objects | keys[] | select(test("secret"; "i"))][] | "SecretStore: key \(. | show) references a Secret (the store authenticates with the workload identity)"));
  def secret_problems:
    ($items[] | select(.kind == "Secret") | "the render holds a Secret: \(ident)"),
    (external_secrets | map(target_of) | group_by(.) | map(select(length > 1) | .[0])[] | "two ExternalSecrets produce the Secret \(. | show)"),
    (external_secrets | map({key: (target_of | tostring), value: [.spec.data | arr | .[] | .secretKey?]}) | from_entries) as $produced
    | ($items[] | select(.kind | IN("ExternalSecret", "SecretStore", "Certificate") | not) | . as $o
        | (.. | objects | select(has("secretKeyRef")) | .secretKeyRef) as $ref
        | if ($ref | type) != "object" or ($ref | keys) != ["key", "name"] then "\($o | ident): secretKeyRef must be exactly {name, key} (no optional): \($ref | tojson | brief | show)"
          elif $produced[$ref.name] == null then "\($o | ident): secretKeyRef names \($ref.name | show), which no ExternalSecret produces (E8)"
          elif ($produced[$ref.name] | index($ref.key)) == null then "\($o | ident): secretKeyRef key \($ref.key | show) is not a data key of ExternalSecret \($ref.name | show) (E8)" else empty end),
    ($items[] | select(.kind | IN("ExternalSecret", "SecretStore", "Certificate") | not) | . as $o | [.. | objects | keys[] | select(test("secret"; "i") and . != "secretKeyRef")][] | "\($o | ident): secret reference the guard does not model: \(. | show)");

  # Images (A34, A43): the three shop digests bound to their workloads, nothing else; no :dev, no imagePullPolicy Never.
  def wanted: {"Deployment api": $shop.api, "Deployment web": $shop.web, "Deployment keycloak": $shop.keycloak};
  def image_problems:
    ($items[] | (stray_problems, nonscalar_problems)),
    ([$items[] | (key_refs, text_refs) | select(.value | type == "string")]) as $refs
    | ($refs[] | "\(.kind) \(.workload)" as $w | .value as $image | (if (wanted | has($w)) and wanted[$w] == $image and ($image | digest_pinned) then empty else "image \($image | show) is not the overlay's digest for \($w | show) (container \(.container | show))" end)),
      (("api", "web", "keycloak") as $n | select($refs | any(.value == $shop[$n]) | not) | "the \($n) digest does not appear in the render"),
      (select($shop | .api == null or .web == null or .keycloak == null) | "the shop digests are missing");

  # Words anywhere (T8, E2): every key and string of every object; the base's loadtest route strings are the only exceptions.
  def words: "seed|fake|mailpit|localhost|127\\.0\\.0\\.1|::1|loadtest|nodeport|hostnetwork|hostpid|hostipc|hostpath|hostport|placeholder|shop_test_|keycloak-test-users|keycloak-users";
  def word_problems: $items[] | ident as $id | [every_text | select(IN("/api/loadtest", "Shop-Loadtest-Token") | not)] | unique[]
    | (select(test(words; "i")) | "forbidden word \(ascii_downcase | [scan(words)] | first | if type == "array" then first else . end | show) in \($id): \(. | brief | show)"),
      (select(test("spring[._-]?profiles|spring[._-]?config|spring[._-]?application[._-]?json"; "i")) | "profile or config injection text in \($id) (E2): \(. | brief | show)"),
      (select(test("\\$\\{|\\$\\(") and (. as $s | [import_command[2], start_command[0]] | index($s) | not)) | "\($id): variable expansion text not allowed (E1): \(. | brief | show)");

  # Privilege (E18): structural rules on every pod of every Deployment.
  def privilege_problems:
    $items[] | select(.kind == "Deployment") | .metadata.name as $d | (.spec | obj | .template | obj | .spec | obj) as $pod
    | (if ($pod.securityContext | obj | .runAsNonRoot) != true or (($pod.securityContext | obj | .runAsUser) // 1) == 0 then "Deployment \($d | show): the pod needs runAsNonRoot: true and a non-zero runAsUser (E18)" else empty end),
      ((($pod.initContainers | arr), ($pod.containers | arr)) | .[] | obj | (.securityContext | obj) as $sc
      | (if $sc.allowPrivilegeEscalation != false or $sc.readOnlyRootFilesystem != true or ($sc.privileged // false) != false or ($sc | has("capabilities") and (.capabilities | obj | has("add"))) or (($sc.capabilities | obj | .drop) != ["ALL"])
            or ($sc | has("runAsNonRoot") and .runAsNonRoot != true) or (($sc.runAsUser // 1) == 0)
         then "container \($d | show)/\(.name | show): securityContext must drop ALL, add nothing, forbid privilege escalation, keep a read-only root and never run as root or privileged (E18)" else empty end));

  # Gateway, TLS, HSTS (D88, E17): two HTTPS listeners on 443 for the two hosts, one Certificate for both, HSTS on every rule with backends, routes bound to their listener.
  def listener($host; $name): {name: $name, protocol: "HTTPS", port: 443, hostname: $host, tls: {mode: "Terminate", certificateRefs: [{kind: "Secret", name: tls_secret}]}, allowedRoutes: {namespaces: {from: "Same"}}};
  def hsts_filter: {type: "ResponseHeaderModifier", responseHeaderModifier: {set: [{name: "Strict-Transport-Security", value: "max-age=31536000; includeSubDomains"}]}};
  def gateway_problems:
    named("Gateway"; "shop")[0] as $gw | named("Certificate"; "shop-tls")[0] as $cert | base_named("Gateway"; "shop")[0] as $base_gw
    | (if $gw == null or $base_gw == null then empty else
        (if ($gw | del(.spec.listeners, .spec.infrastructure)) != ($base_gw | del(.spec.listeners, .spec.infrastructure)) then "Gateway shop differs from base beyond listeners and infrastructure" else empty end),
        (if $gw.spec.listeners != [listener(origin_host; "https"), listener(issuer_host; "idp")] then "Gateway shop listeners must be exactly an https listener for the shop host and an idp listener for the identity host: HTTPS, 443, Terminate, certificate shop-tls, routes from Same (D88)" else empty end),
        (if $gw.spec.infrastructure != {parametersRef: {group: "gateway.envoyproxy.io", kind: "EnvoyProxy", name: "shop-proxy"}} then "Gateway shop infrastructure must reference the EnvoyProxy shop-proxy (A27)" else empty end),
        (if $cert == null then empty
         elif ($cert | del(.metadata.namespace)) != {apiVersion: "cert-manager.io/v1", kind: "Certificate", metadata: {name: "shop-tls"}, spec: {secretName: tls_secret, dnsNames: [origin_host, issuer_host], issuerRef: {kind: "ClusterIssuer", name: "cloud"}}}
         then "Certificate shop-tls must name exactly both hosts, secretName shop-tls and issuerRef ClusterIssuer/cloud (D88)" else empty end) end);
  def route_problems:
    ("shop", "keycloak") as $r | (if $r == "shop" then origin_host else issuer_host end) as $host | (if $r == "shop" then "https" else "idp" end) as $section
    | named("HTTPRoute"; $r)[0] as $route | base_named("HTTPRoute"; $r)[0] as $base_route
    | (if $route == null or $base_route == null then empty else
        (if $route.spec.hostnames != [$host] or $route.spec.parentRefs != [{name: "shop", sectionName: $section}] then "HTTPRoute \($r): hostnames and parentRefs must be [the host] and the listener \($section) (D88)" else empty end),
        ($route.spec.rules | arr | .[] | select(has("backendRefs")) | [.filters | arr | .[] | select(type == "object" and .type == "ResponseHeaderModifier")] as $h
          | if $h == [hsts_filter] or ($h | length) == 1 and ($h[0] | .responseHeaderModifier | obj | .set | arr | length) == 1 and ($h[0] | keys) == ["responseHeaderModifier", "type"] and ($h[0].responseHeaderModifier | keys) == ["set"]
              and ($h[0].responseHeaderModifier.set[0] | keys) == ["name", "value"] and $h[0].responseHeaderModifier.set[0].name == "Strict-Transport-Security"
              and ($h[0].responseHeaderModifier.set[0].value | type == "string" and test("\\Amax-age=[0-9]+; includeSubDomains\\z") and (capture("max-age=(?<n>[0-9]+)").n | tonumber) >= 31536000) then empty
            else "HTTPRoute \($r): every rule with backendRefs needs exactly one Strict-Transport-Security setter with max-age >= 31536000 (D88)" end),
        (def rules_without_hsts: .spec.rules |= (arr | map(if has("backendRefs") then (.filters |= (arr | map(select(.type != "ResponseHeaderModifier")))) | (if .filters == [] then del(.filters) else . end) else . end));
         if ($route | del(.spec.hostnames, .spec.parentRefs) | rules_without_hsts) != ($base_route | del(.spec.parentRefs) | rules_without_hsts) then "HTTPRoute \($r) differs from base beyond hostnames, parentRefs and the HSTS filter" else empty end) end);

  # EnvoyProxy (E4), Services (M8), Namespace, ConfigMap db-ca (E9).
  def misc_problems:
    (named("EnvoyProxy"; "shop-proxy")[0] | select(. != null and . != $envoy[0]) | "EnvoyProxy shop-proxy differs from make/cloud-envoyproxy.expected.json (E4)"),
    ($items[] | select(.kind == "Service") | (.spec | obj) as $spec | select(($spec.type // "ClusterIP") != "ClusterIP" or ($spec | has("externalIPs")) or ($spec | has("externalName"))) | "Service \(.metadata.name | show): ClusterIP only, no externalIPs or externalName"),
    (named("Namespace"; "shop")[0] as $ns | base_named("Namespace"; "shop")[0] as $base_ns
      | select($ns != null and $base_ns != null) | (if ($ns | del(.metadata.labels["policy.sigstore.dev/include"])) != $base_ns then "Namespace shop differs from base beyond the policy.sigstore.dev/include label" else empty end),
        (if $ns.metadata.labels["policy.sigstore.dev/include"] != "true" then "Namespace shop lacks the label policy.sigstore.dev/include: \"true\"" else empty end),
        (if (["enforce", "audit", "warn"] | all(. as $m | $ns.metadata.labels["pod-security.kubernetes.io/\($m)"] == "restricted" and $ns.metadata.labels["pod-security.kubernetes.io/\($m)-version"] == "v1.36")) then empty else "Namespace shop must keep the six pod-security labels at restricted/v1.36" end)),
    (named("ConfigMap"; "db-ca")[0] | select(. != null) | if (keys == ["apiVersion", "data", "kind", "metadata"]) and (.data | keys) == ["ca.crt"] and (.data["ca.crt"] | type) == "string" and (.metadata | keys) - ["name", "namespace"] == [] then empty else "ConfigMap db-ca must hold only data[\"ca.crt\"] (E9)" end);

  # Network policies (D87, E11): closed peers and ports, canonical IPv4 blocks of /16 or longer outside the pod range, a default deny, and only api-egress and keycloak-egress may name an address.
  def egress_app: {"api-egress": "api", "keycloak-egress": "keycloak"};
  def np_ports: {"api-egress": [5432, 6379, 587], "keycloak-egress": [5432, 587]};
  def peer_problems($np; $dir):
    (if egress_app[$np] != null and (type != "object" or (has("ipBlock") | not)) then "NetworkPolicy \($np): the peers of an egress policy are ipBlock only (E25)" else empty end),
    (if type != "object" or length == 0 then "NetworkPolicy \($np): a \($dir) peer must be a non-empty object (no {} peer, E11)"
     elif has("ipBlock") then
       (if keys != ["ipBlock"] or (.ipBlock | obj | keys) != ["cidr"] then "NetworkPolicy \($np): an ipBlock peer holds the cidr only (no except, no selectors)"
        elif ($np | IN("api-egress", "keycloak-egress") | not) then "NetworkPolicy \($np): only api-egress and keycloak-egress may name an address block (D87)"
        else (.ipBlock.cidr | parse_cidr) as $c | (kc_range | parse_cidr) as $pods
          | if $c == null then "NetworkPolicy \($np): ipBlock.cidr must be an IPv4 CIDR: \(.ipBlock.cidr | show)"
            elif $c.prefix < 16 then "NetworkPolicy \($np): ipBlock prefix must be /16 or longer (D87): \(.ipBlock.cidr | show)"
            elif ($c | canonical | not) then "NetworkPolicy \($np): ipBlock.cidr is not canonical: \(.ipBlock.cidr | show)"
            elif $pods != null and ($c | overlaps($pods)) then "NetworkPolicy \($np): ipBlock overlaps the pod range (E11): \(.ipBlock.cidr | show)"
            else empty end end)
     else
       (if has("namespaceSelector") and ((.namespaceSelector | obj | keys) != ["matchLabels"] or (.namespaceSelector.matchLabels | obj | keys) != ["kubernetes.io/metadata.name"] or (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"] | IN("kube-system", "envoy-gateway-system") | not))
        then "NetworkPolicy \($np): namespaceSelector must name kube-system or envoy-gateway-system by kubernetes.io/metadata.name (E11)" else empty end),
       (if has("podSelector") | not then "NetworkPolicy \($np): a peer needs a podSelector or an ipBlock" else empty end)
     end);
  def egress_shape_problems($np; $spec):
    if egress_app[$np] == null then empty
    elif $spec.podSelector != {matchLabels: {"app.kubernetes.io/name": egress_app[$np]}} or $spec.policyTypes != ["Egress"] or ($spec | has("ingress")) then "NetworkPolicy \($np): must select the \(egress_app[$np]) pods by app.kubernetes.io/name, with policyTypes [Egress] and no ingress (E25)"
    else empty end;
  # E34: one rule per allowed port, each with exactly one ipBlock peer and one port, so a port stays tied to its address (a Postgres block cannot also take 587).
  def egress_rule_problems($np; $spec):
    if egress_app[$np] == null then empty else
      ($spec.egress | arr | map(obj)) as $rules
      | ($rules[] | select((.to | arr | length) != 1) | "NetworkPolicy \($np): every egress rule has exactly one ipBlock peer (E34)"),
        ($rules[] | select((.ports | arr | length) != 1) | "NetworkPolicy \($np): every egress rule names exactly one port (E34)"),
        (if ($rules | map(.ports | arr | map(obj | .port)) | add // [] | sort) != (np_ports[$np] | sort) then "NetworkPolicy \($np): the egress rules must hold exactly one rule for each of the ports \(np_ports[$np] | tojson) (E34)" else empty end),
        (($rules | map(.to | arr | map(obj | .ipBlock | obj | .cidr)) | add // [] | group_by(.) | map(select(length > 1) | .[0]))[] | "NetworkPolicy \($np): the ipBlock \(. | show) is in two egress rules (E34)")
    end;
  def default_deny_problems: if ([$items[] | select(.kind == "NetworkPolicy") | .spec | obj | select(.podSelector == {} and (has("ingress") | not) and (has("egress") | not) and ((.policyTypes | arr | sort) == ["Egress", "Ingress"]))] | length) == 0 then "the render holds no default-deny NetworkPolicy (podSelector {} with both policy types, D87)" else empty end;
  def np_problems:
    default_deny_problems,
    ($items[] | select(.kind == "NetworkPolicy") | (.metadata.name | show) as $np | (.spec | obj) as $spec
    | (egress_shape_problems($np; $spec)),
      (egress_rule_problems($np; $spec)),
      (("ingress", "egress") as $dir | select($spec | has($dir))
        | ($spec[$dir] | arr | .[]) as $rule | ($rule | obj) as $r | (if $dir == "ingress" then "from" else "to" end) as $side
        | (if ($rule | type) != "object" or ($r[$side] | arr | length) == 0 then "NetworkPolicy \($np): every \($dir) rule needs a non-empty \($side) (no {} rule, E11)" else ($r[$side][] | peer_problems($np; $dir)) end),
          (if ($r.ports | arr | length) == 0 then "NetworkPolicy \($np): every \($dir) rule names its ports (E11)" else
             ($r.ports[] | . as $p | if type == "object" and (keys | all(IN("port", "protocol"))) and (.port | type) == "number" and (.protocol | IN("TCP", "UDP")) then
                              (select(np_ports[$np] != null and (np_ports[$np] | index($p.port) | not)) | "NetworkPolicy \($np): port \($p.port) is not on the allow-list of this policy") else "NetworkPolicy \($np): a port entry holds a numeric port and a TCP or UDP protocol only, no endPort (E11)" end) end)),
      ([$spec | .. | strings | select(test("cnpg-system|valkey|mailpit"; "i"))][] | "NetworkPolicy \($np): selector names a removed workload: \(. | show)"));

  # The committed kustomization (E6): only these keys, images exactly {name, newName}, local files.
  def kustomization_problems:
    ($kustomization | obj) as $k
    | (($k | keys) - ["apiVersion", "kind", "namespace", "resources", "images", "patches"] | .[] | "cloud kustomization: key \(. | show) is not allowed (E6)"),
      (if $k.namespace != "shop" then "cloud kustomization: namespace must be shop" else empty end),
      (if ($k.resources | arr | .[0]) != "../../base" then "cloud kustomization: resources must start with ../../base" else empty end),
      ($k.resources | arr | .[1:][] | select((type == "string" and test("\\A[a-z0-9-]+\\.yaml\\z")) | not) | "cloud kustomization: resource \(. | tojson | brief | show) must be a YAML file of the overlay folder"),
      (if ($k.images | arr | map(obj | {name, newName}) ) != [{name: "shop-api", newName: "ghcr.io/alui07/shop/api"}, {name: "shop-web", newName: "ghcr.io/alui07/shop/web"}, {name: "shop-keycloak", newName: "ghcr.io/alui07/shop/keycloak"}]
         or ($k.images | arr | any(type != "object" or (keys != ["name", "newName"]))) then "cloud kustomization: images must be exactly {name, newName} for shop-api, shop-web and shop-keycloak under ghcr.io/alui07/shop/ (E6)" else empty end),
      ($k.patches | arr | .[] | select(type != "object" or ((keys - ["patch", "target"]) != []) or (.patch | type) != "string") | "cloud kustomization: a patch holds patch and target only: \(. | tojson | brief | show)");

  if $only then [kustomization_problems]
  elif (malformed | length) > 0 then ["a rendered object lacks a string apiVersion, kind or metadata.name: \(malformed[0] | tojson | brief | show)"]
  else [kind_problems, namespace_problems, object_set_problems, expected_problems, workload_problems, env_problems, realm_problems, host_problems, es_problems, store_problems, secret_problems, image_problems, word_problems, privilege_problems,
    gateway_problems, route_problems, misc_problems, np_problems, kustomization_problems] end
  | unique | .[] | "ERR " + .
