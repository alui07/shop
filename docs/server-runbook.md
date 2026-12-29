# Public server runbook

How to set up, check, update, rebuild and remove the public server. Why it is built this way: `docs/adr/0018-public-server-and-overlay.md`. Threats: "Public server" in `docs/threat-model.md`.

**Status.** There is no server and no domain yet. Nothing on this page has been run on a real server. What `make public-e2e` proves on a k3s container, and what it cannot prove, is listed in ADR 0018.

`pellandmarsh.<domain>` below is the name you buy. The repository holds the reserved name `pellandmarsh.example.com` until then. `<server>` is the server's address and `<user>` is the login user of the image (`ubuntu` on Oracle's images).

## What you need first

Only you can do these.

1. The Oracle account.
2. A server: `VM.Standard.A1.Flex`, 2 OCPUs, 8 GB, Ubuntu 24.04 Arm, legacy instance metadata endpoints off, your SSH public key. A small x86 Ubuntu 24.04 server also works.
3. A reserved public IPv4 address.
4. The domain.
5. An uptime service account (UptimeRobot, free plan).
6. In the Oracle security list: TCP 80 and 443 from anywhere, TCP 22 from your address range if it is stable, nothing else. No IPv6. NodePort traffic does not pass the host's `INPUT` rules, so this list is the outer gate for ports 80 and 443.
7. In the GitHub repository settings: `gitops-verify` and `public-e2e` are required checks on `main`. `gitops-verify` matters most: the server has no admission control, so it is the only check of signatures before an image runs. Also tick "Require branches to be up to date before merging" on the `main` ruleset: a pull request checked before the public guard existed keeps a green check that never ran it (R91).

## Set the hostname

Argo CD reads this public repository, so the name is committed. It becomes public anyway through DNS and certificate logs.

In one pull request, replace `pellandmarsh.example.com` with the real name in:

- `deploy/k8s/components/public/` (every file that holds it, including the owner user in `keycloak/shop-users-0.json`)
- `deploy/server/certificate.yaml`
- `tests/e2e/public/env.ts` and `tests/e2e/public/client-addresses.sh`

Then run `make public-guard-expected-update`, review the diff of `make/public-render.expected.json`, and run `make k8s-public-guard public-guard-test`. A fixture in `deploy/k8s/testdata/public-guard/` may name the old host and need the same change. Merge the pull request before you touch the server.

Then point DNS at the server: one A record for `pellandmarsh.<domain>`, no AAAA record. The per-IP limits match IPv4 only.

## First setup

Log in and keep that session open until a second login works, because the script turns password and root logins off.

```
git clone https://github.com/alui07/shop.git
cd shop
sudo sh deploy/server/host.sh
```

Clone into the login user's home folder. The SSH command below expects `shop/` there.

`host.sh` installs updates with a reboot at 11:00 UTC when one is needed, sets SSH to keys only, installs the firewall rules (pods reach only the Kubernetes API port on the server, and new inbound IPv6, SSH too, is rejected), and installs k3s and Helm at the pinned versions. It is safe to run again.

If `platform.sh` is interrupted, run it again: it recovers a half-finished release. If it says another run is still going, wait for that one.

Then install the platform with a **staging** certificate. Staging certificates are not trusted by browsers, and Let's Encrypt limits are generous there, so failed tries cost nothing.

```
sudo sh deploy/server/platform.sh --issuer staging
sudo sh deploy/server/platform.sh --application
```

The first command installs Envoy Gateway, CloudNativePG, cert-manager, Argo CD and the Secrets. The second lets Argo CD deploy `deploy/k8s/overlays/public` from `main`. Both refuse a checkout with uncommitted changes or a commit that is not on `origin/main`, and the `example.com` hostname.

Watch the first deployment. Keycloak can take several minutes on two CPUs.

```
sudo kubectl -n argocd get application shop
sudo kubectl -n shop get pods
sudo kubectl -n shop get certificate shop
```

