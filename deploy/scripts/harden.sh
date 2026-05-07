#!/usr/bin/env bash
# =============================================================================
# Project Chaos — server hardening.
#
# Applies UFW rules and Fail2ban with the SSHd jail. Deliberately does NOT
# disable root login or password auth — those changes are dangerous to apply
# remotely without verifying SSH key access first. See README §Hardening
# (manual SSH steps) for the safe procedure to lock SSH down later.
# =============================================================================
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run as root" >&2; exit 1; }

log() { printf '\033[1;36m[harden]\033[0m %s\n' "$*"; }

cd "$(dirname "$0")/.."

# ---- UFW ---- (default deny incoming, allow outgoing, allow our ports) ----
if ! command -v ufw >/dev/null 2>&1; then
	apt-get update -y && apt-get install -y ufw
fi

log "Configuring UFW"
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp     comment 'SSH'
ufw allow 80/tcp     comment 'HTTP (Caddy ACME + redirect)'
ufw allow 443/tcp    comment 'HTTPS'
ufw allow 443/udp    comment 'HTTP/3'
ufw allow 8448/tcp   comment 'Matrix federation'
# Rate-limit SSH (UFW's `limit` rule).
ufw limit 22/tcp
ufw --force enable
ufw status verbose

# ---- Fail2ban -------------------------------------------------------------
if ! command -v fail2ban-server >/dev/null 2>&1; then
	apt-get install -y fail2ban
fi

log "Installing fail2ban jail"
install -m 0644 fail2ban/jail.local /etc/fail2ban/jail.local
systemctl enable --now fail2ban
systemctl restart fail2ban
fail2ban-client status

# ---- sysctl niceties ------------------------------------------------------
log "Tuning sysctl"
cat > /etc/sysctl.d/99-chaos.conf <<'EOF'
# basic hardening
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.tcp_syncookies = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv6.conf.all.accept_redirects = 0
fs.suid_dumpable = 0
kernel.kptr_restrict = 2
EOF
sysctl --system >/dev/null

cat <<EOM

------------------------------------------------------------------------------
Hardening applied: UFW + fail2ban + sysctl tweaks.

INTENTIONALLY NOT CHANGED (do these manually after verifying SSH key access):
  - PermitRootLogin (still allowed)
  - PasswordAuthentication (still allowed)

Recommended manual SSH lockdown procedure:
  1. From your laptop: ssh-copy-id root@<server>
  2. Test:             ssh root@<server>     (must work, no password prompt)
  3. Then on server:   sed -i \\
       -e 's/^#\\?PermitRootLogin.*/PermitRootLogin prohibit-password/' \\
       -e 's/^#\\?PasswordAuthentication.*/PasswordAuthentication no/' \\
       /etc/ssh/sshd_config
  4. sshd -t                       (validate config syntax)
  5. systemctl reload ssh
  6. Open a SECOND ssh session to confirm before closing the first.
------------------------------------------------------------------------------
EOM
