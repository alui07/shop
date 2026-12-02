#!/bin/sh
# Runs in the k8s-tools image against the kind cluster (make admission-check). Probes use kubectl --dry-run=server: the admission webhook runs, nothing is scheduled or pulled.
# Env: COSIGN_IMAGE (a public image with signatures but no shop attestation), UNLISTED_IMAGE (a public image no policy lists), STATIC_IMAGES (as static-images.sh).
set -eu

dir=deploy/admission
THROWAWAY="admission-check-unattested admission-check-wrong-repository admission-check-wrong-subject"
failures=0

cleanup() { kubectl delete clusterimagepolicy $THROWAWAY --ignore-not-found >/dev/null; }
trap cleanup EXIT
cleanup

probe() {
  kubectl -n shop create --dry-run=server -f - 2>&1 <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: admission-probe
spec:
  securityContext: {runAsNonRoot: true, runAsUser: 10001, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: probe
      image: $1
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
YAML
}

fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

expect_admitted() {
  if out=$(probe "$2"); then echo "ok: $1 admitted"; else fail "$1 was denied: $out"; fi
}

# A new policy reaches the webhook within seconds; retry until the expected denial text shows up.
expect_denied() {
  label=$1 image=$2 pattern=$3
  for _ in $(seq 15); do
    if out=$(probe "$image"); then out="admitted"; elif printf '%s' "$out" | grep -q "$pattern"; then
      printf '%s' "$out" | grep -q 'manifest unknown' && { fail "$label: denied because the image is missing, not because of the attestation: $out"; return; }
      echo "ok: $label denied ($pattern)"; return
    fi
    sleep 2
  done
  fail "$label: expected a denial matching '$pattern', got: $out"
}

shop_policy() { sed "s/name: shop-images/name: $1/" "$dir/shop-images.yaml"; }

api_image=$(kubectl kustomize deploy/k8s/overlays/gitops | grep -o 'ghcr.io/alui07/shop/api@sha256:[0-9a-f]*' | sort -u)
[ "$(printf '%s\n' "$api_image" | wc -l)" -eq 1 ] || { echo "expected one api digest in the gitops overlay, got: $api_image" >&2; exit 1; }

expect_admitted "overlay api digest" "$api_image"

for reference in $STATIC_IMAGES $(sed -n 's/^  imageName: //p' deploy/k8s/base/*.yaml | sort -u); do
  expect_admitted "static image $reference" "$reference"
done

shop_policy admission-check-unattested | sed "s#ghcr.io/alui07/shop/\*\*#ghcr.io/sigstore/cosign/**#" | kubectl apply -f - >/dev/null
expect_denied "public image without a shop attestation" "$COSIGN_IMAGE" 'no matching attestations'

shop_policy admission-check-wrong-repository | sed 's#repository:  *"https://github.com/alui07/shop"#repository: "https://github.com/alui07/other"#' | kubectl apply -f - >/dev/null
shop_policy admission-check-wrong-subject | sed 's#subject: https://github.com/alui07/shop/#subject: https://github.com/alui07/other/#' | kubectl apply -f - >/dev/null
expect_denied "api digest, wrong repository in the CUE policy" "$api_image" 'conflicting values'
expect_denied "api digest, wrong subject" "$api_image" 'alui07/other/.github/workflows/supply-chain.yaml'

expect_denied "image no policy lists" "$UNLISTED_IMAGE" 'no matching policies'

running=$(kubectl -n shop get pods -o json | jq -r '.items[].spec | ([.containers[].image] + [(.initContainers // [])[].image])[]' | sort -u)
if printf '%s\n' "$running" | sh "$dir/static-images.sh" check; then echo "ok: every running shop image is covered"; else failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] || { echo "$failures admission check(s) failed" >&2; exit 1; }
echo "admission checks passed"
