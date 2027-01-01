# Env allow-list of the three Deployments, the realm file as Keycloak reads it, and the hosts and ranges.
# Brief amendments E1, E10, E23, E26, E32, E36, R4, R67. Included by make/cloud-render.jq.
include "k8s-render-lib";
include "cloud-common-lib";

# env rules per container, the whole allow-list (E1): {v: exact value} | {re: anchored regex} | {secret: [Secret name, key]}; a name not here fails.
def jvm_flags: "\\A-XX:[A-Za-z0-9=+.:-]+( -XX:[A-Za-z0-9=+.:-]+)*\\z";
def mail_secret($key): {secret: ["shop-mail", $key]};
def secret($name; $key): {secret: [$name, $key]};
def db_url($db): {re: "\\Ajdbc:postgresql://\(host_re):5432/\($db)\\?sslmode=verify-full&sslrootcert=/etc/shop/db-ca/ca\\.crt\\z"};
def https_origin: {re: "\\Ahttps://\(host_re)\\z"};
def host_value: {re: "\\A\(host_re)\\z"};
def address_value: {re: "\\A[a-z0-9.-]+@\(host_re)\\z"};
def port_value: {re: "\\A[0-9]{2,5}\\z"};
def cidr_value: {re: "\\A[0-9.]+/[0-9]{1,2}\\z"};
def jvm: {re: jvm_flags};
def cache_local: {v: "local"};
def realm_rules: {
  SHOP_SSL_REQUIRED: {v: "all"},
  SHOP_REGISTRATION_ALLOWED: {v: "true"},
  SHOP_SMTP_HOST: host_value,
  SHOP_SMTP_PORT: port_value,
  SHOP_SMTP_FROM: address_value,
  SHOP_SMTP_AUTH: {v: "true"},
  SHOP_SMTP_STARTTLS: {v: "true"},
  SHOP_SMTP_USER: mail_secret("SMTP_USERNAME"),
  SHOP_SMTP_PASSWORD: mail_secret("SMTP_PASSWORD")};
def api_env_rules: {
  SPRING_DATASOURCE_URL: db_url("shop"),
  SPRING_DATASOURCE_USERNAME: secret("shop-db-app"; "username"),
  SPRING_DATASOURCE_PASSWORD: secret("shop-db-app"; "password"),
  SPRING_DATA_REDIS_HOST: host_value,
  SPRING_DATA_REDIS_SSL_ENABLED: {v: "true"},
  SPRING_DATA_REDIS_PASSWORD: secret("valkey-auth"; "VALKEY_PASSWORD"),
  SPRING_MAIL_HOST: host_value,
  SPRING_MAIL_PORT: port_value,
  SPRING_MAIL_USERNAME: mail_secret("SMTP_USERNAME"),
  SPRING_MAIL_PASSWORD: mail_secret("SMTP_PASSWORD"),
  SPRING_MAIL_PROPERTIES_MAIL_SMTP_AUTH: {v: "true"},
  SPRING_MAIL_PROPERTIES_MAIL_SMTP_STARTTLS_ENABLE: {v: "true"},
  SPRING_MAIL_PROPERTIES_MAIL_SMTP_STARTTLS_REQUIRED: {v: "true"},
  SHOP_MAIL_FROM: address_value,
  SHOP_PUBLIC_ORIGIN: https_origin,
  SHOP_AUTH_ISSUER: {re: "\\Ahttps://\(host_re)/realms/shop\\z"},
  SHOP_AUTH_CLIENT_ID: {v: "shop-api"},
  SHOP_AUTH_CLIENT_SECRET: secret("shop-auth"; "SHOP_AUTH_CLIENT_SECRET"),
  SHOP_PAYMENT_WEBHOOK_SECRET: secret("shop-payment"; "SHOP_PAYMENT_WEBHOOK_SECRET"),
  SHOP_AUTH_INTERNAL_REALM_URL: {v: "http://keycloak:8080/realms/shop"},
  SHOP_PAYMENT_PROVIDER: {v: "real"},
  SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES: cidr_value,
  JAVA_TOOL_OPTIONS: jvm};
def keycloak_db_rules: {
  KC_DB_URL: db_url("keycloak"),
  KC_DB_USERNAME: secret("keycloak-db-app"; "username"),
  KC_DB_PASSWORD: secret("keycloak-db-app"; "password"),
  KC_CACHE: cache_local,
  JAVA_OPTS_KC_HEAP: jvm};
def import_env_rules: keycloak_db_rules + realm_rules + {
  BASH_ENV: {v: ""},
  KC_SPI_CONNECTIONS_JPA__QUARKUS__MIGRATION_STRATEGY: {v: "update"},
  SHOP_AUTH_CLIENT_SECRET: secret("shop-auth"; "SHOP_AUTH_CLIENT_SECRET"),
  SHOP_PUBLIC_ORIGIN: https_origin,
  SHOP_ACCESS_TOKEN_LIFESPAN: {re: "\\A[0-9]+\\z"}};
