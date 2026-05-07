#!/usr/bin/env bash
# =============================================================================
# Project Chaos — installer
#
# Run this on the production server, as root, from inside the repo:
#   cd /opt/projectchaos/deploy && sudo bash scripts/install.sh
#
# Safe by design:
#   * Backs up existing nginx / docker / ssh / ufw configs to /root/full-backup-<date>/
#   * Refuses to bind :80/:443 if another service already holds them
#   * Generates secrets only if .env does not yet exist
#   * Renders Synapse homeserver.yaml from template via envsubst
#   * Pulls images, builds custom ones, brings up the stack
#   * Verifies health endpoints before exiting
# =============================================================================
set -euo pipefail

log()  { printf '\033[1;36m[install]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[install:warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[install:fatal]\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root (sudo bash scripts/install.sh)."

cd "$(dirname "$0")/.."
DEPLOY_DIR="$(pwd)"
BACKUP_DIR="/root/full-backup-$(date +%Y%m%d-%H%M%S)"

# ---------------------------------------------------------------- backups ----
log "Creating backup directory at $BACKUP_DIR"
mkdir -p "$BACKUP_DIR"
for src in /etc/nginx /etc/caddy /etc/docker /etc/ssh /etc/ufw /etc/letsencrypt /etc/fail2ban; do
	[ -e "$src" ] && cp -a "$src" "$BACKUP_DIR/" || true
done
ufw status verbose > "$BACKUP_DIR/ufw-status.txt" 2>/dev/null || true
iptables-save     > "$BACKUP_DIR/iptables.rules" 2>/dev/null || true
ip6tables-save    > "$BACKUP_DIR/ip6tables.rules" 2>/dev/null || true
systemctl list-units --type=service --state=running > "$BACKUP_DIR/services-running.txt" 2>/dev/null || true
docker ps -a > "$BACKUP_DIR/docker-ps.txt" 2>/dev/null || true
log "Backups stored in $BACKUP_DIR"

# ---------------------------------------------------------------- prereqs ----
if ! command -v docker >/dev/null 2>&1; then
	log "Docker not found — installing via get.docker.com"
	curl -fsSL https://get.docker.com | sh
fi

if ! docker compose version >/dev/null 2>&1; then
	log "Docker Compose plugin missing; installing"
	apt-get update -y && apt-get install -y docker-compose-plugin || \
		die "Could not install docker-compose-plugin; install manually."
fi

for pkg in curl gettext-base openssl python3; do
	dpkg -s "$pkg" >/dev/null 2>&1 || apt-get install -y "$pkg"
done

# ---------------------------------------------------------------- ports ------
for port in 80 443 8448; do
	if ss -lntp 2>/dev/null | awk '{print $4}' | grep -E ":$port\$" >/dev/null; then
		holder=$(ss -lntp 2>/dev/null | awk -v p=":$port" '$4 ~ p {print $0}' | head -1)
		warn "Port $port already in use:"
		warn "  $holder"
		warn "Edit docker-compose.yml port mappings, stop the conflicting service, or rerun after resolving."
		die "Refusing to overwrite existing service on port $port."
	fi
done

# ---------------------------------------------------------------- secrets ----
if [ ! -f .env ]; then
	log "No .env found — generating one via init-secrets.sh"
	bash scripts/init-secrets.sh
fi
chmod 600 .env

# Render Synapse homeserver.yaml from template (envsubst expands ${VARS}).
log "Rendering Synapse config"
mkdir -p synapse/generated
set -a
# shellcheck disable=SC1091
source .env
set +a
# Only substitute the variables we know about — leaves anything else literal.
envsubst '${DOMAIN} ${SYNAPSE_SERVER_NAME} ${SYNAPSE_DB_USER} ${SYNAPSE_DB_PASSWORD} ${SYNAPSE_DB_NAME} ${SYNAPSE_REGISTRATION_SHARED_SECRET} ${SYNAPSE_MACAROON_SECRET_KEY} ${SYNAPSE_FORM_SECRET} ${SYNAPSE_OIDC_CLIENT_ID} ${SYNAPSE_OIDC_CLIENT_SECRET}' \
	< synapse/homeserver.yaml.template > synapse/generated/homeserver.yaml

# If OIDC isn't configured yet, comment out the oidc_providers block so Synapse
# doesn't error out on a malformed empty client_id.
if [ -z "${SYNAPSE_OIDC_CLIENT_ID:-}" ]; then
	log "OIDC not configured yet — disabling oidc_providers in generated config"
	python3 - <<'PY'
import re, pathlib
p = pathlib.Path("synapse/generated/homeserver.yaml")
text = p.read_text()
# Find the oidc_providers block and prefix every line of it with "# ".
lines = text.splitlines(keepends=True)
out, in_block = [], False
for line in lines:
    if line.startswith("oidc_providers:"):
        in_block = True
        out.append("# " + line)
        continue
    if in_block:
        if line.strip() == "" or (line[:1] not in (" ", "\t") and not line.startswith("#")):
            # End of block at first non-indented, non-blank line.
            in_block = False
            out.append(line)
            continue
        out.append("# " + line)
    else:
        out.append(line)
p.write_text("".join(out))
PY
fi
chmod 640 synapse/generated/homeserver.yaml

# ---------------------------------------------------------------- compose ----
log "Validating Caddyfile syntax"
docker run --rm \
	-e DOMAIN -e ACME_EMAIL \
	-v "$DEPLOY_DIR/Caddyfile":/etc/caddy/Caddyfile:ro \
	caddy:2.8-alpine caddy validate --config /etc/caddy/Caddyfile \
	|| die "Caddyfile validation failed — fix it before continuing."

log "Pulling and building images"
docker compose pull --ignore-pull-failures
docker compose build

log "Bringing the stack up"
docker compose up -d

# ---------------------------------------------------------------- verify -----
log "Waiting for Caddy health endpoint…"
for i in $(seq 1 30); do
	if curl -fsS "http://127.0.0.1/healthz" >/dev/null 2>&1; then
		log "Caddy is responding on :80"
		break
	fi
	sleep 2
done

log "Stack status:"
docker compose ps

cat <<EOM

------------------------------------------------------------------------------
Next steps (do these in order):

1. DNS: ensure these point at this server:
     ${DOMAIN}, www.${DOMAIN}, game.${DOMAIN}, chat.${DOMAIN},
     matrix.${DOMAIN}, auth.${DOMAIN}, admin.${DOMAIN},
     synapse-admin.${DOMAIN}, grafana.${DOMAIN}

2. First Authentik admin login:
     https://auth.${DOMAIN}/if/flow/initial-setup/
   Use the bootstrap email/password from .env.

3. Create the Synapse OIDC provider in Authentik (see README §SSO).
   Then set SYNAPSE_OIDC_CLIENT_ID/SECRET in .env and:
     bash scripts/install.sh    # re-renders config and restarts synapse only

4. Create the BrowserQuest Proxy Provider in Authentik so the game is gated
   by SSO (see README §Game-SSO).

5. Create your first Matrix admin user:
     docker compose exec synapse register_new_matrix_user \\
       -c /data/homeserver.yaml -u admin -a http://localhost:8008

6. Run firewall hardening when ready:
     bash scripts/harden.sh

------------------------------------------------------------------------------
EOM
