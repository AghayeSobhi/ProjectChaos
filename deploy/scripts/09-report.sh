#!/usr/bin/env bash
# =============================================================================
# STEP 9: GENERATE FINAL REPORT
# Assembles all credentials, URIs, and instructions into a readable summary.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

CREDS_FILE="${CREDS_FILE:-/root/.vless-credentials}"

# Merge temp creds into final file
if [[ -f "${CREDS_FILE}.tmp" ]]; then
    cat "${CREDS_FILE}.tmp" >> "$CREDS_FILE" 2>/dev/null || true
    sort -u "$CREDS_FILE" -o "$CREDS_FILE" 2>/dev/null || true
    rm -f "${CREDS_FILE}.tmp"
fi

chmod 600 "$CREDS_FILE" 2>/dev/null || true

# ─── Load all values ──────────────────────────────────────────────────────────
SERVER_IP="193.111.236.69"
PANEL_PORT=$(creds_get "PANEL_PORT")
PANEL_PATH=$(creds_get "PANEL_BASE_PATH")
PANEL_URL=$(creds_get "PANEL_URL")
ADMIN_USER=$(creds_get "ADMIN_USER")
ADMIN_PASS=$(creds_get "ADMIN_PASS")
USER1_UUID=$(creds_get "USER1_UUID")
USER2_UUID=$(creds_get "USER2_UUID")
REALITY_PUB=$(creds_get "REALITY_PUBLIC_KEY")
REALITY_PRIV=$(creds_get "REALITY_PRIVATE_KEY")
REALITY_SID=$(creds_get "REALITY_SHORT_ID")
REALITY_SNI=$(creds_get "REALITY_SNI")
WS_PATH=$(creds_get "WS_PATH")
VLESS_URI=$(creds_get "VLESS_REALITY_URI")
VLESS_WS_URI=$(creds_get "VLESS_WS_URI")
SSH_PORT=$(creds_get "SSH_PORT")
BACKUP_FILE=$(creds_get "BACKUP_ARCHIVE")
BBR=$(creds_get "BBR_ENABLED")
OS_FULL=$(creds_get "OS_FULL")
QR_DIR=$(creds_get "QR_DIR")
XUI_VER=$(creds_get "3XUI_VERSION")

REPORT_FILE="/root/VLESS-DEPLOYMENT-REPORT.txt"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S %Z')

