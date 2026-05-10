#!/usr/bin/env bash
# =============================================================================
# STEP 7: AUTO-START, WATCHDOG & SAFE AUTO-UPDATES
# Ensures everything survives reboots; adds a watchdog for x-ui.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Configuring Auto-start & Watchdog"

# ─── Ensure services start on boot ────────────────────────────────────────────
info "Enabling services for auto-start..."
for svc in x-ui fail2ban ufw; do
    if systemctl list-unit-files 2>/dev/null | grep -q "^${svc}\.service"; then
        svc_enable "$svc"
        log "  Auto-start enabled: $svc"
    fi
done

# ─── Watchdog service for x-ui ────────────────────────────────────────────────
info "Installing x-ui watchdog service..."

cat > /usr/local/bin/xui-watchdog.sh << 'WATCHDOG'
#!/usr/bin/env bash
# x-ui watchdog — restarts the panel if it crashes
LOG="/var/log/xui-watchdog.log"

ts() { date '+%Y-%m-%d %H:%M:%S'; }

if ! systemctl is-active --quiet x-ui; then
    echo "$(ts) [WARN] x-ui is down — restarting..." >> "$LOG"
    systemctl restart x-ui
    sleep 5
    if systemctl is-active --quiet x-ui; then
        echo "$(ts) [OK] x-ui restarted successfully." >> "$LOG"
    else
        echo "$(ts) [ERROR] x-ui failed to restart. Alerting..." >> "$LOG"
    fi
fi
WATCHDOG
chmod +x /usr/local/bin/xui-watchdog.sh

# Watchdog systemd timer (every 2 minutes)
cat > /etc/systemd/system/xui-watchdog.service << 'SVC'
[Unit]
Description=3x-ui Watchdog
After=x-ui.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/xui-watchdog.sh
SVC

cat > /etc/systemd/system/xui-watchdog.timer << 'TIMER'
[Unit]
Description=3x-ui Watchdog Timer
Requires=xui-watchdog.service

[Timer]
OnBootSec=2min
OnUnitActiveSec=2min
Unit=xui-watchdog.service

[Install]
WantedBy=timers.target
TIMER

systemctl daemon-reload
systemctl enable  xui-watchdog.timer
systemctl start   xui-watchdog.timer
log "Watchdog timer installed (runs every 2 minutes)"

# ─── Safe auto-update script ──────────────────────────────────────────────────
info "Installing safe auto-update script..."

cat > /usr/local/bin/xui-update.sh << 'UPDATESCRIPT'
#!/usr/bin/env bash
# Safe 3x-ui updater — checks for new release, backs up, upgrades
set -euo pipefail

LOG="/var/log/xui-update.log"
INSTALL_DIR="/usr/local/3x-ui"
BACKUP_DIR="/root/xui-update-backups"

ts() { date '+%Y-%m-%d %H:%M:%S'; }
log() { echo "$(ts) $*" | tee -a "$LOG"; }

mkdir -p "$BACKUP_DIR"

ARCH=$(uname -m)
case "$ARCH" in x86_64) A="amd64";; aarch64) A="arm64";; *) A="amd64";; esac

CURRENT_VER=$("$INSTALL_DIR/x-ui" version 2>/dev/null | grep -oP 'v[\d.]+' | head -1 || echo "unknown")
LATEST_TAG=$(curl -fsS --max-time 15 \
    "https://api.github.com/repos/MHSanaei/3x-ui/releases/latest" 2>/dev/null | \
    grep '"tag_name"' | grep -oP 'v[\d.]+' | head -1 || echo "$CURRENT_VER")

log "Current: $CURRENT_VER | Latest: $LATEST_TAG"

if [[ "$CURRENT_VER" == "$LATEST_TAG" ]]; then
    log "Already up to date ($CURRENT_VER). No action needed."
    exit 0
fi

log "Update available: $CURRENT_VER → $LATEST_TAG"

# Backup current installation
BACKUP="$BACKUP_DIR/xui-${CURRENT_VER}-$(date +%Y%m%d).tar.gz"
tar -czf "$BACKUP" -C "$(dirname "$INSTALL_DIR")" "$(basename "$INSTALL_DIR")" 2>/dev/null || true
log "Backup saved: $BACKUP"

