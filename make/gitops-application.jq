# Checks deploy/gitops/application.yaml as parsed JSON (the v1 List of make gitops-yaml-json; brief amendments R5, M9, M58).
# $path (optional) is the source path to require: overlays/gitops, the committed file, or overlays/public, as deploy/server/platform.sh patches it.
# Argo CD renders the overlay with exactly two kustomize patches that delete Namespace shop and EnvoyProxy shop-proxy; nothing else may steer the render.
# Prints "ERR <reason>" per violation.
def patches_expected: [
  {target: {kind: "Namespace", name: "shop"}, patch: "$patch: delete\napiVersion: v1\nkind: Namespace\nmetadata:\n  name: shop"},
  {target: {group: "gateway.envoyproxy.io", kind: "EnvoyProxy", name: "shop-proxy"}, patch: "$patch: delete\napiVersion: gateway.envoyproxy.io/v1alpha1\nkind: EnvoyProxy\nmetadata:\n  name: shop-proxy"}
];
def sync_policy_expected: {
  automated: {prune: true, selfHeal: true},
  syncOptions: ["ServerSideApply=true", "CreateNamespace=false"],
  retry: {limit: 10, backoff: {duration: "10s", factor: 2, maxDuration: "3m"}}
};
def overlay_paths: ["deploy/k8s/overlays/gitops", "deploy/k8s/overlays/public"];
def source_path: ($ARGS.named.path // overlay_paths[0]) | if IN(overlay_paths[]) then . else error("path not allowed") end;
def show: if type == "string" and test("\\A[A-Za-z0-9._/:@=,+ -]*\\z") then . else tojson end;
def at($path): try getpath($path) catch null;
def only_keys($where; $allowed): if type == "object" then (keys - $allowed | .[] | "\($where) key not allowed: \(. | show)") else "\($where) must be a mapping" end;
def want($path; $expected): if at($path) == $expected then empty else "\($path | join(".")) must be \($expected | if type == "string" then . else tojson end), found \(at($path) | tojson)" end;

(.items // []) as $objects
| (if ($objects | length) == 1 then $objects[0] else null end) as $app
| if $app == null then "ERR the file must hold exactly one Application, found \($objects | length) objects"
  else $app | (
    only_keys("top-level"; ["apiVersion", "kind", "metadata", "spec"]),
    want(["apiVersion"]; "argoproj.io/v1alpha1"),
    want(["kind"]; "Application"),
    (.metadata | only_keys("metadata"; ["name", "namespace", "annotations", "finalizers"])),
    want(["metadata", "name"]; "shop"),
    want(["metadata", "namespace"]; "argocd"),
    (at(["metadata", "annotations"]) // {} | only_keys("metadata.annotations"; ["argocd.argoproj.io/compare-options"])),
    (if has("metadata") and (.metadata | has("finalizers")) and .metadata.finalizers != ["resources-finalizer.argocd.argoproj.io"] then "metadata.finalizers must be exactly resources-finalizer.argocd.argoproj.io" else empty end),
    (.spec | only_keys("spec"; ["project", "source", "destination", "syncPolicy", "revisionHistoryLimit"])),
    want(["spec", "project"]; "shop"),
    (at(["spec", "source"]) | only_keys("spec.source"; ["repoURL", "targetRevision", "path", "kustomize"])),
    want(["spec", "source", "repoURL"]; "https://github.com/alui07/shop.git"),
    want(["spec", "source", "targetRevision"]; "refs/heads/main"),
    want(["spec", "source", "path"]; source_path),
    (at(["spec", "source", "kustomize"]) | only_keys("spec.source.kustomize"; ["patches"])),
    (if at(["spec", "source", "kustomize", "patches"]) == patches_expected then empty else "spec.source.kustomize.patches must be exactly the two deletes of Namespace shop and EnvoyProxy shop-proxy" end),
    (at(["spec", "destination"]) | only_keys("spec.destination"; ["server", "namespace"])),
    want(["spec", "destination", "server"]; "https://kubernetes.default.svc"),
    want(["spec", "destination", "namespace"]; "shop"),
    (if at(["spec", "syncPolicy"]) == sync_policy_expected then empty else "spec.syncPolicy must be exactly the block of deploy/gitops/application.yaml (automated prune and selfHeal, ServerSideApply=true, CreateNamespace=false, retry)" end),
    (if at(["spec", "revisionHistoryLimit"]) | . == null or type == "number" then empty else "spec.revisionHistoryLimit must be a number" end)
  ) | "ERR " + .
  end
