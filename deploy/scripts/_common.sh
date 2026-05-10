#!/usr/bin/env bash
# =============================================================================
# SHARED FUNCTIONS — sourced by all step scripts
# =============================================================================

# ─── Colors ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

# ─── Logging ──────────────────────────────────────────────────────────────────
log()     { echo -e "${GREEN}[$(date '+%H:%M:%S')] ✓${NC} $*"; }
info()    { echo -e "${BLUE}[$(date '+%H:%M:%S')] ➤${NC} $*"; }
warn()    { echo -e "${YELLOW}[$(date '+%H:%M:%S')] ⚠${NC} $*"; }
error()   { echo -e "${RED}[$(date '+%H:%M:%S')] ✗ FATAL:${NC} $*"; exit 1; }
ok()      { echo -e "  ${GREEN}✓${NC} $*"; }
fail()    { echo -e "  ${RED}✗${NC} $*"; }
section() { echo -e "\n${CYAN}${BOLD}──────────────────────────────────────────────${NC}"; \
            echo -e "${CYAN}  $*${NC}"; \
            echo -e "${CYAN}${BOLD}──────────────────────────────────────────────${NC}\n"; }

# ─── Parse common args ────────────────────────────────────────────────────────
SCRIPTS_DIR=""
CONFIGS_DIR=""
CREDS_FILE="/root/.vless-credentials"
LOG_FILE="/var/log/vless-deploy.log"
# exported so step scripts and sourced helpers can reference them
export SCRIPTS_DIR CONFIGS_DIR CREDS_FILE LOG_FILE

while [[ $# -gt 0 ]]; do
    case "$1" in
        --scripts-dir) SCRIPTS_DIR="$2"; shift 2 ;;
        --configs-dir) CONFIGS_DIR="$2"; shift 2 ;;
        --creds-file)  CREDS_FILE="$2";  shift 2 ;;
        --log-file)    LOG_FILE="$2";    shift 2 ;;
        *) shift ;;
    esac
done

# ─── Credential store helpers ─────────────────────────────────────────────────
creds_set() { echo "${1}=${2}" >> "${CREDS_FILE}.tmp"; }
creds_get() {
    local key="$1"
    grep -m1 "^${key}=" "${CREDS_FILE}.tmp" 2>/dev/null | cut -d= -f2- || \
    grep -m1 "^${key}=" "${CREDS_FILE}" 2>/dev/null | cut -d= -f2- || echo ""
}

# ─── OS detection ─────────────────────────────────────────────────────────────
detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS_ID="${ID,,}"
        OS_VER="${VERSION_ID%%.*}"
        OS_CODENAME="${VERSION_CODENAME:-}"
    elif [[ -f /etc/redhat-release ]]; then
        OS_ID="rhel"
        OS_VER=$(grep -oP '\d+' /etc/redhat-release | head -1)
    else
        error "Cannot detect OS. Only Debian/Ubuntu/CentOS/RHEL supported."
    fi
    export OS_ID OS_VER OS_CODENAME
}

# ─── Package manager ──────────────────────────────────────────────────────────
pkg_install() {
    detect_os
    case "$OS_ID" in
        ubuntu|debian|raspbian)
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
            ;;
        centos|rhel|rocky|almalinux|fedora)
            if command -v dnf &>/dev/null; then
                dnf install -y "$@"
            else
                yum install -y "$@"
            fi
            ;;
        *) error "Unsupported OS: $OS_ID" ;;
    esac
}

pkg_update() {
    detect_os
    case "$OS_ID" in
        ubuntu|debian|raspbian)
            DEBIAN_FRONTEND=noninteractive apt-get update -qq
            ;;
        centos|rhel|rocky|almalinux|fedora)
            command -v dnf &>/dev/null && dnf makecache -q || yum makecache -q
            ;;
    esac
}

# ─── Service helpers ──────────────────────────────────────────────────────────
svc_enable()  { systemctl enable  "$1" 2>/dev/null || true; }
svc_start()   { systemctl start   "$1" 2>/dev/null || true; }
svc_restart() { systemctl restart "$1" 2>/dev/null || true; }
svc_reload()  { systemctl reload  "$1" 2>/dev/null || true; }
svc_running() { systemctl is-active --quiet "$1"; }

# ─── Network helpers ──────────────────────────────────────────────────────────
port_listening() { ss -tlnup 2>/dev/null | grep -q ":${1} "; }
get_public_ip()  { curl -fsS --max-time 5 https://api.ipify.org 2>/dev/null || \
                   curl -fsS --max-time 5 https://ifconfig.me  2>/dev/null || \
                   echo "193.111.236.69"; }

# ─── Random generators ────────────────────────────────────────────────────────
gen_uuid()      { cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen; }
gen_password()  { tr -dc 'A-Za-z0-9!@#%^&*' </dev/urandom | head -c "${1:-24}"; }
gen_hex()       { tr -dc '0-9a-f' </dev/urandom | head -c "${1:-16}"; }
gen_base64()    { tr -dc 'A-Za-z0-9+/' </dev/urandom | head -c "${1:-32}"; }

# ─── Wait helpers ─────────────────────────────────────────────────────────────
wait_for_port() {
    local port="$1" timeout="${2:-30}"
    local count=0
    info "Waiting for port $port..."
    while ! ss -tlnup 2>/dev/null | grep -q ":${port} "; do
        sleep 1
        (( count++ )) && [[ $count -ge $timeout ]] && { warn "Timeout waiting for port $port"; return 1; }
    done
    log "Port $port is listening"
}

wait_for_service() {
    local svc="$1" timeout="${2:-30}"
    local count=0
    info "Waiting for service: $svc..."
    while ! systemctl is-active --quiet "$svc"; do
        sleep 1
        (( count++ )) && [[ $count -ge $timeout ]] && { warn "Timeout waiting for $svc"; return 1; }
    done
    log "Service $svc is active"
}

# ─── Architecture detection ───────────────────────────────────────────────────
detect_arch() {
    local arch; arch=$(uname -m)
    case "$arch" in
        x86_64)          echo "amd64"   ;;
        aarch64|arm64)   echo "arm64"   ;;
        armv7l)          echo "armv7"   ;;
        armv6l)          echo "armv6"   ;;
        *)               echo "amd64"   ;;  # default
    esac
}
