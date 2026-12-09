# The committed overlays/cloud/kustomization.yaml as parsed JSON (the v1 List of make/yaml-lib.sh parse_single_document),
# run by make/cloud-yaml-tools.sh on every guard run, before and independent of the render (E6, D4):
# only these keys, images exactly {name, newName}, local YAML files.
# Prints "ERR <reason>" per violation. Attacker strings enter messages through show only.
include "k8s-render-lib";
include "cloud-common-lib";

def shop_images: [{name: "shop-api", newName: "ghcr.io/alui07/shop/api"}, {name: "shop-web", newName: "ghcr.io/alui07/shop/web"},
                  {name: "shop-keycloak", newName: "ghcr.io/alui07/shop/keycloak"}];

(.items[0] | obj) as $k
| [(($k | keys) - ["apiVersion", "kind", "namespace", "resources", "images", "patches"] | .[] | "cloud kustomization: key \(. | show) is not allowed (E6)"),
   (if $k.namespace != "shop" then "cloud kustomization: namespace must be shop" else empty end),
   (if ($k.resources | arr | .[0]) != "../../base" then "cloud kustomization: resources must start with ../../base" else empty end),
   ($k.resources | arr | .[1:][] | select((type == "string" and test("\\A[a-z0-9-]+\\.yaml\\z")) | not)
     | "cloud kustomization: resource \(. | tojson | brief | show) must be a YAML file of the overlay folder"),
   (if ($k.images | arr | map(obj | {name, newName})) != shop_images or ($k.images | arr | any(type != "object" or (keys != ["name", "newName"])))
    then "cloud kustomization: images must be exactly {name, newName} for shop-api, shop-web and shop-keycloak under ghcr.io/alui07/shop/ (E6)" else empty end),
   ($k.patches | arr | .[] | select(type != "object" or ((keys - ["patch", "target"]) != []) or (.patch | type) != "string")
     | "cloud kustomization: a patch holds patch and target only: \(. | tojson | brief | show)")]
| unique | .[] | "ERR " + .
