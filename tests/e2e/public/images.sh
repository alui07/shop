#!/bin/sh
# Every image the repo installs runs by digest. kube-system holds only what k3s ships.
# With PUBLIC_IMAGES=local the three shop images are the :dev builds, which have no registry digest.
# Run from the repo root in the k8s tools container (kubectl on PATH, KUBECONFIG set).
set -u

mode=${PUBLIC_IMAGES:-published}
case $mode in
  local) allowed='^(docker\.io/)?shop/(api|web|keycloak):dev$' ;;
  published) allowed='^$' ;;
  *) echo "FAIL unknown PUBLIC_IMAGES $mode"; exit 1 ;;
esac

pods=$(kubectl get pods -A -l '!shop.dev/netpol-probe' -o json) || { echo "FAIL could not list pods"; exit 1; }
images=$(printf '%s' "$pods" | jq -r '
  .items[] | select(.metadata.namespace != "kube-system")
  | "\(.metadata.namespace)/\(.metadata.name)" as $pod
  | (.spec.initContainers // []) + .spec.containers | .[] | "\($pod) \(.image)"
') || { echo "FAIL could not read the pod images"; exit 1; }
[ -n "$images" ] || { echo "FAIL no pod images found"; exit 1; }

problems=$(printf '%s\n' "$images" | while read -r pod image; do
  printf '%s\n' "$image" | grep -Eq '@sha256:[0-9a-f]{64}$' && continue
  printf '%s\n' "$image" | grep -Eq "$allowed" && continue
  echo "FAIL $pod runs $image without a digest"
done)
if [ -n "$problems" ]; then
  echo "$problems"
  exit 1
fi
echo "ok: every installed image runs by digest ($mode)"
