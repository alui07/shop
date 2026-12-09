# Checks deploy/kind/calico/kustomization.yaml as parsed JSON (the yaml-probe chart's v1 List of one document): the manifest is a commit, the three images carry equal newTag and a 64-hex digest (E14).
include "k8s-render-lib";
def expected_images: ["quay.io/calico/cni", "quay.io/calico/kube-controllers", "quay.io/calico/node"];

(if (.items | length) == 1 then .items[0] else error("the file must hold exactly one document") end) as $kustomization
| ($kustomization.images // []) as $images
| ($kustomization.resources // []) as $resources
| (
    (if ($resources | length) == 1 and ($resources[0] | type) == "string"
        and ($resources[0] | test("\\Ahttps://raw\\.githubusercontent\\.com/projectcalico/calico/[0-9a-f]{40}/manifests/calico\\.yaml\\z"))
     then empty else "resources must be exactly the Calico manifest at a 40-hex commit" end),
    (if ($images | type) != "array" then "images must be a list"
     elif ([$images[].name] | sort) != expected_images then "images must name exactly \(expected_images | join(", ")), found \([$images[].name | show] | join(", "))"
     else
       ($images[] | . as $image
         | (if ($image | keys | sort) != ["digest", "name", "newTag"] then "\($image.name): keys must be exactly name, newTag and digest" else empty end),
           (if ($image.digest | type) == "string" and ($image.digest | test("\\Asha256:[0-9a-f]{64}\\z")) then empty else "\($image.name): digest must be sha256 and 64 hex" end),
           (if ($image.newTag | type) == "string" and ($image.newTag | test("\\Av[0-9]+\\.[0-9]+\\.[0-9]+\\z")) then empty else "\($image.name): newTag must be a vX.Y.Z version" end)),
       (if ([$images[].newTag] | unique | length) != 1 then "the three newTag values differ: \([$images[].newTag | show] | join(", "))" else empty end)
     end)
  )
| "ERR \(.)"
