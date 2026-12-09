# The cloud render as a committed, reviewed file (D1, E22, E24, E33):
# make/cloud-render.expected.json holds {<kind>: [the objects of that kind sorted by metadata.name]} for every object of the render except the EnvoyProxy.
# Each Deployment container is held without image and env (the digests and the env allow-list have their own rules).
# K2: the EnvoyProxy stays out and is compared with the hand-maintained make/cloud-envoyproxy.expected.json,
# so a regeneration of this file can never bless a bootstrap, patch, extraArgs, env, mergeGateways or a query-string access-log format on the proxy.
# Input: the v1 List of the render.
def without_image_env: del(.image, .env);
def pod_shape:
  .spec.template.spec |= (.containers |= map(without_image_env)
                          | if has("initContainers") then .initContainers |= map(without_image_env) else . end);
def object_shape: if .kind == "Deployment" then (. as $object | try pod_shape catch $object) else . end;
def expected:
  [.items[] | select(.kind != "EnvoyProxy") | object_shape]
  | group_by(.kind)
  | map({key: .[0].kind, value: sort_by(.metadata.name)})
  | from_entries;
