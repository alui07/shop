# Gateway, TLS, routes, HSTS and the EnvoyProxy as properties that hold for any expected file.
# Brief D3, D88, K2 to K5, K22; amendments E4, E17, R4, A27. Included by make/cloud-render.jq.
include "k8s-render-lib";
include "cloud-common-lib";

def listener_keys: ["allowedRoutes", "hostname", "name", "port", "protocol", "tls"];
def listener_hosts($gateways): [$gateways[] | .spec | obj | .listeners | arr | .[] | obj | .hostname];

# One HTTPS listener: Terminate with exactly one Secret certificateRef that some Certificate produces, routes from the same namespace only (K3).
def listener_problem($gateway; $secrets):
  if type == "object" and keys == listener_keys and .protocol == "HTTPS" and .port == 443 and (.hostname | type) == "string"
     and (.tls | obj | keys) == ["certificateRefs", "mode"] and .tls.mode == "Terminate"
     and (.tls.certificateRefs | arr | length) == 1 and (.tls.certificateRefs[0] | obj | keys) == ["kind", "name"]
     and .tls.certificateRefs[0].kind == "Secret" and (.tls.certificateRefs[0].name as $name | $secrets | index($name) != null)
     and .allowedRoutes == {namespaces: {from: "Same"}} then empty
  else "Gateway \($gateway): listener \(obj | .name | show) must be HTTPS on 443 with a hostname, tls Terminate with one Secret certificateRef "
    + "that a Certificate produces, and routes from Same (D88, K3)" end;

def gateway_problems:
  . as $c
  | $c.items as $items | origin_host($items) as $origin | issuer_host($items) as $issuer
  | of_kind($items; "Gateway") as $gateways | of_kind($items; "Certificate") as $certificates
  | ($certificates | map(.spec | obj | .secretName)) as $secrets
  | (listener_hosts($gateways) | sort) as $hosts
  | (if ($gateways | length) != 1 or $gateways[0].metadata.name != "shop" then "exactly one Gateway named shop is required (K3)" else empty end),
    ($gateways[] | (.metadata.name | show) as $name | (.spec | obj) as $spec
      | ($spec.listeners | arr | .[] | listener_problem($name; $secrets)),
        (if ($spec.listeners | arr | length) == 0 then "Gateway \($name): needs listeners" else empty end),
        (if $hosts != ([$origin, $issuer] | sort) then
          "Gateway \($name): the listener hostnames must be exactly the shop host and the identity host, once each (D88)" else empty end),
        (if ($spec.listeners | arr | map(obj | .name) | unique | length) != ($spec.listeners | arr | length) then
          "Gateway \($name): listener names must be unique" else empty end),
        (if ($spec.infrastructure | obj | .parametersRef | obj) | (.group == "gateway.envoyproxy.io" and .kind == "EnvoyProxy" and .name == "shop-proxy") then
          empty
         else "Gateway \($name) infrastructure must reference the EnvoyProxy shop-proxy (A27)" end)),
    ($certificates[] | (.metadata.name | show) as $name | (.spec | obj) as $spec
      | (if ($spec | keys) != ["dnsNames", "issuerRef", "secretName"] then
        "Certificate \($name): spec keys must be exactly secretName, dnsNames and issuerRef (K4)" else empty end),
        (if ($spec.dnsNames | arr | sort) != $hosts then "Certificate \($name): dnsNames must be exactly the Gateway listener hostnames (K4)" else empty end),
        (if ($spec.issuerRef | obj | .kind) != "ClusterIssuer" then "Certificate \($name): issuerRef.kind must be ClusterIssuer (K4)" else empty end));