# Download new version
TMP=$(mktemp -d)
URL="https://github.com/MHSanaei/3x-ui/releases/download/${LATEST_TAG}/x-ui-linux-${A}.tar.gz"
log "Downloading: $URL"
wget -q --timeout=120 -O "$TMP/x-ui.tar.gz" "$URL" || { log "Download failed"; exit 1; }
tar -xzf "$TMP/x-ui.tar.gz" -C "$TMP"
rm -f "$TMP/x-ui.tar.gz"

# Install
systemctl stop x-ui 2>/dev/null || true
cp -r "$TMP/"* "$INSTALL_DIR/" 2>/dev/null || true
chmod +x "$INSTALL_DIR/x-ui" "$INSTALL_DIR/bin/"* 2>/dev/null || true
rm -rf "$TMP"

# Restart
systemctl start x-ui
sleep 3
systemctl is-active --quiet x-ui && log "Update complete: $LATEST_TAG" || log "WARNING: x-ui failed after update"
UPDATESCRIPT
chmod +x /usr/local/bin/xui-update.sh

# Auto-update timer (weekly, at 3 AM Sunday)
cat > /etc/systemd/system/xui-autoupdate.service << 'AUDSVC'
[Unit]
Description=3x-ui Safe Auto-Update
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/xui-update.sh
AUDSVC

cat > /etc/systemd/system/xui-autoupdate.timer << 'AUDTIMER'
[Unit]
Description=3x-ui Weekly Auto-Update

[Timer]
OnCalendar=Sun 03:00:00
Persistent=true

[Install]
WantedBy=timers.target
AUDTIMER

systemctl daemon-reload
systemctl enable  xui-autoupdate.timer
systemctl start   xui-autoupdate.timer
log "Auto-update timer installed (Sundays at 03:00)"

# ─── System auto-update (security patches only) ────────────────────────────────
info "Configuring unattended security updates..."
detect_os
case "$OS_ID" in
    ubuntu|debian|raspbian)
        DEBIAN_FRONTEND=noninteractive apt-get install -y unattended-upgrades 2>/dev/null || true
        cat > /etc/apt/apt.conf.d/50vless-unattended << 'UNATD'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
UNATD
        log "Unattended security upgrades configured"
        ;;
    centos|rhel|rocky|almalinux)
        pkg_install dnf-automatic 2>/dev/null || true
        sed -i 's/^apply_updates.*/apply_updates = yes/' /etc/dnf/automatic.conf 2>/dev/null || true
        sed -i 's/^upgrade_type.*/upgrade_type = security/' /etc/dnf/automatic.conf 2>/dev/null || true
        systemctl enable --now dnf-automatic.timer 2>/dev/null || true
        log "DNF automatic security updates configured"
        ;;
esac

# ─── Cron: daily cleanup & stats ──────────────────────────────────────────────
info "Setting up daily maintenance cron..."
cat > /etc/cron.daily/vless-maintenance << 'CRON'
#!/usr/bin/env bash
# Daily VLESS VPN maintenance
set -euo pipefail

# Clean old logs
find /var/log -name "*.log" -mtime +30 -size +100M -exec gzip -f {} \; 2>/dev/null || true

# Clean old backups (keep last 7)
ls -1t /root/xui-update-backups/*.tar.gz 2>/dev/null | tail -n +8 | xargs rm -f 2>/dev/null || true
ls -1t /root/vless-backup-*.tar.gz 2>/dev/null | tail -n +4 | xargs rm -f 2>/dev/null || true

# Check disk space
DISK_PCT=$(df -h / | tail -1 | awk '{print $5}' | tr -d '%')
if [[ "$DISK_PCT" -gt 85 ]]; then
    echo "WARNING: Disk usage is ${DISK_PCT}% — consider cleanup" >> /var/log/vless-maintenance.log
fi
CRON
chmod +x /etc/cron.daily/vless-maintenance
log "Daily maintenance cron installed"

# ─── Summary ──────────────────────────────────────────────────────────────────
systemctl list-timers 2>/dev/null | grep -E "xui|vless" || true

echo -e "\n${GREEN}✓ Auto-start and watchdog configured.${NC}"
echo -e "  Watchdog:    ${BOLD}runs every 2 min, auto-restarts x-ui if down${NC}"
echo -e "  Auto-update: ${BOLD}Sundays 03:00 — safe update with backup${NC}"
echo -e "  Security:    ${BOLD}OS security patches applied automatically${NC}\n"
