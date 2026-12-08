# Checks the parsed render (a v1 List) of one overlay against the render of base for the Envoy rate limits (brief D4, T8, T9, T16).
# Arguments: $base (--slurpfile: the parsed render of base), $mode, $min (the lowest raised limit).
#   base     the input is base itself: it must carry rate-limit rules, each a number
#   guarded  the overlay keeps base's BackendTrafficPolicies and ClientTrafficPolicy as equal objects (matched by kind, namespace and name, same count) and carries no API rate-limit switch
#   raised   a loadtest overlay keeps the rule count of every BackendTrafficPolicy of base and raises each rule to at least $min
# Prints "ERR <reason>" per violation. Attacker strings enter messages through show only; regexes are anchored with \A and \z.
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def brief: if type == "string" and length > 120 then .[:120] + "..." else . end;
def every_text: (.. | objects | keys[]), (.. | strings);
def policy_kind: IN("BackendTrafficPolicy", "ClientTrafficPolicy");
def policy_id: "\(.kind)/\(.metadata.namespace | tostring)/\(.metadata.name | tostring)";
def policies: [.items[] | select(.kind | policy_kind)] | sort_by(policy_id);
def rule_limits: [.. | objects | select(has("requests")) | .requests];
def backend_limits: [policies[] | select(.kind == "BackendTrafficPolicy") | {id: policy_id, limits: rule_limits}];
def non_numbers: [.[] | select(.limits | any(type != "number")) | .id];

def base_problems:
  backend_limits as $found
  | if ([$found[].limits | length] | add // 0) == 0 then "base renders no rate-limit rules" else empty end,
    ($found | non_numbers[] | "base \(. | show): a rate-limit requests value is not a number");

def guarded_problems:
  (policies | map({key: policy_id, value: .}) | from_entries) as $mine
  | ($base[0] | policies | map({key: policy_id, value: .}) | from_entries) as $theirs
  | (if (policies | length) != (policies | map(policy_id) | unique | length) then "two policies share a kind, namespace and name" else empty end),
    (if ($base[0] | policies | length) != (policies | length) then "\(policies | length) rate-limit policies, base has \($base[0] | policies | length)" else empty end),
    (($theirs | keys[]) as $id | if $mine | has($id) | not then "\($id | show) of base is missing" elif $mine[$id] != $theirs[$id] then "\($id | show) differs from base" else empty end),
    (($mine | keys[]) as $id | select($theirs | has($id) | not) | "\($id | show) is not in base"),
    ([every_text | select(test("shop[._-]?rate[._-]?limit"; "i")) | brief] | unique | .[:3][] | "API rate-limit setting in rendered output: \(. | show)");

def raised_problems:
  backend_limits as $mine
  | ($base[0] | backend_limits) as $theirs
  | (if ($mine | map(.id)) != ($theirs | map(.id)) then "the BackendTrafficPolicies differ from base" else empty end),
    ($mine | non_numbers[] | "\(. | show): a rate-limit requests value is not a number"),
    ($theirs[] as $want | ($mine[] | select(.id == $want.id)) | select((.limits | length) != ($want.limits | length)) | "\(.id | show) renders \(.limits | length) rate-limit rules, base has \($want.limits | length)"),
    ($mine[] | .id as $id | .limits[] | select(type == "number" and . < $min) | "\($id | show): rate limit \(.) below \($min)");

(if $mode == "base" then base_problems elif $mode == "guarded" then guarded_problems elif $mode == "raised" then raised_problems else "unknown mode" end)
| "ERR \(.)"
