# Checks the parsed render (a v1 List) of an overlay that must not enable load-test session minting, and that it keeps the front door's /api/loadtest not-found rule (brief D4, T8, T9, T16).
# Prints "ERR <reason>" per violation. The rules are those of the awk files this replaces; every "anywhere" rule scans every key and every string value at any depth, and line-anchored rules scan the lines of each string.
# Argument $overlay names the overlay: only public may mention demo sign-in or name other Spring config (make/public-workload-lib.jq closes its env).
# loadtest* overlays get those rules and spring_json alone.
# Attacker strings enter messages through show only; regexes are anchored with \A and \z (jq's $ matches before a final newline).
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def brief: if type == "string" and length > 120 then .[:120] + "..." else . end;
def keys_everywhere: .. | objects | keys[];
def every_text: keys_everywhere, (.. | strings);
def text_lines: (.. | strings | split("\n")[]);
def strings_at: . as $doc | [paths(type == "string") as $path | {path: $path, text: ($doc | getpath($path))}][];
def listed(problem; matches): [matches | select(.) | brief] | unique | .[:3][] | "\(problem): \(. | show)";

# The one place the exact path and header-strip texts may appear: HTTPRoute path match values and requestHeaderModifier.remove lists.
def allowed_loadtest_text:
  (.text == "/api/loadtest" and .path[-1] == "value" and .path[-2] == "path")
  or (.text == "Shop-Loadtest-Token" and (.path[-1] | type) == "number" and .path[-2] == "remove");

# Any case-insensitive "loadtest" in any key or string, except the allowed texts above.
def loadtest_text: listed("loadtest in rendered output";
  (keys_everywhere | select(test("loadtest"; "i"))),
  (strings_at | select(.text | test("loadtest"; "i")) | select(allowed_loadtest_text | not) | .text));

# The path value /api/loadtest appears once: a second rule on that path fails.
def second_path_value:
  [strings_at | select(.text == "/api/loadtest" and .path[-1] == "value" and .path[-2] == "path")] | length
  | select(. > 1) | "\(.) /api/loadtest path values in the render, expected one";

# Kubernetes dependent-variable expansion other than $(POD_NAME), which could assemble the word from parts.
def expansions: listed("dependent-variable expansion"; every_text | match("\\$\\([^)]*\\)"; "g").string | select(. != "$(POD_NAME)"));

# spring.application.json in any spelling (. _ -) can carry the profile outside the scanned word.
def spring_json: listed("spring.application.json in rendered output"; every_text | select(test("spring[._-]*application[._-]*json"; "i")));

# A backslash-u escape can hide a word from the scan or be decoded later by Spring.
def unicode_escape: listed("\\u escape in rendered output"; every_text | select(contains("\\u")));

# ${...} placeholders in a value: Spring resolves them from other properties. Only value fields are checked: the real renders carry legitimate ${...} in Keycloak args and realm JSON.
def placeholder: listed("placeholder in a rendered value";
  (.. | objects | select(has("value")) | .value | strings | select(contains("${"))),
  (text_lines | select(test("\\A\\s*(- )?value:\\s.*\\$\\{"))));

# binaryData and envFrom carry values the render shows only encoded or by reference. No overlay uses envFrom; add an allowance here before one does.
def key_or_line(name): (keys_everywhere | select(. == name)), (text_lines | select(test("\\A\\s*(- )?\(name):")));
def binary_data: listed("binaryData in rendered output"; key_or_line("binaryData"));
def env_from: listed("envFrom in rendered output"; key_or_line("envFrom"));

# type: RegularExpression path matches could build the /api/loadtest path from a pattern (the real renders have none).
def regex_match: listed("RegularExpression match in rendered output";
  (.. | objects | select(.type == "RegularExpression") | "type: RegularExpression"),
  (text_lines | select(test("\\A\\s*(- )?type:\\s*RegularExpression\\s*\\z"))));

# The not-found rule: exactly one PathPrefix /api/loadtest match with no method, headers or queryParams, an ExtensionRef filter to HTTPRouteFilter not-found, and no backendRefs.
def notfound_rule:
  type == "object"
  and (.matches | type == "array" and length == 1)
  and (.matches[0] | type == "object" and keys == ["path"] and .path == {type: "PathPrefix", value: "/api/loadtest"})
  and (has("backendRefs") | not)
  and ([.filters | arrays | .[] | select(type == "object" and .type == "ExtensionRef" and (.extensionRef | type) == "object"
        and .extensionRef.group == "gateway.envoyproxy.io" and .extensionRef.kind == "HTTPRouteFilter" and .extensionRef.name == "not-found")] | length) >= 1;
def shop_routes: [.items[] | select(.kind == "HTTPRoute" and .metadata.name == "shop")];
def notfound_problems:
  shop_routes as $routes
  | if ($routes | length) > 1 then "more than one HTTPRoute named shop"
    elif ([$routes[] | select(.metadata.namespace == "shop" and (.spec | type) == "object" and (.spec.rules | type) == "array" and ([.spec.rules[] | select(notfound_rule)] | length) >= 1)] | length) == 0
    then "no rule in HTTPRoute shop (namespace shop) sends the PathPrefix /api/loadtest (no method) to the not-found ExtensionRef filter"
    else empty end;

# The demo switch written flat (shop.demo.enabled with any . _ - between the words, or none), in any key or string. The two ways to set it
# nested are refused as such: spring_json and spring_config. Not seen here: a file mounted where Spring looks by default (./config/ of the working
# directory).
def demo_setting: listed("demo sign-in setting outside overlays/public";
  every_text | select(test("shop[._-]*demo[._-]*enabled"; "i")));

def spring_config: listed("spring.config setting in rendered output"; every_text | select(test("spring[._-]*config"; "i")));

def loadtest_problems:
  loadtest_text, second_path_value, expansions, unicode_escape, placeholder, binary_data, env_from, regex_match, notfound_problems;

[spring_json,
 (if $overlay == "public" then empty else demo_setting, spring_config end),
 (if $overlay | startswith("loadtest") then empty else loadtest_problems end)] | .[] | "ERR \(.)"
