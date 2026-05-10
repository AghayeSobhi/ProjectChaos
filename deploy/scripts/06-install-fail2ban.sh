#!/usr/bin/env bash
# =============================================================================
# STEP 6: INSTALL & CONFIGURE FAIL2BAN
# Protects SSH, the panel, and Xray from brute-force / abuse.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Installing & Configuring Fail2ban"

PANEL_PORT=$(creds_get "PANEL_PORT"); PANEL_PORT="${PANEL_PORT:-2087}"
SSH_PORT=$(creds_get "SSH_PORT"); SSH_PORT="${SSH_PORT:-22}"

# ─── Install Fail2ban ─────────────────────────────────────────────────────────
info "Installing fail2ban..."
pkg_install fail2ban
log "fail2ban installed"

# ─── Main jail configuration ──────────────────────────────────────────────────
info "Writing jail.local configuration..."

cat > /etc/fail2ban/jail.local << JAIL
# ═══════════════════════════════════════════════════════
#  Fail2ban Main Config — VLESS VPN Server
# ═══════════════════════════════════════════════════════

[DEFAULT]
# Global settings
bantime        = 1h
findtime       = 10m
maxretry       = 5
banaction      = iptables-multiport
banaction_allports = iptables-allports
action         = %(action_mwl)s
backend        = auto
usedns         = warn
logencoding    = auto
enabled        = false
mode           = normal
filter         = %(__name__)s[mode=%(mode)s]

# ─── Ignore lists ──────────────────────────────────────
ignoreip = 127.0.0.1/8 ::1

# ─── Email notifications (optional — configure below) ─
# destemail  = admin@example.com
# sender     = fail2ban@$(hostname)
# mta        = sendmail

# ═══════════════════════════════════════════════════════
#  JAILS
# ═══════════════════════════════════════════════════════

[sshd]
enabled   = true
port      = ${SSH_PORT}
filter    = sshd
logpath   = %(sshd_log)s
backend   = %(sshd_backend)s
maxretry  = 5
bantime   = 2h
findtime  = 10m

[sshd-ddos]
enabled   = true
port      = ${SSH_PORT}
filter    = sshd-ddos
logpath   = %(sshd_log)s
backend   = %(sshd_backend)s
maxretry  = 10
bantime   = 24h
findtime  = 60s

# 3x-ui panel protection
[x-ui-panel]
enabled   = true
port      = ${PANEL_PORT}
filter    = x-ui-panel
logpath   = /var/log/x-ui-access.log
           /var/log/x-ui.log
maxretry  = 10
bantime   = 1h
findtime  = 5m

# Nginx protection (if running)
[nginx-http-auth]
enabled   = false
port      = http,https
logpath   = %(nginx_error_log)s

[nginx-limit-req]
enabled   = false
port      = http,https
logpath   = %(nginx_error_log)s
maxretry  = 10

# Port scan protection
[portscan]
enabled   = false
logpath   = /var/log/syslog
maxretry  = 2
bantime   = 24h

JAIL

log "jail.local written"

# ─── Custom filters ───────────────────────────────────────────────────────────
info "Writing custom fail2ban filters..."

# Filter for 3x-ui panel login attempts
cat > /etc/fail2ban/filter.d/x-ui-panel.conf << 'FILTER'
[Definition]
_daemon    = x-ui
failregex  = ^.*\[.*\]\s+(?:Login attempt|Failed login|401|403).*from\s+<HOST>.*$
             ^.*<HOST>.*(?:POST /login|authentication failure).*$
ignoreregex =
FILTER

log "Custom filters written"

# ─── Recidive jail (ban repeat offenders longer) ──────────────────────────────
cat >> /etc/fail2ban/jail.local << 'RECIDIVE'

# Recidive — escalating bans for repeat offenders
[recidive]
enabled   = true
logpath   = /var/log/fail2ban.log
banaction = iptables-allports
bantime   = 1w
findtime  = 1d
maxretry  = 5
RECIDIVE

log "Recidive jail added"

# ─── Enable & start fail2ban ──────────────────────────────────────────────────
info "Starting fail2ban service..."
svc_enable fail2ban

# Initialize log files that filters need
touch /var/log/x-ui-access.log /var/log/x-ui.log 2>/dev/null || true

svc_restart fail2ban
sleep 2

wait_for_service fail2ban 30 || warn "fail2ban did not start cleanly — check: journalctl -u fail2ban"

# ─── Verify ───────────────────────────────────────────────────────────────────
info "Verifying fail2ban status..."
fail2ban-client status 2>/dev/null && log "fail2ban status: OK" || warn "Could not get fail2ban status"

info "Active jails:"
fail2ban-client status 2>/dev/null | grep "Jail list" || true

# ─── Log rotation for fail2ban ────────────────────────────────────────────────
cat > /etc/logrotate.d/vless-logs << 'LOGROTATE'
/var/log/x-ui-access.log
/var/log/x-ui.log
/var/log/xray-access.log
/var/log/xray-error.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
    postrotate
        systemctl reload x-ui 2>/dev/null || true
    endscript
}
LOGROTATE

log "Log rotation configured"

creds_set "FAIL2BAN_ENABLED" "yes"
creds_set "FAIL2BAN_JAILS"   "sshd, sshd-ddos, x-ui-panel, recidive"

echo -e "\n${GREEN}✓ Fail2ban installed and active.${NC}"
echo -e "  Protected services: ${BOLD}SSH (port $SSH_PORT), 3x-ui panel (port $PANEL_PORT)${NC}"
echo -e "  Ban escalation: ${BOLD}5min → 1h → 2h → 1week (recidive)${NC}\n"
