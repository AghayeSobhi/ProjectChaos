#!/usr/bin/env bash
# =============================================================================
# VLESS VPN PANEL - MASTER DEPLOYMENT ORCHESTRATOR
# Target: 193.111.236.69 | Panel: 3x-ui | Protocol: VLESS + Reality
# =============================================================================
set -euo pipefail

# ─── Colors ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

# ─── Paths ────────────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$SCRIPT_DIR/scripts"
CONFIGS_DIR="$SCRIPT_DIR/configs"
LOG_FILE="/var/log/vless-deploy-$(date +%Y%m%d_%H%M%S).log"
CREDS_FILE="/root/.vless-credentials"
STATE_FILE="/root/.vless-deploy-state"

# ─── Logging ──────────────────────────────────────────────────────────────────
exec > >(tee -a "$LOG_FILE") 2>&1

log()     { echo -e "${GREEN}[$(date '+%H:%M:%S')] ✓${NC} $*"; }
info()    { echo -e "${BLUE}[$(date '+%H:%M:%S')] ➤${NC} $*"; }
warn()    { echo -e "${YELLOW}[$(date '+%H:%M:%S')] ⚠${NC} $*"; }
error()   { echo -e "${RED}[$(date '+%H:%M:%S')] ✗ FATAL:${NC} $*"; exit 1; }
section() { echo -e "\n${CYAN}${BOLD}══════════════════════════════════════════════${NC}"; \
            echo -e "${CYAN}${BOLD}  $*${NC}"; \
            echo -e "${CYAN}${BOLD}══════════════════════════════════════════════${NC}\n"; }

# ─── Guard: must be root ──────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && error "This script must be run as root. Use: sudo bash deploy.sh"

# ─── Guard: must be Linux ─────────────────────────────────────────────────────
[[ "$(uname -s)" != "Linux" ]] && error "This script only runs on Linux."

# ─── Banner ───────────────────────────────────────────────────────────────────
clear
echo -e "${CYAN}${BOLD}"
cat << 'BANNER'
 ██╗   ██╗██╗     ███████╗███████╗███████╗    ██╗   ██╗██████╗ ███╗   ██╗
 ██║   ██║██║     ██╔════╝██╔════╝██╔════╝    ██║   ██║██╔══██╗████╗  ██║
 ██║   ██║██║     █████╗  ███████╗███████╗    ██║   ██║██████╔╝██╔██╗ ██║
 ╚██╗ ██╔╝██║     ██╔══╝  ╚════██║╚════██║    ╚██╗ ██╔╝██╔═══╝ ██║╚██╗██║
  ╚████╔╝ ███████╗███████╗███████║███████║     ╚████╔╝ ██║     ██║ ╚████║
   ╚═══╝  ╚══════╝╚══════╝╚══════╝╚══════╝      ╚═══╝  ╚═╝     ╚═╝  ╚═══╝
         VLESS + Reality  ·  3x-ui Panel  ·  Production Deployment
BANNER
echo -e "${NC}"
echo -e "${YELLOW}  Server: 193.111.236.69  |  $(date)${NC}\n"

# ─── Pre-flight check ─────────────────────────────────────────────────────────
section "PRE-FLIGHT CHECK"

info "Verifying internet connectivity..."
if ! curl -fsS --max-time 10 https://1.1.1.1 >/dev/null 2>&1; then
    warn "Direct HTTPS unreachable, trying HTTP..."
    curl -fsS --max-time 10 http://1.1.1.1 >/dev/null 2>&1 || error "No internet connectivity detected."
fi
log "Internet connectivity: OK"

info "Checking script dependencies..."
for dep in curl wget bash grep sed awk; do
    command -v "$dep" >/dev/null 2>&1 || { warn "Missing: $dep — installing..."; apt-get install -y "$dep" 2>/dev/null || true; }
done
log "Script dependencies: OK"

info "Verifying scripts are executable..."
chmod +x "$SCRIPTS_DIR"/*.sh 2>/dev/null || true
log "Script permissions: OK"

# ─── State tracking ───────────────────────────────────────────────────────────
touch "$STATE_FILE"
step_done() { grep -qxF "$1" "$STATE_FILE" 2>/dev/null; }
mark_done() { echo "$1" >> "$STATE_FILE"; }

run_step() {
    local step_id="$1"
    local script="$2"
    local desc="$3"

    if step_done "$step_id"; then
        warn "Step '$desc' already completed — skipping. (Delete $STATE_FILE to re-run all steps)"
        return 0
    fi

    section "$desc"
    bash "$SCRIPTS_DIR/$script" \
        --scripts-dir "$SCRIPTS_DIR" \
        --configs-dir "$CONFIGS_DIR" \
        --creds-file  "$CREDS_FILE" \
        --log-file    "$LOG_FILE"

    mark_done "$step_id"
    log "Step completed: $desc"
}

# ─── Run all deployment steps ─────────────────────────────────────────────────

run_step "00_backup"         "00-backup.sh"           "STEP 0: Backup Existing Configuration"
run_step "01_system_check"   "01-system-check.sh"     "STEP 1: System Check & Dependencies"
run_step "02_optimize"       "02-system-optimize.sh"  "STEP 2: System Optimization (BBR, Sysctl)"
run_step "03_install_3xui"   "03-install-3xui.sh"     "STEP 3: Install 3x-ui Panel"
run_step "04_configure_xray" "04-configure-xray.sh"   "STEP 4: Configure VLESS + Reality"
run_step "05_firewall"       "05-configure-firewall.sh" "STEP 5: Configure Firewall (UFW)"
run_step "06_fail2ban"       "06-install-fail2ban.sh" "STEP 6: Install & Configure Fail2ban"
run_step "07_autostart"      "07-autostart.sh"        "STEP 7: Configure Auto-start & Watchdog"
run_step "08_verify"         "08-verify.sh"           "STEP 8: Verify Installation"

# ─── Final report ─────────────────────────────────────────────────────────────
section "STEP 9: GENERATING FINAL REPORT"
bash "$SCRIPTS_DIR/09-report.sh" \
    --creds-file "$CREDS_FILE" \
    --log-file   "$LOG_FILE"

echo -e "\n${GREEN}${BOLD}════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}${BOLD}  DEPLOYMENT COMPLETE — Full log: $LOG_FILE${NC}"
echo -e "${GREEN}${BOLD}  Credentials saved: $CREDS_FILE${NC}"
echo -e "${GREEN}${BOLD}════════════════════════════════════════════════════════${NC}\n"