def keycloak_env_rules: keycloak_db_rules + {
  KC_HTTP_ENABLED: {v: "true"},
  KC_HOSTNAME: https_origin,
  KC_PROXY_HEADERS: {v: "xforwarded"},
  KC_PROXY_TRUSTED_ADDRESSES: cidr_value};
def env_rules: {"api/api": api_env_rules, "keycloak/import": import_env_rules, "keycloak/keycloak": keycloak_env_rules, "web/web": {}};

def entry_problem($id; $rule):
  (.name | show) as $name
  | if $rule.v != null then
      (if keys == ["name", "value"] and .value == $rule.v then empty
       else "env \($id) \($name): value must be exactly \($rule.v | show) (and a plain value)" end)
    elif $rule.re != null then
      (if keys == ["name", "value"] and (.value | type) == "string" and (.value | test($rule.re)) then empty
       else "env \($id) \($name): value \(.value | brief | show) does not match the allowed shape" end)
    else
      (if keys == ["name", "valueFrom"] and (.valueFrom | obj | keys) == ["secretKeyRef"]
          and .valueFrom.secretKeyRef == {name: $rule.secret[0], key: $rule.secret[1]} then empty
       else "env \($id) \($name): must be secretKeyRef \($rule.secret[0])/\($rule.secret[1]) with no optional (E8)" end)
    end;
def realm_names_allowed:
  (realm_rules | keys) + ["SHOP_PUBLIC_ORIGIN", "SHOP_AUTH_CLIENT_SECRET", "SHOP_ACCESS_TOKEN_LIFESPAN", "username", "email", "firstName", "lastName"];
def injection_name: ascii_downcase | gsub("[._-]"; "") | test("\\A(springprofiles|springconfig|springapplicationjson)");

