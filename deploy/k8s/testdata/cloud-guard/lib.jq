# Helpers for the jq expressions of render-cases.json (edits of the good parsed render, a v1 List) and tree-cases.json (edits of the parsed cloud kustomization).
def at($kind; $name; f): .items |= map(if .kind == $kind and .metadata.name == $name then f else . end);
def pod($dep; f): at("Deployment"; $dep; .spec.template.spec |= f);
def container($dep; $name; f): pod($dep; .containers |= map(if .name == $name then f else . end));
def init($dep; $name; f): pod($dep; .initContainers |= map(if .name == $name then f else . end));
def env_set($name; $value): .env |= map(if .name == $name then .value = $value else . end);
def env_add($entry): .env += [$entry];
def env_del($name): .env |= map(select(.name != $name));
def secret_ref($name; $secret; $key): {name: $name, valueFrom: {secretKeyRef: {name: $secret, key: $key}}};
def drop($kind; $name): .items |= map(select((.kind == $kind and .metadata.name == $name) | not));
def add($object): .items += [$object];
def object($kind; $name): .items[] | select(.kind == $kind and .metadata.name == $name);
def deployment_patch($name; $rest): .patches += [{patch: "apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: \($name)\n\($rest)"}];
def hex($digit): "sha256:" + ($digit * 64);
