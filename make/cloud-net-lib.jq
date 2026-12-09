# Network policies (D87, E11, E25, E34): closed peers and ports, canonical IPv4 blocks of /16 or longer outside the pod range, a default deny,
# and only api-egress and keycloak-egress may name an address. Included by make/cloud-render.jq.
include "k8s-render-lib";
include "cloud-common-lib";

def egress_app: {"api-egress": "api", "keycloak-egress": "keycloak"};
def np_ports: {"api-egress": [5432, 6379, 587], "keycloak-egress": [5432, 587]};

def ip_block_problem($np; $pods):
  if keys != ["ipBlock"] or (.ipBlock | obj | keys) != ["cidr"] then "NetworkPolicy \($np): an ipBlock peer holds the cidr only (no except, no selectors)"
  elif ($np | IN("api-egress", "keycloak-egress") | not) then "NetworkPolicy \($np): only api-egress and keycloak-egress may name an address block (D87)"
  else (.ipBlock.cidr | parse_cidr) as $c
    | if $c == null then "NetworkPolicy \($np): ipBlock.cidr must be an IPv4 CIDR: \(.ipBlock.cidr | show)"
      elif $c.prefix < 16 then "NetworkPolicy \($np): ipBlock prefix must be /16 or longer (D87): \(.ipBlock.cidr | show)"
      elif ($c | canonical | not) then "NetworkPolicy \($np): ipBlock.cidr is not canonical: \(.ipBlock.cidr | show)"
      elif $pods != null and ($c | overlaps($pods)) then "NetworkPolicy \($np): ipBlock overlaps the pod range (E11): \(.ipBlock.cidr | show)"
      else empty end end;

def selector_peer_problem($np):
  (if has("namespaceSelector")
      and ((.namespaceSelector | obj | keys) != ["matchLabels"]
           or (.namespaceSelector.matchLabels | obj | keys) != ["kubernetes.io/metadata.name"]
           or (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"] | IN("kube-system", "envoy-gateway-system") | not))
   then "NetworkPolicy \($np): namespaceSelector must name kube-system or envoy-gateway-system by kubernetes.io/metadata.name (E11)" else empty end),
  (if has("podSelector") | not then "NetworkPolicy \($np): a peer needs a podSelector or an ipBlock" else empty end);

def peer_problems($np; $dir; $pods):
  (if egress_app[$np] != null and (type != "object" or (has("ipBlock") | not)) then
    "NetworkPolicy \($np): the peers of an egress policy are ipBlock only (E25)" else empty end),
  (if type != "object" or length == 0 then "NetworkPolicy \($np): a \($dir) peer must be a non-empty object (no {} peer, E11)"
   elif has("ipBlock") then ip_block_problem($np; $pods)
   else selector_peer_problem($np) end);

def egress_shape_problems($np; $spec):
  if egress_app[$np] == null then empty
  elif $spec.podSelector != {matchLabels: {"app.kubernetes.io/name": egress_app[$np]}} or $spec.policyTypes != ["Egress"] or ($spec | has("ingress"))
  then "NetworkPolicy \($np): must select the \(egress_app[$np]) pods by app.kubernetes.io/name, with policyTypes [Egress] and no ingress (E25)"
  else empty end;

# E34: one rule per allowed port, each with exactly one ipBlock peer and one port, so a port stays tied to its address (a Postgres block cannot also take 587).
def egress_rule_problems($np; $spec):
  if egress_app[$np] == null then empty else
    ($spec.egress | arr | map(obj)) as $rules
    | ($rules[] | select((.to | arr | length) != 1) | "NetworkPolicy \($np): every egress rule has exactly one ipBlock peer (E34)"),
      ($rules[] | select((.ports | arr | length) != 1) | "NetworkPolicy \($np): every egress rule names exactly one port (E34)"),
      (if ($rules | map(.ports | arr | map(obj | .port)) | add // [] | sort) != (np_ports[$np] | sort)
       then "NetworkPolicy \($np): the egress rules must hold exactly one rule for each of the ports \(np_ports[$np] | tojson) (E34)" else empty end),
      (($rules | map(.to | arr | map(obj | .ipBlock | obj | .cidr)) | add // [] | group_by(.) | map(select(length > 1) | .[0]))[]
        | "NetworkPolicy \($np): the ipBlock \(. | show) is in two egress rules (E34)")
  end;

def port_problem($np):
  . as $p
  | if type == "object" and (keys | all(IN("port", "protocol"))) and (.port | type) == "number" and (.protocol | IN("TCP", "UDP")) then
      select(np_ports[$np] != null and (np_ports[$np] | index($p.port) | not)) | "NetworkPolicy \($np): port \($p.port) is not on the allow-list of this policy"
    else "NetworkPolicy \($np): a port entry holds a numeric port and a TCP or UDP protocol only, no endPort (E11)" end;

def rule_problems($np; $dir; $pods):
  (if $dir == "ingress" then "from" else "to" end) as $side
  | . as $rule | obj as $r
  | (if ($rule | type) != "object" or ($r[$side] | arr | length) == 0 then
    "NetworkPolicy \($np): every \($dir) rule needs a non-empty \($side) (no {} rule, E11)"
     else ($r[$side][] | peer_problems($np; $dir; $pods)) end),
    (if ($r.ports | arr | length) == 0 then "NetworkPolicy \($np): every \($dir) rule names its ports (E11)" else ($r.ports[] | port_problem($np)) end);

def default_deny_problems($items):
  [$items[] | select(.kind == "NetworkPolicy") | .spec | obj
   | select(.podSelector == {} and (has("ingress") | not) and (has("egress") | not) and ((.policyTypes | arr | sort) == ["Egress", "Ingress"]))]
  | if length == 0 then "the render holds no default-deny NetworkPolicy (podSelector {} with both policy types, D87)" else empty end;

def np_problems:
  .items as $items
  | (kc_range($items) | parse_cidr) as $pods
  | default_deny_problems($items),
    ($items[] | select(.kind == "NetworkPolicy") | (.metadata.name | show) as $np | (.spec | obj) as $spec
      | egress_shape_problems($np; $spec),
        egress_rule_problems($np; $spec),
        (("ingress", "egress") as $dir | select($spec | has($dir)) | $spec[$dir] | arr | .[] | rule_problems($np; $dir; $pods)),
        ([$spec | .. | strings | select(test("cnpg-system|valkey|mailpit"; "i"))][] | "NetworkPolicy \($np): selector names a removed workload: \(. | show)"));

def service_problems:
  .items[] | select(.kind == "Service") | (.spec | obj) as $spec
  | select(($spec.type // "ClusterIP") != "ClusterIP" or ($spec | has("externalIPs")) or ($spec | has("externalName")))
  | "Service \(.metadata.name | show): ClusterIP only, no externalIPs or externalName";