When the databases and the API are ready, add stock once, then check:

```
sudo sh deploy/server/seed-stock.sh
sudo sh deploy/server/platform.sh --check
```

`seed-stock.sh` sets 5,000 units on products whose stock row was never changed, so it keeps sales and admin edits. Demos are on from the first deployment, and a product that sold before this step keeps its seed stock (10 to 50 units), less what was sold, so run it before anyone else uses the site. The 5,000 units are what stops demos from selling a product out.

If the certificate does not become ready, run `sudo kubectl -n shop describe challenge`. cert-manager first checks the challenge URL itself. If the server cannot reach its own public address, add the name to CoreDNS (a `coredns-custom` ConfigMap in `kube-system`). If that fails too, the fallback is DNS-01, which needs new issuer files and a DNS token on the server. Neither has been tried.

### Check from outside

Run these from a machine outside the server's network. With the staging certificate, add `-k` to the `https` calls.

```
H=pellandmarsh.<domain>
curl -sI "http://$H/"            # 301 to https
curl -sI "https://$H/"           # 200, with Strict-Transport-Security
for p in /admin /api/admin/products '/api/%61dmin/products' '/api//admin/products' \
         /api/payments/webhook /oauth2/authorization/keycloak /realms/shop; do
  curl -s --path-as-is -o /dev/null -w "$p %{http_code}\n" "https://$H$p"   # 404
done
for port in 6443 8089 10250; do nc -zv -w 3 "$H" "$port"; done   # all fail
```

Only 80, 443 and perhaps 22 may answer.

Check the demo: open the site, press "Try the demo", buy something, pay on the fake payment page and see the email preview. The registration page is Keycloak's and is closed; you can see it only through the tunnel.

Check that Envoy sees real client addresses: open the site from two networks, then look for two different addresses. The limit of 10 demos an hour per address depends on this: if every visitor showed one address, the whole site would share those 10.

```
sudo kubectl -n envoy-gateway-system logs -l gateway.envoyproxy.io/owning-gateway-name=shop -c envoy --tail=50
```

Check the firewall from a pod without a policy. Use the `VALKEY_IMAGE` value from `deploy/versions.mk` as `<image>`.

```
sudo kubectl run fwprobe --image=<image> --restart=Never --command -- sleep 600
sudo kubectl wait --for=condition=Ready pod/fwprobe
sudo kubectl exec fwprobe -- nslookup github.com                 # resolves
sudo kubectl exec fwprobe -- nc -z -w 5 169.254.169.254 80       # fails
sudo kubectl exec fwprobe -- nc -z -w 5 169.254.0.2 3260         # fails
sudo kubectl exec fwprobe -- nc -z -w 5 <server private IP> 10250  # fails
sudo kubectl delete pod fwprobe
```

Repeat the four checks from a pod with a policy (`sudo kubectl -n shop exec deploy/api -c api -- ...`), then once more after a reboot, and after running `host.sh` a second time.

Then check the private side (next section), and merge one Deploy pull request and watch it reach the server by itself.

### Switch to the production certificate

Only after the staging certificate was issued and the checks passed:

```
sudo sh deploy/server/platform.sh --issuer production
sudo kubectl -n shop get certificate shop
```

The script waits for the account at the production issuer, then deletes the staging certificate so that a new one is issued. HTTPS fails until it is ready. Run the outside checks again without `-k`.

### After the first setup

- Reboot once (`sudo reboot`), time it, and run the checks under "After a reboot".
- Rebuild once from nothing and time it.
- Add an uptime check on `https://pellandmarsh.<domain>/api/status` every 5 minutes with email alerts, and certificate expiry if the plan has it. Test it by stopping the API.
- After a day, read memory use. Oracle may reclaim a server when, over 7 days, CPU, network and memory use all stay under 20% (memory: 1.6 GB of 8 GB).
- Remove the single-manifest branch from `verify-images`, once both overlays hold two-platform indexes (`docs/adr/0014-supply-chain-and-gitops.md`).
- **Do not link the site publicly** until the demo sign-in works on the server with stock seeded, and the scan gate fix and the Keycloak upgrade are live. After a Keycloak upgrade, check that registration is still closed.

