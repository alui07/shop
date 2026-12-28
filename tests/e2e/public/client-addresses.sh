#!/bin/sh
# Two clients on the node's network must show as two addresses in the public Envoy's access log, and an X-Forwarded-For
# they send must be ignored. Needs the Docker CLI and socket and kubectl, from the repo root.
set -u

node=${E2E_PUBLIC_NODE:-shop-public}
host=${E2E_PUBLIC_HOST:-pellandmarsh.example.com}
network=$node
spoofed=203.0.113.7
image=$(sed -n 's/^PLAYWRIGHT_IMAGE := //p' deploy/versions.mk)
[ -n "$image" ] || { echo "FAIL no PLAYWRIGHT_IMAGE in deploy/versions.mk"; exit 1; }
clients="$node-client-a $node-client-b"

# shellcheck disable=SC2086
cleanup() { docker rm -f $clients >/dev/null 2>&1; }
trap cleanup EXIT
trap 'exit 130' INT TERM

fail() {
  echo "FAIL $1"
  exit 1
}

request='
const [node, host, agent, forwarded] = process.argv.slice(1);
require("node:https").get(
  { host: node, port: 443, path: "/api/status", servername: host, rejectUnauthorized: false,
    headers: { Host: host, "User-Agent": agent, "X-Forwarded-For": forwarded } },
  (response) => { response.resume(); process.exit(response.statusCode === 200 ? 0 : 1); },
).on("error", () => process.exit(1));'

# Both containers live at the same time, so Docker cannot hand the second one the first one's address.
cleanup
for client in $clients; do
  docker run -d --init --name "$client" --network "$network" "$image" sleep 300 >/dev/null || fail "could not start $client"
done

since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
seen=''
for client in $clients; do
  address=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$network\").IPAddress}}" "$client") \
    || fail "could not read the address of $client"
  [ -n "$address" ] || fail "$client has no address on $network"
  [ "$address" != "$seen" ] || fail "both clients have the address $address"
  seen=$address
  agent="shop-client-probe-$client-$$"
  docker exec "$client" node -e "$request" "$node" "$host" "$agent" "$spoofed" || fail "the request from $client failed"

  line=''
  attempt=0
  while [ -z "$line" ] && [ "$attempt" -lt 30 ]; do
    log=$(kubectl logs -n envoy-gateway-system \
      -l gateway.envoyproxy.io/owning-gateway-name=shop,gateway.envoyproxy.io/owning-gateway-namespace=shop \
      -c envoy --since-time="$since" --tail=-1 --max-log-requests=10) || fail "could not read the Envoy access log"
    line=$(printf '%s\n' "$log" | grep -F "$agent")
    attempt=$((attempt + 1))
    [ -n "$line" ] || sleep 1
  done
  [ -n "$line" ] || fail "the request from $client is not in the Envoy access log"
  # Quoted, so that 172.18.0.2 does not match 172.18.0.20; the X-Forwarded-For field holds exactly the peer.
  printf '%s\n' "$line" | grep -qF "\"$address\"" || fail "Envoy did not log $client under its address $address: $line"
  if printf '%s\n' "$line" | grep -qF "$spoofed"; then fail "the sent X-Forwarded-For reached the access log: $line"; fi
  echo "PASS $client seen as $address, sent X-Forwarded-For ignored"
done
echo "ok: two clients were seen as two addresses"
