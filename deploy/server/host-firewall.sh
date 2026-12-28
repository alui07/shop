#!/bin/sh
# The server's firewall rules, in own chains so a re-run never flushes k3s's rules. Run by host.sh, at every boot, and by make public-e2e in the k3s container.
# SHOP_FIREWALL_EXTRA_TCP_PORTS opens more ports; only the local proof sets it, because its tools reach the API server over the network.
set -eu

pods=10.244.0.0/16

extra=
for port in ${SHOP_FIREWALL_EXTRA_TCP_PORTS:-}; do
	extra="$extra-A SHOP-INPUT -p tcp --dport $port -j ACCEPT
"
done

# Pods reach only the API server on the host. This sits in mangle INPUT because kube-router accepts what a pod's NetworkPolicy
# allows in filter INPUT, ahead of any appended rule.
# 169.254.169.254 is also Oracle's DNS resolver, so port 53 passes. The drop sits in raw PREROUTING because k3s accepts forwarded pod traffic before an appended FORWARD rule.
iptables-restore -w --noflush <<RULES
*raw
:SHOP-METADATA - [0:0]
-A SHOP-METADATA -d 169.254.169.254/32 -p udp --dport 53 -j RETURN
-A SHOP-METADATA -d 169.254.169.254/32 -p tcp --dport 53 -j RETURN
-A SHOP-METADATA -j DROP
COMMIT
*mangle
:SHOP-PODS - [0:0]
-A SHOP-PODS -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
-A SHOP-PODS -p tcp --dport 6443 -j RETURN
-A SHOP-PODS -j DROP
COMMIT
*filter
:SHOP-INPUT - [0:0]
-A SHOP-INPUT -i lo -j ACCEPT
-A SHOP-INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A SHOP-INPUT -p icmp -j ACCEPT
-A SHOP-INPUT -p tcp --dport 22 -j ACCEPT
-A SHOP-INPUT -s $pods -p tcp --dport 6443 -j ACCEPT
${extra}-A SHOP-INPUT -j REJECT --reject-with icmp-host-prohibited
COMMIT
RULES

iptables -w -t raw -C PREROUTING -s $pods -d 169.254.0.0/16 -j SHOP-METADATA 2>/dev/null ||
	iptables -w -t raw -I PREROUTING -s $pods -d 169.254.0.0/16 -j SHOP-METADATA
iptables -w -t mangle -C INPUT -s $pods -j SHOP-PODS 2>/dev/null ||
	iptables -w -t mangle -I INPUT -s $pods -j SHOP-PODS
iptables -w -C INPUT -j SHOP-INPUT 2>/dev/null || iptables -w -A INPUT -j SHOP-INPUT

# Oracle's images end INPUT and FORWARD with a reject that breaks pod traffic. Their OUTPUT rules (boot disk endpoints for root only) stay.
for chain in INPUT FORWARD; do
	while iptables -w -C "$chain" -j REJECT --reject-with icmp-host-prohibited 2>/dev/null; do
		iptables -w -D "$chain" -j REJECT --reject-with icmp-host-prohibited
	done
done

# The network has no IPv6 and the rules above are IPv4 only, so nothing new comes in over it.
if ip6tables -w -S INPUT >/dev/null 2>&1; then
	ip6tables-restore -w --noflush <<RULES
*filter
:SHOP-INPUT - [0:0]
-A SHOP-INPUT -i lo -j ACCEPT
-A SHOP-INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A SHOP-INPUT -p ipv6-icmp -j ACCEPT
-A SHOP-INPUT -j REJECT
COMMIT
RULES
	ip6tables -w -C INPUT -j SHOP-INPUT 2>/dev/null || ip6tables -w -I INPUT -j SHOP-INPUT
else
	echo "host-firewall.sh: ip6tables does not work here; no IPv6 rules" >&2
fi