# K5: the one Strict-Transport-Security setter of a rule with backends, in its exact shape, with max-age of a year or more.
def hsts_problem:
  [.filters | arr | .[] | select(type == "object" and .type == "ResponseHeaderModifier")] as $h
  | if ($h | length) == 1 and ($h[0] | keys) == ["responseHeaderModifier", "type"] and ($h[0].responseHeaderModifier | obj | keys) == ["set"]
       and ($h[0].responseHeaderModifier.set | arr | length) == 1 and ($h[0].responseHeaderModifier.set[0] | obj | keys) == ["name", "value"]
       and $h[0].responseHeaderModifier.set[0].name == "Strict-Transport-Security"
       and ($h[0].responseHeaderModifier.set[0].value | type == "string" and test("\\Amax-age=[0-9]+; includeSubDomains\\z")
            and (capture("max-age=(?<n>[0-9]+)").n | tonumber) >= 31536000) then empty
    else "needs exactly one Strict-Transport-Security setter with max-age >= 31536000" end;

# K3: a route is bound to one listener of the Gateway and serves that listener's host only.
# The route to Service keycloak serves the identity host; every other route with backends serves the shop host.
def route_problems:
  . as $c
  | $c.items as $items | origin_host($items) as $origin | issuer_host($items) as $issuer
  | (of_kind($items; "Gateway")
     | map(.spec | obj | .listeners | arr | .[] | obj | {key: (.name | tostring), value: .hostname})
     | from_entries) as $listener_host
  | $items[] | select(.kind == "HTTPRoute") | (.metadata.name | show) as $name | (.spec | obj) as $spec
  | ($spec.rules | arr | map(obj)) as $rules
  | ([$rules[] | .backendRefs | arr | .[] | obj | .name == "keycloak"] | unique) as $to_keycloak
  | ($spec.parentRefs | arr) as $parents
  | ($parents | first // null | obj | .sectionName | tostring) as $section
  | (if ($parents | length) == 1 and ($parents[0] | obj | keys) == ["name", "sectionName"] and $parents[0].name == "shop" and $listener_host[$section] != null
    then empty
     else "HTTPRoute \($name): parentRefs must be exactly one {name: shop, sectionName: a listener of the Gateway} (K3)" end),
    (if ($parents | length) == 1 and $spec.hostnames != [$listener_host[$section]]
     then "HTTPRoute \($name): hostnames must be exactly the hostname of its listener (K3)" else empty end),
    (if $to_keycloak == [false, true] then "HTTPRoute \($name): backends must be Service keycloak only or none of them (R4, K3)"
     elif $to_keycloak == [true] and $spec.hostnames != [$issuer] then
       "HTTPRoute \($name): the route to Service keycloak must serve the identity host only (R4, K3)"
     elif $to_keycloak == [false] and $spec.hostnames != [$origin] then
       "HTTPRoute \($name): a route to a service other than keycloak must serve the shop host only (R4, K3)"
     else empty end),
    ($rules[] | select(has("backendRefs")) | hsts_problem | "HTTPRoute \($name): every rule with backendRefs " + .),
    # SR-m2: header filters live at rule level only; a backend-level filter could set a header after the rule's.
    ($rules[] | .backendRefs | arr | .[] | select(type == "object" and has("filters")) | "HTTPRoute \($name): backendRefs entries must have no filters (K22)");

# E4, K2: the EnvoyProxy equals the hand-maintained expected object (the snapshot never holds it), and keeps the properties of A27.
def envoy_problems:
  . as $c
  | of_kind($c.items; "EnvoyProxy") as $proxies
  | (if ($proxies | length) != 1 or $proxies[0].metadata.name != "shop-proxy" then "exactly one EnvoyProxy named shop-proxy is required (A27)" else empty end),
    ($proxies[] | select(. != $c.envoy) | "EnvoyProxy \(.metadata.name | show) differs from make/cloud-envoyproxy.expected.json (E4)"),
    ($proxies[] | (.spec | obj | .provider | obj | .kubernetes | obj | .envoyService | obj) as $service
      | select($service.type != "LoadBalancer" or $service.externalTrafficPolicy != "Local")
      | "EnvoyProxy \(.metadata.name | show): envoyService must be type LoadBalancer with externalTrafficPolicy Local (A27)");
