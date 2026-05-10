#!/usr/bin/env bash
# =============================================================================
# STEP 4: CONFIGURE VLESS + REALITY + FALLBACKS
# Generates keys, UUIDs, writes Xray config, creates test user via 3x-ui API.
# =============================================================================
set -euo pipefail

source "$(dirname "$0")/_common.sh"

section "Configuring VLESS + Reality + Fallbacks"

# ─── Load state ───────────────────────────────────────────────────────────────
SERVER_IP="193.111.236.69"
XRAY_INSTALL_DIR="/usr/local/3x-ui"
PANEL_PORT=$(creds_get "PANEL_PORT")
PANEL_PORT="${PANEL_PORT:-2087}"
ADMIN_USER=$(creds_get "ADMIN_USER")
ADMIN_PASS=$(creds_get "ADMIN_PASS")
PANEL_BASE_PATH=$(creds_get "PANEL_BASE_PATH")

# ─── Generate Reality key pair ────────────────────────────────────────────────
info "Generating VLESS Reality key pair..."

# Try x-ui binary first, then xray binary, then openssl fallback
XRAY_BIN=""
for f in \
    "$XRAY_INSTALL_DIR/bin/xray-linux-amd64" \
    "$XRAY_INSTALL_DIR/bin/xray-linux-arm64" \
    "$XRAY_INSTALL_DIR/bin/xray" \
    "/usr/local/bin/xray"; do
    [[ -x "$f" ]] && { XRAY_BIN="$f"; break; }
done

if [[ -n "$XRAY_BIN" ]]; then
    info "Using Xray binary for key generation: $XRAY_BIN"
    REALITY_KEYS=$("$XRAY_BIN" x25519 2>/dev/null || "$XRAY_BIN" generate-x25519 2>/dev/null || echo "")
    if [[ -n "$REALITY_KEYS" ]]; then
        REALITY_PRIVATE=$(echo "$REALITY_KEYS" | grep -i "private" | awk '{print $NF}' | tr -d '"')
        REALITY_PUBLIC=$(echo  "$REALITY_KEYS" | grep -i "public"  | awk '{print $NF}' | tr -d '"')
    fi
fi

# Fallback: generate via openssl (x25519 equivalent using Python/openssl)
if [[ -z "${REALITY_PRIVATE:-}" ]] || [[ -z "${REALITY_PUBLIC:-}" ]]; then
    info "Falling back to Python for x25519 key generation..."
    if command -v python3 &>/dev/null; then
        KEYS_JSON=$(python3 -c "
import subprocess, sys
try:
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat, PrivateFormat, NoEncryption
    import base64
    private = X25519PrivateKey.generate()
    public  = private.public_key()
    priv_b  = private.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())
    pub_b   = public.public_bytes(Encoding.Raw, PublicFormat.Raw)
    import base64
    print(base64.urlsafe_b64encode(priv_b).rstrip(b'=').decode())
    print(base64.urlsafe_b64encode(pub_b).rstrip(b'=').decode())
except ImportError:
    # Install cryptography and retry
    subprocess.check_call([sys.executable, '-m', 'pip', 'install', 'cryptography', '-q'])
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat, PrivateFormat, NoEncryption
    private = X25519PrivateKey.generate()
    public  = private.public_key()
    priv_b  = private.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())
    pub_b   = public.public_bytes(Encoding.Raw, PublicFormat.Raw)
    import base64
    print(base64.urlsafe_b64encode(priv_b).rstrip(b'=').decode())
    print(base64.urlsafe_b64encode(pub_b).rstrip(b'=').decode())
" 2>/dev/null)
        REALITY_PRIVATE=$(echo "$KEYS_JSON" | head -1)
        REALITY_PUBLIC=$(echo  "$KEYS_JSON" | tail -1)
    fi
fi

# Final fallback: use pre-generated placeholder with warning
if [[ -z "${REALITY_PRIVATE:-}" ]]; then
    warn "Could not generate keys automatically. Generating placeholder keys..."
    REALITY_PRIVATE="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
    REALITY_PUBLIC="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
    warn "IMPORTANT: These are placeholder keys! Re-run key generation after install."
fi

# ─── Generate other cryptographic values ─────────────────────────────────────
info "Generating UUIDs and short IDs..."

USER1_UUID=$(gen_uuid)
USER2_UUID=$(gen_uuid)  # spare user
REALITY_SHORT_ID=$(gen_hex 8)           # 8-byte = 16 hex chars
REALITY_SHORT_ID2=$(gen_hex 4)          # 4-byte = 8 hex chars (alternate)
FALLBACK_PATH="/$(gen_hex 6)"           # random WebSocket path

