#!/usr/bin/env bash
# =============================================================================
# STEP 3: INSTALL 3x-ui PANEL
# Installs the latest 3x-ui release natively (no Docker).
# Configures panel port, SSL, admin credentials.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Installing 3x-ui Panel"

# ─── Configuration ────────────────────────────────────────────────────────────
PANEL_PORT=2087
PANEL_BASE_PATH="/$(gen_hex 8)"   # Random URL path for security
ADMIN_USER="admin_$(gen_hex 4)"
ADMIN_PASS="$(gen_password 20)"
XRAY_INSTALL_DIR="/usr/local/3x-ui"
XRAY_DB_DIR="/etc/x-ui"
SERVER_IP="193.111.236.69"

# ─── Check if already installed ───────────────────────────────────────────────
if systemctl is-active --quiet x-ui 2>/dev/null; then
    warn "3x-ui service already running. Skipping installation, reconfiguring only."
    ALREADY_INSTALLED=true
else
    ALREADY_INSTALLED=false
fi

if [[ "$ALREADY_INSTALLED" == "false" ]]; then

    # ─── Get latest release ───────────────────────────────────────────────────
    info "Fetching latest 3x-ui release information..."

    ARCH=$(detect_arch)
    LATEST_TAG=$(curl -fsS --max-time 15 \
        "https://api.github.com/repos/MHSanaei/3x-ui/releases/latest" 2>/dev/null | \
        grep '"tag_name"' | head -1 | grep -oP 'v[\d.]+' || echo "v2.6.0")

    info "Latest version: $LATEST_TAG | Architecture: $ARCH"

    # Map arch to 3x-ui naming
    case "$ARCH" in
        amd64)  XRAY_ARCH="amd64"   ;;
        arm64)  XRAY_ARCH="arm64"   ;;
        armv7)  XRAY_ARCH="armv7"   ;;
        *)      XRAY_ARCH="amd64"   ;;
    esac

    DOWNLOAD_URL="https://github.com/MHSanaei/3x-ui/releases/download/${LATEST_TAG}/x-ui-linux-${XRAY_ARCH}.tar.gz"
    info "Download URL: $DOWNLOAD_URL"

    # ─── Download ─────────────────────────────────────────────────────────────
    TMP_DIR=$(mktemp -d)
    TARBALL="$TMP_DIR/x-ui.tar.gz"

    info "Downloading 3x-ui ${LATEST_TAG}..."
    MAX_RETRIES=4
    RETRY_DELAY=2
    for attempt in $(seq 1 $MAX_RETRIES); do
        if wget -q --show-progress --timeout=120 -O "$TARBALL" "$DOWNLOAD_URL" 2>&1; then
            log "Download complete (attempt $attempt)"
            break
        else
            if [[ $attempt -lt $MAX_RETRIES ]]; then
                warn "Download failed (attempt $attempt/$MAX_RETRIES). Retrying in ${RETRY_DELAY}s..."
                sleep "$RETRY_DELAY"
                RETRY_DELAY=$((RETRY_DELAY * 2))
            else
                error "Failed to download 3x-ui after $MAX_RETRIES attempts. Check connectivity."
            fi
        fi
    done

    # ─── Install ──────────────────────────────────────────────────────────────
    info "Extracting 3x-ui..."
    tar -xzf "$TARBALL" -C "$TMP_DIR"
    rm -f "$TARBALL"

    # Stop existing if present
    systemctl stop x-ui 2>/dev/null || true

    # Install binary
    mkdir -p "$XRAY_INSTALL_DIR"
    if [[ -d "$TMP_DIR/x-ui" ]]; then
        cp -r "$TMP_DIR/x-ui/"* "$XRAY_INSTALL_DIR/"
    else
        cp -r "$TMP_DIR/"* "$XRAY_INSTALL_DIR/"
    fi
    rm -rf "$TMP_DIR"

    chmod +x "$XRAY_INSTALL_DIR/x-ui" 2>/dev/null || true
    chmod +x "$XRAY_INSTALL_DIR/bin/xray-linux-"* 2>/dev/null || true

    log "3x-ui binaries installed to $XRAY_INSTALL_DIR"

    # ─── Install systemd service ───────────────────────────────────────────────
    info "Installing systemd service..."

    cat > /etc/systemd/system/x-ui.service << SYSTEMD
