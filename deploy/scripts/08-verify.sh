#!/usr/bin/env bash
# =============================================================================
# STEP 8: POST-INSTALLATION VERIFICATION
# Checks every component is healthy before declaring success.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Post-Installation Verification"

SERVER_IP="193.111.236.69"
export SERVER_IP
PANEL_PORT=$(creds_get "PANEL_PORT"); PANEL_PORT="${PANEL_PORT:-2087}"
PANEL_BASE_PATH=$(creds_get "PANEL_BASE_PATH"); PANEL_BASE_PATH="${PANEL_BASE_PATH:-/}"

PASS=0
FAIL=0
WARN=0

# ─── Check helper ─────────────────────────────────────────────────────────────
check() {
    local label="$1"
    local result="$2"      # "ok" | "fail" | "warn"
    local detail="${3:-}"

    case "$result" in
        ok)   echo -e "  ${GREEN}✓${NC} $label${detail:+ — $detail}"; ((PASS++)) ;;
        fail) echo -e "  ${RED}✗${NC} $label${detail:+ — $detail}"; ((FAIL++)) ;;
        warn) echo -e "  ${YELLOW}⚠${NC} $label${detail:+ — $detail}"; ((WARN++)) ;;
    esac
}

svc_check() {
    local svc="$1"
    if systemctl is-active --quiet "$svc" 2>/dev/null; then
        check "Service: $svc" "ok" "running"
    else
        check "Service: $svc" "fail" "NOT running — run: systemctl status $svc"
    fi
}

port_check() {
    local desc="$1"
    local port="$2"
    if ss -tlnup 2>/dev/null | grep -q ":${port} "; then
        check "Port $port ($desc)" "ok" "listening"
    else
        check "Port $port ($desc)" "warn" "not listening yet — may still be starting"
    fi
}

# ─── System checks ────────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ System ]${NC}"

# BBR
BBR_STATUS=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
[[ "$BBR_STATUS" == "bbr" ]] && check "BBR congestion control" "ok" "active" || \
    check "BBR congestion control" "warn" "not active (current: $BBR_STATUS)"

# IP forwarding
IPF=$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo "0")
[[ "$IPF" == "1" ]] && check "IP forwarding" "ok" || check "IP forwarding" "fail" "disabled"

# File limits
ULIMIT=$(ulimit -n 2>/dev/null || echo "0")
[[ "$ULIMIT" -ge 65536 ]] && check "File descriptor limit" "ok" "$ULIMIT" || \
    check "File descriptor limit" "warn" "$ULIMIT (should be ≥65536)"

# ─── Service checks ───────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Services ]${NC}"
svc_check x-ui
svc_check fail2ban
svc_check ufw

# ─── Port checks ──────────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Ports ]${NC}"
port_check "VLESS Reality"  443
port_check "VLESS WebSocket" 8443
port_check "VMess gRPC"     2083
port_check "3x-ui Panel"    "$PANEL_PORT"

SSH_PORT=$(creds_get "SSH_PORT"); SSH_PORT="${SSH_PORT:-22}"
port_check "SSH"            "$SSH_PORT"

# ─── Panel accessibility ──────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Panel Accessibility ]${NC}"
PANEL_URL="http://127.0.0.1:${PANEL_PORT}${PANEL_BASE_PATH}"

# Test panel login endpoint
if curl -fsS --max-time 5 "${PANEL_URL}/login" >/dev/null 2>&1; then
    check "Panel HTTP response" "ok" "$PANEL_URL"
elif curl -fsS --max-time 5 "http://127.0.0.1:${PANEL_PORT}/" >/dev/null 2>&1; then
    check "Panel HTTP response (root)" "ok" "panel responding on /"
else
    check "Panel HTTP response" "warn" "panel may still be starting (wait ~30s and retry)"
fi

# Test panel API
LOGIN_RESP=$(curl -fsS --max-time 8 \
    -X POST "${PANEL_URL}/login" \
    -d "username=$(creds_get ADMIN_USER)&password=$(creds_get ADMIN_PASS)" \
    -H "Content-Type: application/x-www-form-urlencoded" 2>/dev/null || echo "")
if echo "$LOGIN_RESP" | grep -qi '"success":true'; then
    check "Panel API authentication" "ok"
elif [[ -n "$LOGIN_RESP" ]]; then
    check "Panel API authentication" "warn" "got response but login may have failed — check credentials"
else
    check "Panel API authentication" "warn" "no response — panel may be initializing"
