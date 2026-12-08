# The cloud render as a committed, reviewed file (E22, E24, E33): make/cloud-render.expected.json holds every object of the render except the ones other rules check by value
# (the Certificate, ConfigMap db-ca, the EnvoyProxy, the two overlay egress policies). The Deployments are held without image and env (the digests and the env allow-list have their own rules).
def without_image_env: del(.image, .env);
def deployment_shape: try (.spec.template.spec |= (.containers |= map(without_image_env) | if has("initContainers") then .initContainers |= map(without_image_env) else . end)) catch .;
def by_kind($kind): [.items[] | select(.kind == $kind)] | sort_by(.metadata.name);
def checked_by_value: .kind == "EnvoyProxy" or .kind == "Certificate" or (.kind == "ConfigMap" and .metadata.name == "db-ca")
  or (.kind == "NetworkPolicy" and (.metadata.name | IN("api-egress", "keycloak-egress")));
def grouped_kinds: ["Deployment", "ClientTrafficPolicy", "BackendTrafficPolicy", "NetworkPolicy", "SecretStore", "ExternalSecret", "Namespace", "Gateway", "HTTPRoute", "HTTPRouteFilter", "Service", "HorizontalPodAutoscaler", "PodDisruptionBudget"];
def expected: {
  deployments: [by_kind("Deployment")[] | deployment_shape],
  trafficPolicies: (by_kind("ClientTrafficPolicy") + by_kind("BackendTrafficPolicy")),
  networkPolicies: [by_kind("NetworkPolicy")[] | select(checked_by_value | not)],
  externalSecrets: by_kind("ExternalSecret"),
  secretStore: by_kind("SecretStore"),
  namespaces: by_kind("Namespace"),
  gateways: by_kind("Gateway"),
  httpRoutes: by_kind("HTTPRoute"),
  httpRouteFilters: by_kind("HTTPRouteFilter"),
  services: by_kind("Service"),
  horizontalPodAutoscalers: by_kind("HorizontalPodAutoscaler"),
  podDisruptionBudgets: by_kind("PodDisruptionBudget"),
  other: [.items[] | select(checked_by_value | not) | select(.kind | IN(grouped_kinds[]) | not)] | sort_by([.kind, .metadata.name])};