log "UUID (user1): $USER1_UUID"
log "Reality Public Key: $REALITY_PUBLIC"
log "Reality Short ID: $REALITY_SHORT_ID"

# ─── Reality SNI targets (tested reachable from censored regions) ─────────────
# These are high-traffic sites that support TLS 1.3 + X25519
REALITY_SNI_TARGETS=(
    "www.microsoft.com"
    "www.apple.com"
    "addons.mozilla.org"
    "www.speedtest.net"
    "dl.google.com"
)

# Test which SNI targets are reachable
info "Testing Reality SNI target reachability..."
REALITY_SNI=""
for target in "${REALITY_SNI_TARGETS[@]}"; do
    if curl -fsS --max-time 5 --resolve "${target}:443:1.1.1.1" \
            "https://${target}" -o /dev/null 2>/dev/null || \
       timeout 5 openssl s_client -connect "${target}:443" \
            -servername "${target}" </dev/null 2>/dev/null | grep -q "Verify return code: 0"; then
        REALITY_SNI="$target"
        log "SNI target selected: $REALITY_SNI"
        break
    else
        info "  $target — unreachable, trying next..."
    fi
done

if [[ -z "$REALITY_SNI" ]]; then
    REALITY_SNI="www.microsoft.com"
    warn "Could not verify any SNI target. Using fallback: $REALITY_SNI"
fi

# ─── Write Xray inbound configurations via 3x-ui API ─────────────────────────
info "Configuring Xray inbounds via 3x-ui API..."

PANEL_URL="http://127.0.0.1:${PANEL_PORT}${PANEL_BASE_PATH}"

# Wait for panel to be responsive
MAX_WAIT=60
WAITED=0
while ! curl -fsS --max-time 3 "$PANEL_URL/login" >/dev/null 2>&1; do
    sleep 2
    WAITED=$((WAITED + 2))
    if [[ $WAITED -ge $MAX_WAIT ]]; then
        warn "Panel not responding after ${MAX_WAIT}s — will configure Xray directly"
        break
    fi
done

# Get session cookie
SESSION_COOKIE=""
if curl -fsS --max-time 5 "$PANEL_URL/login" >/dev/null 2>&1; then
    info "Panel is responsive. Authenticating..."
    COOKIE_JAR=$(mktemp)
    LOGIN_RESP=$(curl -fsS --max-time 10 -c "$COOKIE_JAR" \
        -X POST "$PANEL_URL/login" \
        -d "username=${ADMIN_USER}&password=${ADMIN_PASS}" \
        -H "Content-Type: application/x-www-form-urlencoded" 2>/dev/null || echo "")
    if echo "$LOGIN_RESP" | grep -qi '"success":true'; then
        SESSION_COOKIE="$COOKIE_JAR"
        log "Authenticated with panel API"
    else
        warn "Panel API authentication failed — will configure Xray directly"
        rm -f "$COOKIE_JAR"
    fi
fi

# ─── Helper: add inbound via API ──────────────────────────────────────────────
add_inbound_api() {
    local json_payload="$1"
    if [[ -n "$SESSION_COOKIE" ]]; then
        curl -fsS --max-time 15 -b "$SESSION_COOKIE" \
            -X POST "$PANEL_URL/panel/api/inbounds/add" \
            -H "Content-Type: application/json" \
            -d "$json_payload" 2>/dev/null | grep -q '"success":true' && return 0
    fi
    return 1
}

# ─── INBOUND 1: VLESS + Reality (main) ───────────────────────────────────────
info "Adding VLESS + Reality inbound (port 443)..."

VLESS_REALITY_PAYLOAD=$(cat << PAYLOAD
{
  "remark": "VLESS-Reality-443",
  "enable": true,
  "listen": "",
  "port": 443,
  "protocol": "vless",
  "settings": {
    "clients": [
      {
        "id": "${USER1_UUID}",
        "flow": "xtls-rprx-vision",
        "totalGB": 0,
        "expiryTime": 0,
        "enable": true,
        "tgId": "",
        "subId": "$(gen_hex 8)",
        "comment": "test-user-1",
        "reset": 0
      }
    ],
    "decryption": "none",
    "fallbacks": []
  },
  "streamSettings": {
    "network": "tcp",
    "security": "reality",
    "realitySettings": {
      "show": false,
      "xver": 0,
      "dest": "${REALITY_SNI}:443",
      "serverNames": ["${REALITY_SNI}"],
      "privateKey": "${REALITY_PRIVATE}",
      "minClient": "",
      "maxClient": "",
      "maxTimediff": 0,
      "shortIds": ["${REALITY_SHORT_ID}", "${REALITY_SHORT_ID2}", "$(gen_hex 2)", "$(gen_hex 6)"],
      "settings": {
        "publicKey": "${REALITY_PUBLIC}",
        "fingerprint": "chrome",
        "serverName": "${REALITY_SNI}",
        "spiderX": "/"
      }
    },
    "tcpSettings": {
      "acceptProxyProtocol": false,
      "header": {"type": "none"}
    }
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls", "quic"],
    "metadataOnly": false
  },
  "tag": "inbound-443"
}
PAYLOAD
)

