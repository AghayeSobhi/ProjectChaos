#!/usr/bin/env bash
# =============================================================================
# STEP 2: SYSTEM OPTIMIZATION
# BBR congestion control, TCP/UDP tuning, kernel parameters for VPN workloads.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "System Optimization: BBR + Network Tuning"

# ─── BBR availability check ───────────────────────────────────────────────────
KERNEL_MAJ=$(uname -r | cut -d. -f1)
KERNEL_MIN=$(uname -r | cut -d. -f2)
KERNEL_NUM=$((KERNEL_MAJ * 100 + KERNEL_MIN))

info "Kernel version: $(uname -r) (numeric: $KERNEL_NUM)"

BBR_SUPPORTED=false
if [[ $KERNEL_NUM -ge 415 ]]; then
    # BBR needs 4.9+; BBR2/BBRv2 in 5.x+
    if modprobe tcp_bbr 2>/dev/null; then
        BBR_SUPPORTED=true
        log "BBR module loaded successfully"
    else
        warn "BBR module not loadable (may already be built-in)"
        if grep -q "bbr" /proc/sys/net/ipv4/tcp_allowed_congestion_control 2>/dev/null; then
            BBR_SUPPORTED=true
            log "BBR already available in kernel"
        fi
    fi
else
    warn "Kernel $KERNEL_MAJ.$KERNEL_MIN is too old for BBR (need 4.9+). Skipping BBR."
fi

# ─── Write sysctl config ──────────────────────────────────────────────────────
info "Writing optimized sysctl configuration..."

SYSCTL_CONF="/etc/sysctl.d/99-vless-optimize.conf"

cat > "$SYSCTL_CONF" << 'SYSCTL'
# ═══════════════════════════════════════════════════════
#  VLESS VPN System Optimization — managed by deploy.sh
# ═══════════════════════════════════════════════════════

# ─── TCP Buffer Sizes ─────────────────────────────────
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.core.rmem_max     = 67108864
net.core.wmem_max     = 67108864
net.core.netdev_max_backlog   = 250000
net.core.somaxconn            = 65535

net.ipv4.tcp_rmem = 4096 87380 67108864
net.ipv4.tcp_wmem = 4096 65536 67108864

# ─── TCP Performance ──────────────────────────────────
net.ipv4.tcp_fastopen           = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing        = 1
net.ipv4.tcp_syncookies         = 1
net.ipv4.tcp_timestamps         = 1
net.ipv4.tcp_sack               = 1
net.ipv4.tcp_fack               = 1
net.ipv4.tcp_window_scaling     = 1
net.ipv4.tcp_adv_win_scale      = 1
net.ipv4.tcp_moderate_rcvbuf    = 1
net.ipv4.tcp_keepalive_time     = 300
net.ipv4.tcp_keepalive_intvl    = 30
net.ipv4.tcp_keepalive_probes   = 5
net.ipv4.tcp_max_syn_backlog    = 8192
net.ipv4.tcp_max_tw_buckets     = 5000
net.ipv4.tcp_tw_reuse           = 1
net.ipv4.tcp_fin_timeout        = 15
net.ipv4.tcp_no_metrics_save    = 1

# ─── IP forwarding (for routing/VPN) ──────────────────
net.ipv4.ip_forward             = 1
net.ipv6.conf.all.forwarding    = 1

# ─── Security hardening ───────────────────────────────
net.ipv4.conf.all.rp_filter     = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1

# ─── File descriptor limits ───────────────────────────
fs.file-max = 1048576
fs.inotify.max_user_instances = 8192

# ─── UDP buffer (for QUIC/UDP-based protocols) ────────
net.core.optmem_max = 81920
SYSCTL

# ─── Add BBR if supported ─────────────────────────────────────────────────────
if [[ "$BBR_SUPPORTED" == "true" ]]; then
    cat >> "$SYSCTL_CONF" << 'BBR'

# ─── BBR Congestion Control ───────────────────────────
net.core.default_qdisc          = fq
net.ipv4.tcp_congestion_control = bbr
BBR
    log "BBR configuration added"
else
    cat >> "$SYSCTL_CONF" << 'CUBIC'

# ─── Congestion Control (BBR not available) ───────────
net.core.default_qdisc          = fq_codel
net.ipv4.tcp_congestion_control = cubic
CUBIC
    warn "Using cubic + fq_codel (BBR not available on this kernel)"
fi

# ─── Apply sysctl settings ────────────────────────────────────────────────────
info "Applying sysctl settings..."
sysctl -p "$SYSCTL_CONF" 2>&1 | grep -v "No such file" || true
log "Sysctl settings applied"

# ─── Verify BBR ───────────────────────────────────────────────────────────────
if [[ "$BBR_SUPPORTED" == "true" ]]; then
    ACTIVE_CC=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
    ACTIVE_QD=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "unknown")
    if [[ "$ACTIVE_CC" == "bbr" ]]; then
        log "BBR active: congestion_control=$ACTIVE_CC | qdisc=$ACTIVE_QD"
        creds_set "BBR_ENABLED" "yes"
    else
        warn "BBR not active yet (current: $ACTIVE_CC). May need reboot."
        creds_set "BBR_ENABLED" "pending-reboot"
    fi
else
    creds_set "BBR_ENABLED" "no"
fi

# ─── System limits (ulimit) ───────────────────────────────────────────────────
info "Configuring system limits..."

LIMITS_FILE="/etc/security/limits.d/99-vless.conf"
cat > "$LIMITS_FILE" << 'LIMITS'
# VLESS VPN — File descriptor and process limits
*    soft nofile 1048576
*    hard nofile 1048576
*    soft nproc  65536
*    hard nproc  65536
root soft nofile 1048576
root hard nofile 1048576
root soft nproc  65536
root hard nproc  65536
LIMITS
log "System limits configured: $LIMITS_FILE"

# ─── Systemd service limits override ─────────────────────────────────────────
SYSTEMD_CONF_DIR="/etc/systemd/system.conf.d"
mkdir -p "$SYSTEMD_CONF_DIR"
cat > "$SYSTEMD_CONF_DIR/99-vless-limits.conf" << 'SDLIMITS'
[Manager]
DefaultLimitNOFILE=1048576
DefaultLimitNPROC=65536
SDLIMITS
log "Systemd limits configured"

# ─── Persist modules ──────────────────────────────────────────────────────────
if [[ "$BBR_SUPPORTED" == "true" ]]; then
    MODULES_FILE="/etc/modules-load.d/bbr.conf"
    echo "tcp_bbr" > "$MODULES_FILE"
    log "BBR module persist configured: $MODULES_FILE"
fi

# ─── Reload systemd ───────────────────────────────────────────────────────────
systemctl daemon-reload 2>/dev/null || true

echo -e "\n${GREEN}✓ System optimization complete.${NC}"
echo -e "  BBR: ${BOLD}$(creds_get BBR_ENABLED)${NC} | TCP FastOpen: ${BOLD}enabled${NC} | IP Forward: ${BOLD}enabled${NC}\n"