def env_problems:
  . as $c
  | ($c.realm.placeholders | map(split(":")[0] | select(startswith("SHOP_")))) as $realm_names
  | ($c.items[] | containers) as $container
  | [$container.container.env | arr | .[] | select(type == "object")] as $env
  | (env_rules[$container.id] // {}) as $rules
  | ($container.id | show) as $id
  # Env names: unique per container and exactly the rule names (E1); a payment-provider spelling other than SHOP_PAYMENT_PROVIDER fails.
  | ($env | map(.name) | group_by(.) | map(select(length > 1) | .[0]) | .[] | "env \($id): duplicate name \(. | show) (the kubelet keeps the last)"),
    (($env | map(.name)) as $names | ($rules | keys) as $want
      | (($names - $want)[] | "env \($id): name not on the allow-list (E1): \(. | show)"),
        (($want - $names)[] | "env \($id): missing env \(. | show)")),
    ($env[] | select(.name | type == "string" and (ascii_downcase | gsub("[._-]"; "") == "shoppaymentprovider") and . != "SHOP_PAYMENT_PROVIDER")
      | "env \($id): payment provider spelled \(.name | show)"),
    ($env[] | select(.name | type == "string" and injection_name) | "env \($id): profile or config injection name \(.name | show) (D89)"),
    ($env[] | .name as $n | select($n | type == "string" and $rules[$n] != null) | entry_problem($id; $rules[$n])),
    (if $container.id == "keycloak/keycloak"
     then ($realm_names[] as $n | select($env | any(.name == $n)) | "env \($id): realm variable \($n | show) belongs on the import container only (E10)")
     else empty end),
    (if $container.id == "keycloak/import"
     then (realm_names_allowed[] | select(startswith("SHOP_")) as $n | select($env | any(.name == $n) | not)
           | "env \($id): realm placeholder \($n | show) must be set on the import container, or the image ENV supplies it (E36)") else empty end);

# E10, E23, E32: Keycloak substitutes ${NAME:default} in the raw realm bytes before it parses them.
# make/cloud-yaml-tools.sh (read_realm) resolves the placeholders of the raw text with the import container's env and parses the result.
# $c.realm is {exact: the guarded fields as the file reads,
#              placeholders: every ${...} body of the raw text,
#              escape: the raw text holds a \u escape,
#              duplicates: key paths that occur twice after the substitution,
#              resolved: {sslRequired, smtpServer, users, credentials}}.
def smtp_expected: {
  host: "${SHOP_SMTP_HOST}",
  port: "${SHOP_SMTP_PORT:587}",
  from: "${SHOP_SMTP_FROM:no-reply@shop.test}",
  fromDisplayName: "Pell & Marsh",
  auth: "${SHOP_SMTP_AUTH:true}",
  user: "${SHOP_SMTP_USER:}",
  password: "${SHOP_SMTP_PASSWORD:}",
  ssl: "false",
  starttls: "${SHOP_SMTP_STARTTLS:true}"};
def smtp_resolved_problems($smtp):
  ($smtp | obj) as $s
  | (if ($s | keys) != ["auth", "from", "fromDisplayName", "host", "password", "port", "ssl", "starttls", "user"]
     then "the resolved realm smtpServer must hold exactly the nine contract fields (E32)" else empty end),
    (if ($s.host | type) == "string" and ($s.host | test(host_value.re)) then empty
     else "the resolved realm smtpServer host must be a host name (E32)" end),
    (if ($s.port | type) == "string" and ($s.port | test(port_value.re)) then empty else "the resolved realm smtpServer port must be a number (E32)" end),
    (if ($s.from | type) == "string" and ($s.from | test(address_value.re)) then empty
     else "the resolved realm smtpServer from must be an address (E32)" end),
    (if $s.auth == "true" and $s.starttls == "true" and $s.ssl == "false" then empty
     else "the resolved realm smtpServer must have auth true, starttls true and ssl false (E32)" end);
def realm_problems:
  . as $c
  | $c.realm as $realm
  | (if $realm.escape then "the realm file holds a \\u escape: Keycloak substitutes placeholders before it decodes escapes (E32)" else empty end),
    ($realm.duplicates[] | "the realm file holds a duplicate key once placeholders are substituted (E32): \(. | show)"),
    (if $realm.exact.sslRequired == "${SHOP_SSL_REQUIRED:all}" then empty
     else "the realm's sslRequired must be exactly \"${SHOP_SSL_REQUIRED:all}\" (E23)" end),
    (if $realm.exact.registrationAllowed == "${SHOP_REGISTRATION_ALLOWED:true}" then empty
     else "the realm's registrationAllowed must be exactly \"${SHOP_REGISTRATION_ALLOWED:true}\", or an overlay cannot close registration (B17)" end),
    (if $realm.exact.smtpServer == smtp_expected then empty else "the realm's smtpServer must be exactly the placeholder fields of the contract (E23)" end),
    ($realm.placeholders[] | select(test("\\A[A-Za-z0-9_]+(:[^${}\\\\]*)?\\z") | not)
      | "the realm file has a placeholder of a form the guard does not model (E32): \(. | brief | show)"),
    ($realm.placeholders[] | split(":")[0] | select(. as $n | realm_names_allowed | index($n) | not) |
      "the realm file has a placeholder the guard has no rule for (E23): \(. | show)"),
    (if $realm.resolved.sslRequired == "all" then empty
     else "the resolved realm sslRequired must be \"all\" (E32): \($realm.resolved.sslRequired | tojson | brief | show)" end),
    smtp_resolved_problems($realm.resolved.smtpServer),
    (if $realm.resolved.users then "the realm file has a users key: test users live only in the local overlay (E32)" else empty end),
    (if $realm.resolved.credentials then "the realm file holds a credentials key (E32)" else empty end),
    (if deployment_env($c.items; "keycloak"; "import"; "SHOP_PUBLIC_ORIGIN") == deployment_env($c.items; "api"; "api"; "SHOP_PUBLIC_ORIGIN") then empty
     else "the import's SHOP_PUBLIC_ORIGIN must equal the api's (E10)" end);

# Hosts and ranges (R4, R67): shop and identity hosts differ, and KC_HOSTNAME is the issuer's host.
# The trusted range is a canonical private pod range, and Tomcat's internal-proxies repeats it exactly.
def host_problems:
  . as $c
  | $c.items as $items | origin_host($items) as $origin | issuer_host($items) as $issuer | kc_range($items) as $range
  | (if $origin == null or $issuer == null then "SHOP_PUBLIC_ORIGIN and SHOP_AUTH_ISSUER must be https URLs of hosts (a dotted name, no port)"
     elif $origin == $issuer then "shop and identity hosts must differ (R4)" else empty end),
    (if (deployment_env($items; "keycloak"; "keycloak"; "KC_HOSTNAME") | host_capture("\\Ahttps://(?<h>\(host_re))\\z")) == $issuer and $issuer != null
     then empty
     else "KC_HOSTNAME must be https:// plus the issuer's host (R4)" end),
    (($range | parse_cidr) as $cidr
    | if $cidr == null then "KC_PROXY_TRUSTED_ADDRESSES must be an IPv4 CIDR (R67)"
      elif ($cidr | canonical | not) then "KC_PROXY_TRUSTED_ADDRESSES is not a canonical CIDR (R67)"
      elif $cidr.prefix < 12 then "KC_PROXY_TRUSTED_ADDRESSES must be /12 or longer, the cluster's real pod range (E26): \($range | show)"
      elif $range == "10.244.0.0/16" or (private_ranges | any(. as $p | $cidr | inside($p)) | not)
      then "KC_PROXY_TRUSTED_ADDRESSES must be a private pod range other than kind's 10.244.0.0/16 (R67): \($range | show)"
      elif deployment_env($items; "api"; "api"; "SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES") != $range
      then "SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES must equal KC_PROXY_TRUSTED_ADDRESSES (A27, R67)"
      else empty end);
