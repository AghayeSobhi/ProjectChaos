#!/usr/bin/env bash
# =============================================================================
# STEP 0: BACKUP EXISTING CONFIGURATION
# Creates a timestamped snapshot of all critical configs before any changes.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Backing up existing system configuration"

BACKUP_ROOT="/root/vless-backup-$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP_ROOT"

# ─── Helper ───────────────────────────────────────────────────────────────────
backup_path() {
    local src="$1"
    if [[ -e "$src" ]]; then
        local dest
        dest="$BACKUP_ROOT$(dirname "$src")"
        mkdir -p "$dest"
        cp -a "$src" "$dest/" 2>/dev/null || true
        log "Backed up: $src"
    else
        info "Not present (skip): $src"
    fi
}

backup_cmd() {
    local label="$1"; shift
    "$@" > "$BACKUP_ROOT/${label}.txt" 2>/dev/null || true
    log "Captured: $label"
}

# ─── Network & firewall state ─────────────────────────────────────────────────
info "Capturing network state..."
backup_cmd "iptables-rules"     iptables-save
backup_cmd "ip6tables-rules"    ip6tables-save
backup_cmd "ufw-status"         ufw status verbose
backup_cmd "ss-listeners"       ss -tlnup
backup_cmd "netstat-routes"     ip route show
backup_cmd "network-interfaces" ip addr show

# ─── System services ──────────────────────────────────────────────────────────
info "Capturing systemd services..."
backup_cmd "systemd-enabled"    systemctl list-unit-files --state=enabled --no-legend
backup_cmd "systemd-running"    systemctl list-units --state=running --no-legend
backup_cmd "crontab-root"       crontab -l

# ─── Sysctl ───────────────────────────────────────────────────────────────────
info "Backing up sysctl settings..."
backup_path /etc/sysctl.conf
backup_path /etc/sysctl.d

# ─── SSH ──────────────────────────────────────────────────────────────────────
info "Backing up SSH configuration..."
backup_path /etc/ssh/sshd_config
backup_path /etc/ssh/sshd_config.d

# ─── Nginx ────────────────────────────────────────────────────────────────────
info "Backing up Nginx configuration..."
backup_path /etc/nginx
backup_cmd "nginx-test" nginx -T

# ─── SSL/TLS certificates ─────────────────────────────────────────────────────
info "Backing up TLS certificates..."
backup_path /etc/letsencrypt
backup_path /etc/ssl/private
backup_path /etc/ssl/certs

# ─── Docker ───────────────────────────────────────────────────────────────────
if command -v docker &>/dev/null; then
    info "Backing up Docker state..."
    backup_cmd "docker-containers" docker ps -a
    backup_cmd "docker-images"     docker images
    backup_cmd "docker-volumes"    docker volume ls
    backup_cmd "docker-networks"   docker network ls
    backup_path /etc/docker
fi

# ─── Existing proxy/VPN configs ───────────────────────────────────────────────
info "Backing up proxy/VPN configs..."
backup_path /usr/local/x-ui
backup_path /etc/x-ui
backup_path /usr/local/3x-ui
backup_path /etc/3x-ui
backup_path /usr/local/etc/xray
backup_path /etc/xray
backup_path /opt/marzban
backup_path /etc/marzban

# ─── Package state ────────────────────────────────────────────────────────────
info "Capturing package list..."
if command -v dpkg &>/dev/null; then
    backup_cmd "dpkg-installed" dpkg --get-selections
elif command -v rpm &>/dev/null; then
    backup_cmd "rpm-installed"  rpm -qa
fi

# ─── Compress backup ──────────────────────────────────────────────────────────
info "Compressing backup archive..."
BACKUP_ARCHIVE="${BACKUP_ROOT}.tar.gz"
tar -czf "$BACKUP_ARCHIVE" -C "$(dirname "$BACKUP_ROOT")" "$(basename "$BACKUP_ROOT")" 2>/dev/null || true
rm -rf "$BACKUP_ROOT"

BACKUP_SIZE=$(du -sh "$BACKUP_ARCHIVE" 2>/dev/null | cut -f1 || echo "unknown")
log "Backup complete: $BACKUP_ARCHIVE (${BACKUP_SIZE})"

# Save backup path for reference in report
echo "BACKUP_ARCHIVE=$BACKUP_ARCHIVE" >> "${CREDS_FILE}.tmp"

echo -e "\n${GREEN}✓ All existing configurations backed up safely.${NC}"
echo -e "${YELLOW}  Archive: $BACKUP_ARCHIVE${NC}"
echo -e "${YELLOW}  Restore: tar -xzf $BACKUP_ARCHIVE -C /${NC}\n"
