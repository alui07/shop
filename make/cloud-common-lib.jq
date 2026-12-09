# Helpers shared by the modules of make/cloud-render.jq (included with -L make).
# The checks take the context object $c = {items, shop, realm, expected, envoy} as their input; the helpers here take the rendered objects as $items.
# Attacker strings enter messages through show only (k8s-render-lib).
include "k8s-render-lib";
def obj: if type == "object" then . else {} end;
def arr: if type == "array" then . else [] end;
def named($items; $kind; $name): [$items[] | select(.kind == $kind and .metadata.name == $name)];
def of_kind($items; $kind): [$items[] | select(.kind == $kind)];
def pod_spec: .spec | obj | .template | obj | .spec | obj;

# Containers (init containers first) of a Deployment, with an id such as api/import.
def containers: select(.kind == "Deployment") | .metadata.name as $d | pod_spec as $pod
  | (($pod.initContainers | arr), ($pod.containers | arr)) | .[] | select(type == "object") | {id: "\($d)/\(.name)", container: .};
def deployment_env($items; $dep; $container; $name):
  first(named($items; "Deployment"; $dep)[] | containers | select(.id == "\($dep)/\($container)") | .container.env | arr | .[] | select(.name == $name) |
    .value) // null;

# Hosts of the shop and of the identity provider, read from the api's env (R4); null when the value is not an https URL of a dotted host name.
def host_re: "[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+";
def host_capture($re): if type == "string" then ([capture($re)] | if length == 1 then .[0].h else null end) else null end;
def origin_host($items): deployment_env($items; "api"; "api"; "SHOP_PUBLIC_ORIGIN") | host_capture("\\Ahttps://(?<h>\(host_re))\\z");
def issuer_host($items): deployment_env($items; "api"; "api"; "SHOP_AUTH_ISSUER") | host_capture("\\Ahttps://(?<h>\(host_re))/realms/shop\\z");
def kc_range($items): deployment_env($items; "keycloak"; "keycloak"; "KC_PROXY_TRUSTED_ADDRESSES");

# IPv4 CIDR arithmetic for the trusted range and the egress blocks.
def parse_cidr: if type == "string" then ([capture("\\A(?<a>[0-9]{1,3})\\.(?<b>[0-9]{1,3})\\.(?<c>[0-9]{1,3})\\.(?<d>[0-9]{1,3})/(?<p>[0-9]{1,2})\\z") |
  map_values(tonumber)] | first) else null end
  | if . == null or .a > 255 or .b > 255 or .c > 255 or .d > 255 or .p > 32 then null
    else {start: (.a * 16777216 + .b * 65536 + .c * 256 + .d), size: pow(2; 32 - .p), prefix: .p} end;
def canonical: (.start % .size) == 0;
def overlaps($other): .start < ($other.start + $other.size) and $other.start < (.start + .size);
def inside($outer): .start >= $outer.start and (.start + .size) <= ($outer.start + $outer.size);
def private_ranges: ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"] | map(parse_cidr);
