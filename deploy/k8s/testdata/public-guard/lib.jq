# Helpers for the overlay_jq expressions of the case files in cases/: patches appended to overlays/public, which kustomize applies after the components.
def json_patch($kind; $name; $operations): .patches += [{target: {kind: $kind, name: $name}, patch: ($operations | tojson)}];
def replace($kind; $name; $path; $value): json_patch($kind; $name; [{op: "replace", path: $path, value: $value}]);
def add($kind; $name; $path; $value): json_patch($kind; $name; [{op: "add", path: $path, value: $value}]);
def remove($kind; $name; $path): json_patch($kind; $name; [{op: "remove", path: $path}]);
def api_env($name; $value): add("Deployment"; "api"; "/spec/template/spec/containers/0/env/-"; {name: $name, value: $value});
def set_image($name; $image): .images |= map(if .name == $name then . + $image else . end);