## Your private side

The shop's admin pages, sign-in, Argo CD and Mailpit are not on the internet. You reach them through SSH. You sign in from the `/admin` page; the other pages offer the demo instead of "Sign in". No Keycloak admin console is served: users and settings change through the realm files in the repository.

**1. Open the tunnel.** On your own machine, ask the server for the tunnel command:

```
ssh -t <user>@<server> sudo sh shop/deploy/server/admin-tunnel.sh <user>@<server>
```

It prints one `ssh -N -L ...` command. Run that and leave it running; it shows no output. The addresses in it stay the same, so you can keep the command. Ask again only if the tunnel opens but a page does not answer, for example after a rebuild.

The local ports must be free. A local kind cluster (8089), `make dev` (8025) or `make public-up` (8443) already uses one of them.

**2. Open a separate Chrome profile** that maps the shop's name to the tunnel. The ports are explicit: a rule without `:443` would also catch `:8089`.

```
google-chrome --user-data-dir="$HOME/.chrome-shop-admin" --host-resolver-rules="MAP pellandmarsh.<domain>:443 127.0.0.1:8443, MAP pellandmarsh.<domain>:8089 127.0.0.1:8089" https://pellandmarsh.<domain>/admin
```

On Windows, in PowerShell:

```
& "$env:ProgramFiles\Google\Chrome\Application\chrome.exe" --user-data-dir="$env:LOCALAPPDATA\shop-admin-chrome" --host-resolver-rules="MAP pellandmarsh.<domain>:443 127.0.0.1:8443, MAP pellandmarsh.<domain>:8089 127.0.0.1:8089" https://pellandmarsh.<domain>/admin
```

Use this profile only for the private side. Argo CD is at http://127.0.0.1:8080 (anonymous, read-only) and Mailpit at http://127.0.0.1:8025.

**3. Read your password.** The user name is `owner@pellandmarsh.<domain>`. This prints the password to your terminal, so run it where nobody records or watches.

```
ssh -t <user>@<server> "sudo kubectl -n shop get secret keycloak-owner -o go-template='{{.data.SHOP_OWNER_PASSWORD | base64decode}}{{println}}'"
```

`platform.sh` generated it on the server. It is in no file or repository.

## Demos: stop them or change the limits

Visitors get a demo account without signing in (`docs/adr/0017-demo-sign-in.md`). The settings are environment variables of the `api` container. Argo CD reverts edits made on the server, so change them in Git:

1. In `deploy/k8s/components/public/kustomization.yaml`, add or edit the variable in the `env` list of `api`.
2. Run `make public-guard-expected-update`, review the diff of `make/public-render.expected.json`, then run `make k8s-public-guard public-guard-test`.
3. Merge the pull request. Argo CD restarts the API with the new value.

| To | Set on `api` |
|---|---|
| Stop new demos | `SHOP_DEMO_MAX_ACTIVE: '0'` |
| Allow fewer or more demos at once (100) | `SHOP_DEMO_MAX_ACTIVE` |
| Change starts per address per hour (10) | `SHOP_DEMO_MAX_PER_ADDRESS_PER_HOUR` |
| Change how long a demo lasts (`30m`) or when it is removed (`60m` after the end) | `SHOP_DEMO_DURATION`, `SHOP_DEMO_CLEANUP_DELAY` |
| Change orders per demo (3) or units of a product in unpaid orders (3 here) | `SHOP_CHECKOUT_MAX_ORDERS_PER_DEMO`, `SHOP_CHECKOUT_MAX_RESERVED_PER_PRODUCT` |

