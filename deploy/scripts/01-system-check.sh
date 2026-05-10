#!/usr/bin/env bash
# =============================================================================
# STEP 1: SYSTEM CHECK & DEPENDENCIES
# Detects OS, verifies requirements, installs missing packages.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "System Detection & Dependency Setup"

# ─── Detect OS ────────────────────────────────────────────────────────────────
detect_os
info "Detected OS: ${OS_ID} ${OS_VER} ${OS_CODENAME}"

case "$OS_ID" in
    ubuntu)
        [[ "$OS_VER" -ge 20 ]] || error "Ubuntu 20.04+ required. Found: $OS_VER"
        ;;
    debian)
        [[ "$OS_VER" -ge 10 ]] || error "Debian 10+ required. Found: $OS_VER"
        ;;
    centos|rhel|rocky|almalinux)
        [[ "$OS_VER" -ge 7 ]] || error "CentOS/RHEL 7+ required. Found: $OS_VER"
        ;;
    *)
        warn "Untested OS: $OS_ID — proceeding anyway, but YMMV."
        ;;
esac
log "OS check passed: $OS_ID $OS_VER"

# ─── System resources ─────────────────────────────────────────────────────────
info "Checking system resources..."

RAM_MB=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)
CPU_COUNT=$(nproc)
DISK_GB=$(df -BG / | tail -1 | awk '{print $4}' | tr -d 'G')
KERNEL=$(uname -r)

info "RAM: ${RAM_MB}MB | CPUs: ${CPU_COUNT} | Disk free: ${DISK_GB}GB | Kernel: ${KERNEL}"

[[ $RAM_MB -lt 256 ]] && error "Minimum 256MB RAM required. Found: ${RAM_MB}MB"
[[ $DISK_GB -lt 2 ]]  && error "Minimum 2GB free disk required. Found: ${DISK_GB}GB"
log "Resources check passed"

# ─── Architecture ─────────────────────────────────────────────────────────────
ARCH=$(detect_arch)
info "Architecture: $ARCH ($(uname -m))"
creds_set "SYSTEM_ARCH" "$ARCH"
creds_set "SERVER_IP" "193.111.236.69"

# ─── Public IP verification ───────────────────────────────────────────────────
info "Detecting public IP..."
PUBLIC_IP=$(get_public_ip)
info "Detected public IP: $PUBLIC_IP"
creds_set "PUBLIC_IP" "$PUBLIC_IP"

# ─── Update package index ─────────────────────────────────────────────────────
info "Updating package index..."
pkg_update
log "Package index updated"

# ─── Core dependencies ────────────────────────────────────────────────────────
info "Installing core dependencies..."

PKGS_DEBIAN="curl wget git unzip tar gzip openssl ca-certificates gnupg2 lsb-release \
             software-properties-common apt-transport-https net-tools iproute2 \
             htop jq sqlite3 qrencode cron logrotate"

PKGS_RHEL="curl wget git unzip tar gzip openssl ca-certificates gnupg2 \
           net-tools iproute htop jq sqlite qrencode cronie logrotate"

case "$OS_ID" in
    ubuntu|debian|raspbian)
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $PKGS_DEBIAN 2>/dev/null || \
        DEBIAN_FRONTEND=noninteractive apt-get install -y $PKGS_DEBIAN
        ;;
    centos|rhel|rocky|almalinux|fedora)
        pkg_install $PKGS_RHEL
        ;;
esac
log "Core dependencies installed"

# ─── Optional: Docker detection ───────────────────────────────────────────────
if command -v docker &>/dev/null; then
    DOCKER_VER=$(docker --version 2>/dev/null | grep -oP '[\d.]+' | head -1)
    info "Docker already installed: v$DOCKER_VER"
    creds_set "DOCKER_INSTALLED" "yes"
    creds_set "DOCKER_VERSION"   "$DOCKER_VER"
else
    info "Docker not present — not needed for native 3x-ui install"
    creds_set "DOCKER_INSTALLED" "no"
fi

# ─── Python3 (needed by some tools) ──────────────────────────────────────────
if ! command -v python3 &>/dev/null; then
    info "Installing Python3..."
    pkg_install python3 2>/dev/null || true
fi

# ─── Timezone check ───────────────────────────────────────────────────────────
CURRENT_TZ=$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo "unknown")
info "Current timezone: $CURRENT_TZ"
# Set to UTC for consistency if not already set to something meaningful
if [[ "$CURRENT_TZ" == "Etc/UTC" || "$CURRENT_TZ" == "UTC" || "$CURRENT_TZ" == "unknown" ]]; then
    timedatectl set-timezone Asia/Tehran 2>/dev/null || \
    timedatectl set-timezone UTC 2>/dev/null || true
    log "Timezone configured"
fi

# ─── Enable NTP sync ──────────────────────────────────────────────────────────
if command -v timedatectl &>/dev/null; then
    timedatectl set-ntp true 2>/dev/null || true
    log "NTP synchronization enabled"
fi

# ─── Disable swap (performance) ───────────────────────────────────────────────
# Only if enough RAM is available
if [[ $RAM_MB -ge 1024 ]]; then
    swapoff -a 2>/dev/null || true
    sed -i '/swap/s/^/#/' /etc/fstab 2>/dev/null || true
    log "Swap disabled (sufficient RAM available)"
fi

# ─── Report ───────────────────────────────────────────────────────────────────
creds_set "OS_FULL"     "$OS_ID $OS_VER"
creds_set "RAM_MB"      "$RAM_MB"
creds_set "CPU_COUNT"   "$CPU_COUNT"
creds_set "KERNEL"      "$KERNEL"

echo -e "\n${GREEN}✓ System check complete. Ready for installation.${NC}"
echo -e "  OS: ${BOLD}$OS_ID $OS_VER${NC} | RAM: ${BOLD}${RAM_MB}MB${NC} | CPUs: ${BOLD}${CPU_COUNT}${NC} | Arch: ${BOLD}${ARCH}${NC}\n"
