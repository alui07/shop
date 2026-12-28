# Closed rules of overlays/public for the pods that decide who can sign in and with what rights (slice 7 amendments A35, A38). They hold even after the
# expected file is regenerated: each is an exact allowed set, so a new Spring, JVM or Keycloak setting is added here first. Included by make/public-render.jq.
include "k8s-render-lib";

def normalized_name: ascii_downcase | gsub("[._-]"; "");
def named($items; $kind; $name): [$items[] | select(.kind == $kind and .metadata.name == $name)];
def list: if type == "array" then . else [] end;
def containers($deployment): ($deployment.spec.template.spec | (.containers | list) + (.initContainers | list));
def secret($name; $key): {valueFrom: {secretKeyRef: {name: $name, key: $key}}};

# Spring reads any spelling of a property from the environment and the JVM reads its option variables itself, so every variable of these families is listed.
def api_settings: {
  SPRING_PROFILES_ACTIVE: {value: "seed"},
  SPRING_MAIL_HOST: {value: "mailpit"},
  SPRING_MAIL_PORT: {value: "1025"},
  SPRING_DATASOURCE_URL: {value: "jdbc:postgresql://shop-db-rw:5432/shop"},
  SPRING_DATASOURCE_USERNAME: secret("shop-db-app"; "username"),
  SPRING_DATASOURCE_PASSWORD: secret("shop-db-app"; "password"),
  SPRING_DATA_REDIS_HOST: {value: "valkey"},
  SPRING_DATA_REDIS_PASSWORD: secret("valkey-auth"; "VALKEY_PASSWORD"),
  SERVER_TOMCAT_REMOTEIP_INTERNAL_PROXIES: {value: "10.244.0.0/16"},
  JAVA_TOOL_OPTIONS: {value: "-XX:MaxRAMPercentage=70 -XX:+ExitOnOutOfMemoryError"}
};
def api_family: test("\\A(spring|server|management|java|jdk)");
def keycloak_names: ["KC_HOSTNAME", "KC_PROXY_HEADERS", "KC_PROXY_TRUSTED_ADDRESSES", "KC_DB_URL", "KC_DB_USERNAME", "KC_DB_PASSWORD",
  "KC_HTTP_ENABLED", "KC_CACHE", "JAVA_OPTS_KC_HEAP"];

def repeated_names: [.env | list[] | .name] | group_by(.) | map(select(length > 1) | .[0]);
# $extra: fields the container must not have, since each can start something else or change what the process reads.
def forbidden_fields: ["envFrom", "args", "workingDir"];

