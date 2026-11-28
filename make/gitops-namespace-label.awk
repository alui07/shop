# Succeeds when the rendered core Namespace "shop" (apiVersion: v1, kind: Namespace, metadata.name: shop) carries policy.sigstore.dev/include: "true" under metadata.labels (A48, A52).
# Kustomize renders the stream with 2-space indentation, so the label is a 4-space key of the 2-space labels: block of the top-level metadata: block.
# Top-level keys may come in any order; state resets at "---". A Namespace of another API group or name does not count.
function end_document() { if (is_core && is_namespace && is_shop && labelled) found = 1; is_core = is_namespace = is_shop = labelled = in_metadata = in_labels = 0 }
/^---/ { end_document(); next }
$0 == "apiVersion: v1" { is_core = 1 }
$0 == "kind: Namespace" { is_namespace = 1 }
/^[^ ]/ { in_metadata = ($0 == "metadata:"); in_labels = 0; next }
in_metadata && /^  [^ ]/ { in_labels = ($0 == "  labels:"); if ($0 == "  name: shop") is_shop = 1 }
in_labels && $0 == "    policy.sigstore.dev/include: \"true\"" { labelled = 1 }
END { end_document(); exit !found }