fi

# ─── Firewall checks ──────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Firewall ]${NC}"
if ufw status 2>/dev/null | grep -q "Status: active"; then
    check "UFW firewall" "ok" "active"
    # Check key rules
    ufw status 2>/dev/null | grep -q "443" && \
        check "UFW rule: port 443" "ok" || \
        check "UFW rule: port 443" "fail" "missing from UFW rules"
    ufw status 2>/dev/null | grep -q "$PANEL_PORT" && \
        check "UFW rule: panel port $PANEL_PORT" "ok" || \
        check "UFW rule: panel port $PANEL_PORT" "fail" "missing from UFW rules"
else
    check "UFW firewall" "warn" "not active or not installed"
fi

# ─── Fail2ban checks ──────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Fail2ban ]${NC}"
if fail2ban-client status &>/dev/null; then
    check "Fail2ban service" "ok"
    # Check jails
    for jail in sshd recidive; do
        fail2ban-client status "$jail" &>/dev/null && \
            check "Jail: $jail" "ok" "active" || \
            check "Jail: $jail" "warn" "not found or inactive"
    done
else
    check "Fail2ban service" "warn" "not responding"
fi

# ─── Xray binary check ────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Xray Core ]${NC}"
XRAY_BIN=""
for f in /usr/local/3x-ui/bin/xray-linux-amd64 /usr/local/3x-ui/bin/xray-linux-arm64 \
          /usr/local/3x-ui/bin/xray /usr/local/bin/xray; do
    [[ -x "$f" ]] && { XRAY_BIN="$f"; break; }
done

if [[ -n "$XRAY_BIN" ]]; then
    XRAY_VER=$("$XRAY_BIN" version 2>/dev/null | grep -oP 'Xray\s+\K[\d.]+' | head -1 || echo "unknown")
    check "Xray binary" "ok" "version $XRAY_VER at $XRAY_BIN"
else
    check "Xray binary" "fail" "not found in expected locations"
fi

# ─── Auto-start timers ────────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Timers & Maintenance ]${NC}"
systemctl is-active --quiet xui-watchdog.timer 2>/dev/null && \
    check "Watchdog timer" "ok" || check "Watchdog timer" "warn" "not running"
systemctl is-active --quiet xui-autoupdate.timer 2>/dev/null && \
    check "Auto-update timer" "ok" || check "Auto-update timer" "warn" "not running"

# ─── Internet connectivity ────────────────────────────────────────────────────
echo -e "\n${BOLD}[ Connectivity ]${NC}"
if curl -fsS --max-time 5 https://1.1.1.1 >/dev/null 2>&1; then
    check "Outbound HTTPS" "ok"
else
    check "Outbound HTTPS" "warn" "may be filtered — check routing"
fi

# ─── VLESS URI validity ───────────────────────────────────────────────────────
echo -e "\n${BOLD}[ VLESS Connections ]${NC}"
REALITY_URI=$(creds_get "VLESS_REALITY_URI")
if [[ "$REALITY_URI" == vless://* ]]; then
    check "VLESS+Reality URI format" "ok"
else
    check "VLESS+Reality URI format" "warn" "URI not generated — check step 4"
fi

UUID=$(creds_get "USER1_UUID")
if [[ "$UUID" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
    check "User UUID format" "ok" "$UUID"
else
    check "User UUID format" "warn" "UUID format unexpected: $UUID"
fi

# ─── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}"
echo -e "${CYAN}  VERIFICATION SUMMARY${NC}"
echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}"
echo -e "  ${GREEN}Passed:${NC}   $PASS"
echo -e "  ${YELLOW}Warnings:${NC} $WARN"
echo -e "  ${RED}Failed:${NC}   $FAIL"

if [[ $FAIL -eq 0 && $WARN -eq 0 ]]; then
    echo -e "\n  ${GREEN}${BOLD}✓ ALL CHECKS PASSED — System is production-ready!${NC}"
elif [[ $FAIL -eq 0 ]]; then
    echo -e "\n  ${YELLOW}${BOLD}✓ System healthy with $WARN warning(s) — review above.${NC}"
else
    echo -e "\n  ${RED}${BOLD}✗ $FAIL failure(s) detected — review and fix before using.${NC}"
fi
echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}\n"

creds_set "VERIFY_PASS"  "$PASS"
creds_set "VERIFY_WARN"  "$WARN"
creds_set "VERIFY_FAIL"  "$FAIL"
