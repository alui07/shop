# Checks the values Helm's own loader builds from deploy/gitops/argocd-values.yaml (make argocd-values-json; brief amendments M57, M62).
# Prints "ERR <reason>" per violation.
# The chart runs tpl over several values (extraObjects, *.extraContainers, *.initContainers, ingress and listenerset hosts, global.domain, configs.cm.url and
# configs.cm.statusbadge.url, redis-ha settings), so any string value or mapping key with a template delimiter fails, at any depth. The top-level allow-list is defence in depth:
# configs and server stay allowed and reach tpl too, so the delimiter scan is the control. Metrics, ServiceMonitor and PrometheusRule toggles render differently with .Capabilities, so they are refused.
def allowed_top_level: ["global", "dex", "notifications", "applicationSet", "configs", "controller", "repoServer", "server", "redis", "redisSecretInit"];
def delimiter: "\\{\\{|\\}\\}";
def monitoring_keys: ["metrics", "serviceMonitor", "prometheusRule"];

(keys - allowed_top_level | .[] | "top-level key not allowed: \(tojson) (allowed: \(allowed_top_level | join(", ")))"),
([.. | strings, (objects | keys[])] | .[] | select(test(delimiter)) | "contains '{{' or '}}' (the values must not hold templates: tpl renders them at install): \(tojson)"),
([paths | select(any(.[]; type == "string" and (. as $key | monitoring_keys | index($key) != null)))] | .[] | "metrics, ServiceMonitor and PrometheusRule settings are not allowed: \(map(tostring) | join("."))")
| "ERR " + .