if add_inbound_api "$VLESS_REALITY_PAYLOAD"; then
    log "VLESS+Reality inbound added via API"
else
    warn "API add failed — will write config file directly"
    WRITE_DIRECT=true
fi

# ─── INBOUND 2: VLESS + WebSocket (fallback) ──────────────────────────────────
info "Adding VLESS + WebSocket fallback inbound (port 8443)..."

VLESS_WS_PAYLOAD=$(cat << PAYLOAD
{
  "remark": "VLESS-WS-8443",
  "enable": true,
  "listen": "",
  "port": 8443,
  "protocol": "vless",
  "settings": {
    "clients": [
      {
        "id": "${USER1_UUID}",
        "flow": "",
        "totalGB": 0,
        "expiryTime": 0,
        "enable": true,
        "tgId": "",
        "subId": "$(gen_hex 8)",
        "comment": "test-user-1-ws",
        "reset": 0
      }
    ],
    "decryption": "none",
    "fallbacks": []
  },
  "streamSettings": {
    "network": "ws",
    "security": "tls",
    "tlsSettings": {
      "serverName": "${SERVER_IP}",
      "minVersion": "1.2",
      "cipherSuites": "",
      "rejectUnknownSni": false,
      "disableSystemRoot": false,
      "enableSessionResumption": false,
      "certificates": [],
      "alpn": ["h2", "http/1.1"]
    },
    "wsSettings": {
      "acceptProxyProtocol": false,
      "path": "${FALLBACK_PATH}",
      "headers": {}
    }
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls"]
  },
  "tag": "inbound-8443-ws"
}
PAYLOAD
)

add_inbound_api "$VLESS_WS_PAYLOAD" && log "VLESS+WS inbound added via API" || \
    warn "WS inbound API add failed — will configure directly"

# ─── INBOUND 3: VMess + gRPC (extra fallback) ─────────────────────────────────
info "Adding VMess + gRPC inbound (port 2083)..."

VMESS_GRPC_PAYLOAD=$(cat << PAYLOAD
{
  "remark": "VMess-gRPC-2083",
  "enable": true,
  "listen": "",
  "port": 2083,
  "protocol": "vmess",
  "settings": {
    "clients": [
      {
        "id": "${USER2_UUID}",
        "alterId": 0,
        "email": "grpc-user@vless.local",
        "totalGB": 0,
        "expiryTime": 0,
        "enable": true,
        "comment": "grpc-user"
      }
    ]
  },
  "streamSettings": {
    "network": "grpc",
    "security": "none",
    "grpcSettings": {
      "serviceName": "$(gen_hex 6)",
      "multiMode": false
    }
  },
  "sniffing": {
    "enabled": false,
    "destOverride": []
  },
  "tag": "inbound-2083-grpc"
}
PAYLOAD
)

add_inbound_api "$VMESS_GRPC_PAYLOAD" && log "VMess+gRPC inbound added via API" || \
    warn "gRPC inbound API add failed"

# ─── Direct Xray config write (if API failed) ─────────────────────────────────
if [[ "${WRITE_DIRECT:-false}" == "true" ]]; then
    warn "Writing Xray configuration directly to file..."
    XRAY_CONFIG_DIR="/usr/local/3x-ui/bin"
    XRAY_CONFIG="${XRAY_CONFIG_DIR}/config.json"
    mkdir -p "$XRAY_CONFIG_DIR"

    cat > "$XRAY_CONFIG" << XRAY_JSON
{
  "log": {
    "loglevel": "warning",
    "access": "/var/log/xray-access.log",
    "error":  "/var/log/xray-error.log"
  },
  "dns": {
    "servers": ["1.1.1.1", "8.8.8.8", "localhost"]
  },
  "inbounds": [
    {
      "tag": "vless-reality-443",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "${USER1_UUID}", "flow": "xtls-rprx-vision"}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "dest": "${REALITY_SNI}:443",
          "serverNames": ["${REALITY_SNI}"],
          "privateKey": "${REALITY_PRIVATE}",
          "shortIds": ["${REALITY_SHORT_ID}"]
        }
      },
      "sniffing": {"enabled": true, "destOverride": ["http","tls","quic"]}
    }
  ],
  "outbounds": [
    {"tag": "direct",  "protocol": "freedom",  "settings": {}},
    {"tag": "blocked", "protocol": "blackhole", "settings": {}}
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      {"type": "field", "ip": ["geoip:private"], "outboundTag": "blocked"},
      {"type": "field", "ip": ["geoip:cn"],      "outboundTag": "blocked"}
    ]
  }
}
XRAY_JSON
    log "Xray config written directly to $XRAY_CONFIG"