# ─── Write report ─────────────────────────────────────────────────────────────
cat > "$REPORT_FILE" << REPORT
╔══════════════════════════════════════════════════════════════════════════════╗
║           VLESS VPN PANEL — DEPLOYMENT REPORT                              ║
║           Generated: $TIMESTAMP
╠══════════════════════════════════════════════════════════════════════════════╣
║  Server: $SERVER_IP  |  Panel: 3x-ui $XUI_VER  |  OS: $OS_FULL
╚══════════════════════════════════════════════════════════════════════════════╝

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 1. ADMIN PANEL ACCESS
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Panel URL:   $PANEL_URL
  Username:    $ADMIN_USER
  Password:    $ADMIN_PASS

  ⚠ IMPORTANT: Change this password after first login!
  ⚠ Panel URL contains a security path — do not share it publicly.

  Panel Features Available:
    ✓ User creation / deletion / editing
    ✓ Traffic monitoring per user (with graphs)
    ✓ Bandwidth quotas and expiration dates
    ✓ Online user monitoring
    ✓ Connection logs
    ✓ QR code generation (per inbound)
    ✓ Subscription links
    ✓ Backup / restore
    ✓ Multi-user support with search/filter
    ✓ Telegram bot integration (optional)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 2. VLESS + REALITY (PRIMARY — Most censorship-resistant)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Protocol:    VLESS + XTLS-Reality
  Server IP:   $SERVER_IP
  Port:        443 (TCP)
  UUID:        $USER1_UUID
  Flow:        xtls-rprx-vision
  Security:    reality
  SNI:         $REALITY_SNI
  Fingerprint: chrome
  Public Key:  $REALITY_PUB
  Short ID:    $REALITY_SID

  ─ Client Connection URI ─────────────────────────────────────────────────────
  $VLESS_URI

  ─ QR Codes ──────────────────────────────────────────────────────────────────
  PNG:      $QR_DIR/vless-reality.png
  Terminal: $QR_DIR/vless-reality-terminal.txt
  (Also available in the 3x-ui panel per-inbound)

  ─ Supported Clients ─────────────────────────────────────────────────────────
    Android: v2rayNG, Hiddify, NekoBox, Matsuri
    iOS:     Shadowrocket, Streisand, Quantumult X
    Windows: v2rayN, Hiddify, Nekoray
    macOS:   Hiddify, ClashX Meta
    Linux:   v2ray, xray, Hiddify

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 3. VLESS + WEBSOCKET (FALLBACK)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Protocol:    VLESS + WebSocket + TLS
  Server IP:   $SERVER_IP
  Port:        8443 (TCP)
  UUID:        $USER1_UUID
  Path:        $WS_PATH
  Security:    TLS (self-signed initially — add domain for proper cert)

  $VLESS_WS_URI

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 4. VMESS + gRPC (EXTRA FALLBACK)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Protocol:    VMess + gRPC
  Server IP:   $SERVER_IP
  Port:        2083 (TCP)
  UUID:        $USER2_UUID
  (Configure via panel UI — see Inbound: VMess-gRPC-2083)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 5. CRYPTOGRAPHIC KEYS (KEEP SECURE)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Reality Private Key:  $REALITY_PRIV
  Reality Public Key:   $REALITY_PUB
  Reality Short IDs:    $REALITY_SID (others visible in panel)
  User 1 UUID:          $USER1_UUID
  User 2 UUID:          $USER2_UUID

  ⚠ NEVER share the private key! Only share the public key with clients.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 6. OPEN PORTS & FIREWALL
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Port   Protocol  Service
  ────   ────────  ──────────────────────────────────
  $SSH_PORT      TCP       SSH (rate-limited)
  80     TCP       HTTP (cert renewal)
  443    TCP+UDP   VLESS + Reality (primary)
  2083   TCP       VMess + gRPC (fallback)
  8443   TCP       VLESS + WebSocket/TLS (fallback)
  $PANEL_PORT   TCP       3x-ui Admin Panel

  Firewall: UFW (active)
  IDS/IPS:  Fail2ban (active)
  Jails:    sshd, sshd-ddos, x-ui-panel, recidive

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 7. DOMAIN & SSL — ACTION REQUIRED
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Currently running without a domain. VLESS+Reality works perfectly with
  IP only. For WebSocket/gRPC fallbacks, a domain + SSL is recommended.

  TO ADD A DOMAIN:
  ─────────────────
  1. Buy/use a domain (e.g., vpn.example.com)
  2. Add DNS A record:  vpn.example.com  →  $SERVER_IP
  3. Wait for DNS propagation (5-60 min)
  4. Run: certbot certonly --standalone -d vpn.example.com
  5. In 3x-ui panel → Panel Settings → enable SSL, paste cert paths:
       Certificate: /etc/letsencrypt/live/vpn.example.com/fullchain.pem
       Private Key:  /etc/letsencrypt/live/vpn.example.com/privkey.pem
  6. Panel will now be accessible at: https://vpn.example.com:$PANEL_PORT$PANEL_PATH
  7. Update WS/gRPC inbounds to use domain + real TLS

  ⚠ VLESS+Reality does NOT need a domain — it only needs the SNI target
  ($REALITY_SNI) to be reachable from client locations.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 8. PERFORMANCE OPTIMIZATIONS APPLIED
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  BBR congestion control:    $BBR
  TCP Fast Open:             enabled (level 3)
  TCP buffer tuning:         67MB max buffers
  IP forwarding:             enabled
  File descriptor limit:     1,048,576
  Kernel: $(uname -r)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 9. BACKUP & RECOVERY
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Pre-deployment backup:  $BACKUP_FILE
  Panel DB backup:        /etc/x-ui/x-ui.db  (backed up in above archive)
  QR codes:               $QR_DIR/
  This report:            $REPORT_FILE
  Credentials file:       $CREDS_FILE

  Manual panel backup (via panel UI):
    → 3x-ui Panel → Settings → Backup → Download

  Restore from backup:
    tar -xzf $BACKUP_FILE -C /

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 10. IMPORTANT MANAGEMENT COMMANDS
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  # Panel management
  systemctl status x-ui          # Check panel status
  systemctl restart x-ui         # Restart panel
  journalctl -u x-ui -f          # Follow panel logs
  x-ui                           # Interactive management CLI

  # Fail2ban
  fail2ban-client status          # List active jails
  fail2ban-client status sshd     # SSH jail details
  fail2ban-client unban <IP>      # Unban an IP

  # Firewall
  ufw status verbose              # Current rules
  ufw allow <port>/tcp            # Open a port
  ufw deny  <port>/tcp            # Close a port

  # Updates
  /usr/local/bin/xui-update.sh    # Manually run update check
  /usr/local/bin/xui-watchdog.sh  # Manually run watchdog check

  # Xray logs
  cat /var/log/xray-access.log    # Connection log
  cat /var/log/xray-error.log     # Error log

  # System
  sysctl net.ipv4.tcp_congestion_control   # Check BBR
  ss -tlnup                                # Show listening ports

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 11. TROUBLESHOOTING
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Panel not loading?
    → systemctl status x-ui
    → journalctl -u x-ui -n 100
    → Check UFW: ufw status | grep $PANEL_PORT
    → Try: systemctl restart x-ui

  Connection refused on port 443?
    → ss -tlnup | grep :443
    → Check Xray is embedded in x-ui and running
    → journalctl -u x-ui | grep -i error

  Client can't connect via Reality?
    → Verify UUID matches: $USER1_UUID
    → Verify Public Key:   $REALITY_PUB
    → Verify Short ID:     $REALITY_SID
    → Verify SNI: $REALITY_SNI (should be accessible from client)
    → Try different fingerprint: firefox, safari, edge, 360, qq, ios
    → Check if port 443 is blocked by ISP (try different port)

  Banned by Fail2ban?
    → fail2ban-client unban <YOUR_IP>
    → Or: fail2ban-client set sshd unbanip <YOUR_IP>

  High CPU/Memory?
    → htop
    → journalctl -u x-ui --since "1 hour ago"

  Reset everything?
    → /usr/local/3x-ui/x-ui reset-settings  (resets panel only)
    → Restore backup: tar -xzf $BACKUP_FILE -C /

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
 12. CLIENT SETUP GUIDE (Quick Start)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  OPTION A — Scan QR Code (easiest):
    Share: $QR_DIR/vless-reality.png
    Or: In 3x-ui panel → Inbounds → click QR icon next to user

  OPTION B — Paste URI into client:
    $VLESS_URI

  OPTION C — Manual config (v2rayNG example):
    Type:     VLESS
    Address:  $SERVER_IP
    Port:     443
    UUID:     $USER1_UUID
    Flow:     xtls-rprx-vision
    Network:  TCP
    Security: Reality
    SNI:      $REALITY_SNI
    Pub Key:  $REALITY_PUB
    Short ID: $REALITY_SID
    Fingerprint: chrome

  OPTION D — Subscription link (via panel):
    In 3x-ui: Inbounds → select user → copy sub URL → paste in client

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Report saved: $REPORT_FILE
  Credentials:  $CREDS_FILE
  Log file:     $LOG_FILE
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
REPORT

# Print to terminal as well
cat "$REPORT_FILE"

chmod 600 "$REPORT_FILE"
log "Final report saved: $REPORT_FILE"
