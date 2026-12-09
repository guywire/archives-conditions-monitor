#!/usr/bin/env bash
# Phase 0: harden the host and install Docker. Run as root (sudo). Idempotent.
# Usage: sudo LAN_CIDR="<range> [<range> ...]" bash bootstrap.sh <admin-user>
# LAN_CIDR lists every address range allowed to reach SSH (22) and the published ports 1883/3000/8090:
# a private subnet (192.168.1.0/24) and/or public addresses (203.0.113.7/32), separated by spaces or commas.
# Ranges are kept in /etc/archmon/lan-cidrs. To add one later, rerun this script with it, or append it to that file,
# run /usr/local/sbin/archmon-docker-fw, and allow SSH with: ufw allow from <range> to any port 22 proto tcp
set -euo pipefail
ADMIN_USER="${1:?usage: bootstrap.sh <admin-user>}"
LAN_CIDR="${LAN_CIDR:?set LAN_CIDR to the address ranges allowed in, e.g. 192.168.1.0/24 or 203.0.113.7/32}"
CIDRS=$(echo "$LAN_CIDR" | tr ',' ' ')
for net in $CIDRS; do
  echo "$net" | grep -qE '^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?$' || { echo "bad address range: $net" >&2; exit 1; }
done
export DEBIAN_FRONTEND=noninteractive

apt-get update -q
apt-get -y -q full-upgrade
apt-get -y -q install docker.io docker-compose ufw unattended-upgrades fail2ban apparmor openssl git python3 curl

# Automatic security updates
cat >/etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# Unneeded network service
systemctl disable --now rpcbind.service rpcbind.socket 2>/dev/null || true

# Host firewall (covers SSH and anything not published by Docker)
ufw default deny incoming
ufw default allow outgoing
for net in $CIDRS; do ufw allow from "$net" to any port 22 proto tcp; done
ufw --force enable

# Allowed ranges live in one file, shared with pi-wifi.sh
install -d -m 755 /etc/archmon
touch /etc/archmon/lan-cidrs
for net in $CIDRS; do grep -qxF "$net" /etc/archmon/lan-cidrs || echo "$net" >>/etc/archmon/lan-cidrs; done

# Docker-published ports bypass ufw: allow them only from the ranges in /etc/archmon/lan-cidrs.
cat >/usr/local/sbin/archmon-docker-fw <<'EOF'
#!/bin/sh
# Docker-published ports bypass ufw: allow 1883/3000/8090 only from the ranges in /etc/archmon/lan-cidrs
iptables -N DOCKER-USER 2>/dev/null || true
iptables -F DOCKER-USER
iptables -A DOCKER-USER -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A DOCKER-USER -s 172.16.0.0/12 -j RETURN
for net in $(grep -E '^[0-9./]+$' /etc/archmon/lan-cidrs); do iptables -A DOCKER-USER -s "$net" -j RETURN; done
iptables -A DOCKER-USER -p tcp -m conntrack --ctorigdstport 1883 -j DROP
iptables -A DOCKER-USER -p tcp -m conntrack --ctorigdstport 3000 -j DROP
iptables -A DOCKER-USER -p tcp -m conntrack --ctorigdstport 8090 -j DROP
iptables -A DOCKER-USER -j RETURN
EOF
chmod 755 /usr/local/sbin/archmon-docker-fw
cat >/etc/systemd/system/archmon-docker-fw.service <<'EOF'
[Unit]
Description=Archmon: restrict Docker-published ports to LAN
After=docker.service
Requires=docker.service
PartOf=docker.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/archmon-docker-fw
RemainAfterExit=yes
[Install]
WantedBy=docker.service
EOF

# SSH hardening (password login stays ON until the admin confirms their own key works)
cat >/etc/ssh/sshd_config.d/10-archmon.conf <<'EOF'
PermitRootLogin no
MaxAuthTries 4
X11Forwarding no
EOF
systemctl reload ssh

usermod -aG docker "$ADMIN_USER"
systemctl enable --now docker fail2ban
systemctl daemon-reload
systemctl enable --now archmon-docker-fw.service

install -d -o "$ADMIN_USER" -g "$ADMIN_USER" -m 750 /opt/archmon
echo "Allowed in (SSH, 1883, 3000, 8090): $(tr '\n' ' ' </etc/archmon/lan-cidrs)"
echo "BOOTSTRAP_OK"
docker --version; (docker compose version 2>/dev/null || docker-compose version)