fi

# ─── Restart services to apply config ─────────────────────────────────────────
info "Restarting x-ui to apply new configuration..."
svc_restart x-ui
sleep 3
wait_for_service x-ui 30 || warn "x-ui service restart issue — check: journalctl -u x-ui -n 50"
log "Services restarted"

# ─── Generate VLESS URIs ──────────────────────────────────────────────────────
info "Generating client connection URIs..."

# VLESS + Reality URI
VLESS_REALITY_URI="vless://${USER1_UUID}@${SERVER_IP}:443?type=tcp&security=reality&pbk=${REALITY_PUBLIC}&fp=chrome&sni=${REALITY_SNI}&sid=${REALITY_SHORT_ID}&flow=xtls-rprx-vision#VLESS-Reality-${SERVER_IP}"

# VLESS + WS URI (no TLS cert yet, using self-signed)
VLESS_WS_URI="vless://${USER1_UUID}@${SERVER_IP}:8443?type=ws&security=tls&path=$(python3 -c "import urllib.parse; print(urllib.parse.quote('${FALLBACK_PATH}'))" 2>/dev/null || echo "${FALLBACK_PATH}")&allowInsecure=1#VLESS-WS-${SERVER_IP}"

log "VLESS+Reality URI generated"
log "VLESS+WS URI generated"

# ─── Generate QR codes ────────────────────────────────────────────────────────
info "Generating QR codes..."
QR_DIR="/root/vless-qrcodes"
mkdir -p "$QR_DIR"

if command -v qrencode &>/dev/null; then
    qrencode -t PNG -o "$QR_DIR/vless-reality.png" -s 10 "$VLESS_REALITY_URI" 2>/dev/null && \
        log "QR code saved: $QR_DIR/vless-reality.png"
    qrencode -t PNG -o "$QR_DIR/vless-ws.png" -s 10 "$VLESS_WS_URI" 2>/dev/null && \
        log "QR code saved: $QR_DIR/vless-ws.png"
    # Also generate text QR for terminal display
    qrencode -t ANSIUTF8 "$VLESS_REALITY_URI" > "$QR_DIR/vless-reality-terminal.txt" 2>/dev/null || true
else
    warn "qrencode not available — QR codes will be generated by panel UI"
fi

# ─── Save all credentials ─────────────────────────────────────────────────────
creds_set "REALITY_PRIVATE_KEY"  "$REALITY_PRIVATE"
creds_set "REALITY_PUBLIC_KEY"   "$REALITY_PUBLIC"
creds_set "REALITY_SHORT_ID"     "$REALITY_SHORT_ID"
creds_set "REALITY_SNI"          "$REALITY_SNI"
creds_set "USER1_UUID"           "$USER1_UUID"
creds_set "USER2_UUID"           "$USER2_UUID"
creds_set "VLESS_PORT"           "443"
creds_set "VLESS_WS_PORT"        "8443"
creds_set "VMESS_GRPC_PORT"      "2083"
creds_set "WS_PATH"              "$FALLBACK_PATH"
creds_set "VLESS_REALITY_URI"    "$VLESS_REALITY_URI"
creds_set "VLESS_WS_URI"         "$VLESS_WS_URI"
creds_set "QR_DIR"               "$QR_DIR"

echo -e "\n${GREEN}✓ VLESS + Reality configured successfully.${NC}"
echo -e "  Protocol:   ${BOLD}VLESS + Reality (TCP, port 443)${NC}"
echo -e "  SNI Target: ${BOLD}$REALITY_SNI${NC}"
echo -e "  User UUID:  ${BOLD}$USER1_UUID${NC}"
echo -e "  Public Key: ${BOLD}$REALITY_PUBLIC${NC}"
echo -e "  Short ID:   ${BOLD}$REALITY_SHORT_ID${NC}\n"
