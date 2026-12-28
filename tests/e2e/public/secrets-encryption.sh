#!/bin/sh
# k3s encrypts Secrets at rest (A6). Needs the Docker CLI and socket: the status comes from k3s inside the node container.
set -u

node=${E2E_PUBLIC_NODE:-shop-public}
status=$(docker exec "$node" k3s secrets-encrypt status) || { echo "FAIL could not read the encryption status"; exit 1; }
if ! printf '%s\n' "$status" | grep -qx 'Encryption Status: Enabled'; then
  echo "FAIL Secrets are not encrypted at rest:"
  printf '%s\n' "$status" | head -n 1
  exit 1
fi
echo "ok: Secrets are encrypted at rest"