With new demos stopped, the button stays and answers "All demos are in use", and running demos go on until they end. `SHOP_DEMO_ENABLED=false` is not an option here: the public guard requires `true`. Raising the number of demos, their length, the clean-up delay or a checkout cap raises how much stock demos can hold or take at once; ADR 0017 has the sum for the 5,000 units.

Envoy also limits `POST /api/demo` to 10 a minute per address. That rule is in `deploy/k8s/base/limits.yaml`, which every stack shares.

If demos are not removed, the API log has a warning "Demo account ... could not be removed"; there is no alert.

## When to run `platform.sh --check`

Argo CD updates only what is in `overlays/public`. It does not update k3s, Helm, Envoy Gateway, CloudNativePG, cert-manager, Argo CD itself or the files in `deploy/server`. `--check` compares what runs with the checkout, lists drift, probes one allowed and one denied connection, and fails on any port exposed beyond 80 and 443.

Run it:

- after a reboot,
- once a month,
- after any merge that changes the server's pins in `deploy/versions.mk`, `deploy/server`, `deploy/gitops`, a values file or GatewayClass in `deploy/kind`, `deploy/k8s/base/namespace.yaml` or `deploy/k8s/components/public/envoy-proxy.yaml`.

```
cd shop && git pull
sudo sh deploy/server/platform.sh --check
```

To apply what it reports, after such a merge:

```
cd shop && git pull
sudo sh deploy/server/host.sh
sudo sh deploy/server/platform.sh --issuer production
sudo sh deploy/server/platform.sh --check
```

Run `host.sh` first whenever a k3s or Helm pin, `host.sh`, `host-firewall.sh` or `k3s-config.yaml` changed. `--check` does not look at the host: it cannot tell whether you ran it. Run `--application` again if `deploy/gitops/application.yaml` changed. A k3s change restarts k3s, so the site is down for a short time.

## Changes and releases

Argo CD applies `overlays/public` from `main`. **A manifest change reaches the server when the code merges, before the new images.** The image digests change later, when you merge the Deploy pull request. So every manifest change must also work with the images already running. If it does not, split it into two changes.

Release and rollback: `docs/release-and-rollback.md`.

## After a reboot

Security updates may reboot the server at 11:00 UTC. To reboot by hand: `sudo reboot`. Then:

```
sudo kubectl -n shop get pods
sudo sh shop/deploy/server/platform.sh --check
curl -s https://pellandmarsh.<domain>/api/status    # from your own machine
```

A restart signs everyone out, because Valkey keeps no data. Demos cut off this way still count: against the 100 until their end time, and against the address for an hour.

## Rebuild

Data and secrets are new each time. Nothing on the server is backed up.

1. Create a new server as under "What you need first".
2. Move the reserved public IP to it. The DNS record then needs no change. The certificate cannot be issued before the name reaches the new server.
3. Follow "First setup", staging first, then production.
4. Read the new owner password.
5. Delete the old server.

Do not rebuild many times in a row with the production issuer: Let's Encrypt limits how often it issues for one name.

## Teardown

Do this also when Oracle reclaims the server.

1. **Remove the DNS record first.** A record that points at an address you no longer hold can end up serving someone else's site under your name.
2. Wait for the record's TTL.
3. Delete the server, then release the reserved IP.
4. Remove the uptime check.

## Access logs

The database holds a demo visitor's address for about an hour. The access log keeps it longer, as below.

Envoy writes one line per request to the container log: time, method, path without the query string, status, sizes, client address (`X-Forwarded-For`), user agent and host. The addresses are personal data.

Retention is by size, not by time. `k3s-config.yaml` sets no log options, so the kubelet defaults apply: 10 MiB per file and 5 files per container. Old lines are dropped when the files rotate, and all lines go when the pod is deleted. A quiet site keeps them for a long time. Nothing ships them off the server.

```
sudo kubectl -n envoy-gateway-system logs -l gateway.envoyproxy.io/owning-gateway-name=shop -c envoy --since=1h
```
