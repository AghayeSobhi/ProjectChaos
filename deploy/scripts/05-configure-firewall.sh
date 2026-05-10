#!/usr/bin/env bash
# =============================================================================
# STEP 5: CONFIGURE FIREWALL (UFW)
# Opens required ports, blocks dangerous ones, keeps SSH alive.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Firewall Configuration"

PANEL_PORT=$(creds_get "PANEL_PORT"); PANEL_PORT="${PANEL_PORT:-2087}"

# ─── Detect current SSH port ──────────────────────────────────────────────────
info "Detecting SSH port..."
SSH_PORT=$(ss -tlnup 2>/dev/null | grep sshd | grep -oP ':\K\d+' | head -1 || echo "22")
SSH_PORT="${SSH_PORT:-22}"
info "SSH port detected: $SSH_PORT"
creds_set "SSH_PORT" "$SSH_PORT"

# ─── Install UFW if missing ───────────────────────────────────────────────────
if ! command -v ufw &>/dev/null; then
    info "Installing UFW..."
    pkg_install ufw
    log "UFW installed"
fi

# ─── CRITICAL: ensure SSH stays open before any changes ──────────────────────
info "Pre-opening SSH port $SSH_PORT to prevent lockout..."
ufw allow "$SSH_PORT/tcp" comment "SSH - managed by vless deploy" 2>/dev/null || true
log "SSH port $SSH_PORT pre-authorized"

# ─── Backup current rules ─────────────────────────────────────────────────────
info "Backing up current UFW rules..."
ufw status verbose > /tmp/ufw-pre-deploy.txt 2>/dev/null || true
iptables-save      > /tmp/iptables-pre-deploy.txt 2>/dev/null || true

# ─── Configure UFW defaults ───────────────────────────────────────────────────
info "Configuring UFW defaults..."
ufw --force reset 2>/dev/null || true

# Set default policies
ufw default deny  incoming 2>/dev/null
ufw default allow outgoing 2>/dev/null
ufw default deny  routed   2>/dev/null

# ─── Always-open ports ────────────────────────────────────────────────────────
info "Opening essential ports..."

# SSH (must be first!)
ufw allow "$SSH_PORT/tcp"  comment "SSH"
log "  Allowed: TCP/$SSH_PORT (SSH)"

# HTTP/HTTPS (needed for cert renewal, Reality fallback)
ufw allow 80/tcp   comment "HTTP"
ufw allow 443/tcp  comment "HTTPS / VLESS-Reality"
ufw allow 443/udp  comment "QUIC / VLESS-Reality UDP"
log "  Allowed: TCP+UDP/443 (VLESS Reality)"
log "  Allowed: TCP/80  (HTTP)"

# VLESS WebSocket fallback
ufw allow 8443/tcp comment "VLESS-WebSocket-TLS"
log "  Allowed: TCP/8443 (VLESS WebSocket)"

# VMess gRPC fallback
ufw allow 2083/tcp comment "VMess-gRPC"
log "  Allowed: TCP/2083 (VMess gRPC)"

# 3x-ui panel
ufw allow "$PANEL_PORT/tcp" comment "3x-ui Panel"
log "  Allowed: TCP/$PANEL_PORT (3x-ui Panel)"

# ─── Rate limiting for SSH (Fail2ban handles the rest) ────────────────────────
ufw delete allow "$SSH_PORT/tcp" 2>/dev/null || true
ufw limit "$SSH_PORT/tcp" comment "SSH rate-limited"
log "SSH rate-limiting enabled (UFW limit)"

# ─── Enable UFW ───────────────────────────────────────────────────────────────
info "Enabling UFW..."
echo "y" | ufw enable 2>/dev/null || ufw --force enable 2>/dev/null
svc_enable ufw

# ─── Verify ───────────────────────────────────────────────────────────────────
info "Verifying UFW status..."
ufw status verbose
log "UFW is active"

# ─── Additional iptables hardening ────────────────────────────────────────────
info "Applying additional iptables hardening..."

# Drop invalid packets
iptables -A INPUT  -m conntrack --ctstate INVALID -j DROP 2>/dev/null || true
# Allow established connections
iptables -A INPUT  -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
# Block null packets
iptables -A INPUT  -p tcp --tcp-flags ALL NONE -j DROP 2>/dev/null || true
# Block XMAS packets
iptables -A INPUT  -p tcp --tcp-flags ALL ALL  -j DROP 2>/dev/null || true

# Save iptables rules (persist across reboots)
detect_os
case "$OS_ID" in
    ubuntu|debian|raspbian)
        if command -v netfilter-persistent &>/dev/null; then
            netfilter-persistent save 2>/dev/null || true
        else
            mkdir -p /etc/iptables
            iptables-save  > /etc/iptables/rules.v4 2>/dev/null || true
            ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true
            # Install persistence package
            DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent 2>/dev/null || true
        fi
        ;;
    centos|rhel|rocky|almalinux)
        service iptables save 2>/dev/null || \
        iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
        ;;
esac
log "iptables rules persisted"

# ─── Port scan protection ─────────────────────────────────────────────────────
info "Configuring port scan protection..."

# Limit new connections (SYN flood protection)
iptables -A INPUT -p tcp --syn -m limit --limit 25/s --limit-burst 50 -j ACCEPT 2>/dev/null || true
iptables -A INPUT -p tcp --syn -j DROP 2>/dev/null || true

log "Port scan protection enabled"

# ─── Verify open ports ────────────────────────────────────────────────────────
echo ""
info "Current listening ports:"
ss -tlnup 2>/dev/null | grep -E 'LISTEN' | awk '{print "  " $5}' | sort -t: -k2 -n || true

echo ""
info "UFW active rules:"
ufw status numbered 2>/dev/null | head -30 || true

# ─── Save state ───────────────────────────────────────────────────────────────
creds_set "FIREWALL"         "UFW"
creds_set "OPEN_PORTS"       "SSH:$SSH_PORT, HTTP:80, VLESS-Reality:443, VLESS-WS:8443, VMess-gRPC:2083, Panel:$PANEL_PORT"

echo -e "\n${GREEN}✓ Firewall configured. All required ports open, SSH protected.${NC}\n"
