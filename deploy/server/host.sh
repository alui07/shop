#!/bin/sh
# Prepares a fresh Ubuntu 24.04 server: updates, SSH, firewall, k3s and Helm. Safe to run again, also after a pin changed. Run as root from a clone of the repository: sudo sh deploy/server/host.sh
set -eu

die() { echo "host.sh: $1" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"
# shellcheck source=/dev/null
[ "$(. /etc/os-release && echo "$ID $VERSION_ID")" = "ubuntu 24.04" ] || die "written for Ubuntu 24.04"
server=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
pin() {
	value=$(sed -n "s/^$1 := //p" "$server/../versions.mk")
	[ -n "$value" ] || die "no pin $1 in deploy/versions.mk"
	printf '%s\n' "$value"
}

case $(uname -m) in
aarch64) arch=arm64 k3s_asset=k3s-arm64 k3s_sha=$(pin K3S_ARM64_SHA256) helm_sha=$(pin HELM_ARM64_SHA256) ;;
x86_64) arch=amd64 k3s_asset=k3s k3s_sha=$(pin K3S_AMD64_SHA256) helm_sha=$(pin HELM_AMD64_SHA256) ;;
*) die "unsupported architecture $(uname -m)" ;;
esac
image=$(pin K3S_IMAGE)
tag=${image#*:}
tag=${tag%@*}
k3s_version=${tag%-k3s*}+k3s${tag##*-k3s}
helm_version=$(pin HELM_VERSION)

# Turning password logins off without a key would lock the owner out.
owner_home=$(getent passwd "${SUDO_USER:-}" | cut -d: -f6)
[ -n "$owner_home" ] && [ -s "$owner_home/.ssh/authorized_keys" ] || die "run through sudo from a user that has an SSH key in authorized_keys"

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -qy unattended-upgrades iptables git curl
timedatectl set-timezone Etc/UTC
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' >/etc/apt/apt.conf.d/20auto-upgrades
printf 'Unattended-Upgrade::Automatic-Reboot "true";\nUnattended-Upgrade::Automatic-Reboot-Time "11:00";\n' >/etc/apt/apt.conf.d/52shop-reboot

# sshd takes the first value it reads, so this file must sort before cloud-init's.
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin no\n' >/etc/ssh/sshd_config.d/00-shop.conf
mkdir -p /run/sshd
sshd -t
systemctl try-reload-or-restart ssh

install -m 755 "$server/host-firewall.sh" /usr/local/sbin/shop-host-firewall
cat >/etc/systemd/system/shop-firewall.service <<'UNIT'
[Unit]
Description=Shop firewall rules
After=netfilter-persistent.service
Before=k3s.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/shop-host-firewall
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable shop-firewall.service
systemctl restart shop-firewall.service

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
download() {
	curl -fsSL --proto '=https' --retry 8 --retry-delay 5 -o "$work/$2" "$1"
	echo "$3  $work/$2" | sha256sum -c - >/dev/null || die "$2 does not match its pinned sha256"
}
release=https://github.com/k3s-io/k3s
download "$release/releases/download/$k3s_version/$k3s_asset" k3s "$k3s_sha"
download "https://raw.githubusercontent.com/k3s-io/k3s/$k3s_version/install.sh" install.sh "$(pin K3S_INSTALL_SHA256)"
download "https://get.helm.sh/helm-$helm_version-linux-$arch.tar.gz" helm.tar.gz "$helm_sha"
tar -xzf "$work/helm.tar.gz" -C "$work" "linux-$arch/helm"
install -m 755 "$work/linux-$arch/helm" /usr/local/bin/helm

# Files are written only when they differ, so their times say when they last changed.
cmp -s "$server/k3s-config.yaml" /etc/rancher/k3s/config.yaml || install -D -m 600 "$server/k3s-config.yaml" /etc/rancher/k3s/config.yaml
cmp -s "$work/k3s" /usr/local/bin/k3s || install -m 755 "$work/k3s" /usr/local/bin/k3s
INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_SKIP_START=true INSTALL_K3S_EXEC=server sh "$work/install.sh"

# The installer starts k3s only when it changed something itself, and never for a changed config. Deciding from the running
# process instead also finishes a run that stopped halfway.
running_is_current() {
	systemctl is-active --quiet k3s || return 1
	started=$(date -d "$(systemctl show k3s --property ExecMainStartTimestamp --value)" +%s)
	[ "$(stat -c %Y /usr/local/bin/k3s)" -lt "$started" ] && [ "$(stat -c %Y /etc/rancher/k3s/config.yaml)" -lt "$started" ]
}
running_is_current || systemctl restart k3s

echo "host.sh: done. Next: sudo sh deploy/server/platform.sh --issuer staging"