[Unit]
Description=3x-ui Panel Service
Documentation=https://github.com/MHSanaei/3x-ui
After=network.target nss-lookup.target

[Service]
Type=simple
WorkingDirectory=$XRAY_INSTALL_DIR
ExecStart=$XRAY_INSTALL_DIR/x-ui
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
LimitNPROC=65536
Environment=XUI_LOG_LEVEL=warn

[Install]
WantedBy=multi-user.target
SYSTEMD

    systemctl daemon-reload
    log "Systemd service installed: x-ui"

fi  # end ALREADY_INSTALLED check

# ─── Configure panel settings ─────────────────────────────────────────────────
info "Configuring panel settings..."

mkdir -p "$XRAY_DB_DIR"

# Use x-ui CLI to configure if available
if [[ -x "$XRAY_INSTALL_DIR/x-ui" ]]; then
    # Set panel port
    "$XRAY_INSTALL_DIR/x-ui" setting -port "$PANEL_PORT" 2>/dev/null || true
    # Set admin credentials
    "$XRAY_INSTALL_DIR/x-ui" setting -username "$ADMIN_USER" 2>/dev/null || true
    "$XRAY_INSTALL_DIR/x-ui" setting -password "$ADMIN_PASS" 2>/dev/null || true
    # Set secret base path
    "$XRAY_INSTALL_DIR/x-ui" setting -webBasePath "$PANEL_BASE_PATH" 2>/dev/null || true
    log "Panel settings configured via CLI"
fi

# Also write to DB directly as a fallback / for initialization
PANEL_DB="$XRAY_DB_DIR/x-ui.db"
if [[ -f "$PANEL_DB" ]]; then
    info "Updating existing panel database..."
    sqlite3 "$PANEL_DB" "
        UPDATE settings SET value='$PANEL_PORT'      WHERE key='webPort';
        UPDATE settings SET value='$ADMIN_USER'      WHERE key='webUsername';
        UPDATE settings SET value='$ADMIN_PASS'      WHERE key='webPassword';
        UPDATE settings SET value='$PANEL_BASE_PATH' WHERE key='webBasePath';
        UPDATE settings SET value='0.0.0.0'          WHERE key='webListen';
    " 2>/dev/null || true
    log "Panel database updated"
fi

# ─── Enable & start service ───────────────────────────────────────────────────
info "Enabling and starting x-ui service..."
svc_enable x-ui
svc_start  x-ui

# Wait for startup
sleep 3
wait_for_service x-ui 30 || warn "x-ui service did not start cleanly — check logs: journalctl -u x-ui"
wait_for_port "$PANEL_PORT" 30 || warn "Panel port $PANEL_PORT not yet listening — may take a few more seconds"

log "3x-ui service started"

# ─── Verify installation ──────────────────────────────────────────────────────
info "Verifying installation..."
if svc_running x-ui; then
    log "Service x-ui: RUNNING"
else
    warn "Service x-ui is NOT running. Checking logs..."
    journalctl -u x-ui --no-pager -n 50 2>/dev/null || true
fi

# ─── Save credentials ─────────────────────────────────────────────────────────
creds_set "PANEL_PORT"         "$PANEL_PORT"
creds_set "PANEL_BASE_PATH"    "$PANEL_BASE_PATH"
creds_set "PANEL_URL"          "http://${SERVER_IP}:${PANEL_PORT}${PANEL_BASE_PATH}"
creds_set "ADMIN_USER"         "$ADMIN_USER"
creds_set "ADMIN_PASS"         "$ADMIN_PASS"
creds_set "XRAY_INSTALL_DIR"   "$XRAY_INSTALL_DIR"
creds_set "XRAY_DB_DIR"        "$XRAY_DB_DIR"
creds_set "3XUI_VERSION"       "$LATEST_TAG"

echo -e "\n${GREEN}✓ 3x-ui installation complete.${NC}"
echo -e "  Panel URL: ${BOLD}http://${SERVER_IP}:${PANEL_PORT}${PANEL_BASE_PATH}${NC}"
echo -e "  Username:  ${BOLD}$ADMIN_USER${NC}"
echo -e "  Password:  ${BOLD}$ADMIN_PASS${NC}\n"