def api_pod_problems($found):
  $found[]
  | (if [(.spec.template.spec.containers | list[].name)] == ["api"] and ((.spec.template.spec.initContainers | list) == []) then empty
     else "Deployment api must run only its api container and no init container" end),
    (if (.spec.template.spec.volumes | list | map(del(.emptyDir))) == [{name: "tmp"}] then empty
     else "Deployment api may mount only the empty /tmp volume (a mounted file can change the profile or provider)" end),
    (containers(.)[] | (.name | show) as $container
      | ((forbidden_fields + ["command"])[] as $field | select(has($field))
          | "Deployment api container \($container): envFrom, args, command and workingDir are not allowed (they can change the profile or provider)"),
        (if (.volumeMounts | list) == [{name: "tmp", mountPath: "/tmp"}] then empty
         else "Deployment api container \($container) may mount only the empty /tmp volume" end),
        (if (.lifecycle // {} | keys - ["preStop"]) == [] and (.lifecycle.preStop // {} | keys - ["sleep"]) == [] then empty
         else "Deployment api container \($container): the only lifecycle hook allowed is a preStop sleep" end),
        (repeated_names[] | "Deployment api container \($container): env \(show) is set twice"),
        (.env | list[] | select(.name | tostring | normalized_name | api_family)
          | select(api_settings[.name] != del(.name))
          | "Deployment api container \($container): env \(.name | show) can change the profile or provider: only the listed Spring and JVM settings, with their listed values, are allowed"));

# E1, E5 of the cloud guard pin the same start command; the import differs by --dir and --override true.
def keycloak_commands: {
  keycloak: ["bash", "-c", ": \"${KC_DB_PASSWORD:?}\" \"${KC_HOSTNAME:?}\"; exec /opt/keycloak/bin/kc.sh start --optimized"],
  import: ["bash", "-c", ": \"${SHOP_AUTH_CLIENT_SECRET:?}\" \"${SHOP_PUBLIC_ORIGIN:?}\" \"${SHOP_OWNER_PASSWORD:?}\" \"${SHOP_SMTP_HOST:?}\"; "
    + "exec /opt/keycloak/bin/kc.sh import --dir /opt/keycloak/data/import --override true --optimized"]
};
def scratch_mounts: [{name: "tmp", mountPath: "/tmp"}, {name: "data-tmp", mountPath: "/opt/keycloak/data/tmp"}];
def keycloak_mounts: {
  keycloak: scratch_mounts,
  import: ([{name: "users", mountPath: "/opt/keycloak/data/import/shop-users-0.json", subPath: "shop-users-0.json", readOnly: true}] + scratch_mounts)
};

def keycloak_pod_problems($items):
  named($items; "Deployment"; "keycloak") as $found
  | (if ($found | length) == 1 then empty else "exactly one Deployment keycloak is required" end),
    ($found[] | .spec.template.spec as $pod
      | (if [($pod.containers | list[].name)] == ["keycloak"] and [($pod.initContainers | list[].name)] == ["import"] then empty
         else "Deployment keycloak must run only the import init container and the keycloak container" end),
        (if ($pod.volumes | list | length == 3
              and (map(select(.name == "users")) | length == 1 and (.[0] | keys == ["configMap", "name"] and (.configMap | keys == ["name"]
                    and (.name | test("\\Akeycloak-owner-user-[a-z0-9]+\\z")))))
              and (map(select(.name != "users") | select(keys == ["emptyDir", "name"]) | .name) | sort == ["data-tmp", "tmp"]))
         then empty else "Deployment keycloak may mount only the owner's user file and its empty scratch volumes" end),
        (containers(.)[] | .name as $name | ($name | show) as $container
          | (if .command == keycloak_commands[$name] then empty else "Deployment keycloak container \($container): the command differs from the pinned one" end),
            (forbidden_fields[] as $field | select(has($field)) | "Deployment keycloak container \($container): \($field) is not allowed"),
            (select(has("lifecycle")) | "Deployment keycloak container \($container): lifecycle is not allowed"),
            (if .volumeMounts == keycloak_mounts[$name] then empty
             else "Deployment keycloak container \($container) may mount only the owner's user file and its empty scratch volumes" end),
            (repeated_names[] | "Deployment keycloak container \($container): env \(show) is set twice"),
            (.env | list[] | select(.name | tostring | normalized_name | test("\\A(kc|java|jdk)"))
              | select((.name | IN(keycloak_names[]) | not) or (.name == "JAVA_OPTS_KC_HEAP" and del(.name) != {value: "-XX:MaxRAMPercentage=65"}))
              | "Deployment keycloak container \($container): env \(.name | show) is not one of the listed Keycloak and JVM settings")));

# The realm holds only the owner: one ConfigMap, one file, one user. ${...} is replaced in the raw bytes before Keycloak parses the file, so only
# the password may use it. $duplicates: the file repeats a key at some depth; Keycloak reads it as a stream and may keep the first where jq keeps the last.
def owner_keys: ["id", "username", "email", "emailVerified", "firstName", "lastName", "enabled", "requiredActions", "credentials", "realmRoles"];
def realm_problems($items; $host; $duplicates):
  [$items[] | select(.kind == "ConfigMap")] as $maps
  | ($maps[0].data["shop-users-0.json"] | try fromjson catch null) as $realm
  | if ($maps | length) == 1 and ($maps[0].metadata.name | test("\\Akeycloak-owner-user-[a-z0-9]+\\z")) and ($maps[0] | has("binaryData") | not)
       and ($maps[0].data | keys) == ["shop-users-0.json"] and ($duplicates | not)
       and ($realm | type) == "object" and ($realm | keys) == ["realm", "users"] and $realm.realm == "shop" and ($realm.users | list | length) == 1
       and ($realm.users[0]
            | type == "object" and (keys - owner_keys) == [] and .username == "owner@\($host)" and .email == "owner@\($host)"
              and .realmRoles == ["customer", "admin"] and (.requiredActions // []) == []
              and .credentials == [{type: "password", value: "${SHOP_OWNER_PASSWORD}", temporary: false}]
              and ([del(.credentials) | .. | strings | select(test("\\$\\{"))] == []))
    then empty
    else "the realm users must be exactly the owner, owner@\($host | show), with the password ${SHOP_OWNER_PASSWORD}, in the one file of the one ConfigMap" end;
