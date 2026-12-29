# Helpers for the jq edits of cases.tsv, applied to the parsed render (a v1 List) of an overlay.
def api(f): .items |= map(if .kind == "Deployment" and .metadata.name == "api" then .spec.template.spec.containers[0] |= f else . end);
def api_env($name): api(.env += [{name: $name, value: "true"}]);
