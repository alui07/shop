# Helpers for the overlay_jq expressions of the case files in cases/.
def patch($target; $text): .patches += [{target: $target, patch: $text}];
# A strategic-merge patch of one object: $rest holds the YAML lines after metadata.name.
def merge_patch($apiVersion; $kind; $name; $rest):
  patch({kind: $kind, name: $name}; "apiVersion: \($apiVersion)\nkind: \($kind)\nmetadata:\n  name: \($name)\n\($rest)");
def deployment_patch($name; $rest): merge_patch("apps/v1"; "Deployment"; $name; $rest);
def service_patch($name; $rest): merge_patch("v1"; "Service"; $name; $rest);
def set_image($name; $image): .images |= map(if .name == $name then . + $image else . end);
def drop_images_key($key): .images |= map(del(.[$key]));
def hex($digit): "sha256:" + ($digit * 64);
# The text of files/<name> beside this file.
def body($name): $bodies[0][$name] // error("no files/\($name)");
