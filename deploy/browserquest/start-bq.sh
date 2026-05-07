#!/bin/sh
# Boot BrowserQuest:
#   :8001 → game WebSocket server (binary protocol)
#   :8000 → static client (HTML / JS / sprites)
# Caddy inspects the Upgrade header and routes WS to :8001, HTTP to :8000.

set -eu

cd /opt/BrowserQuest

# Game server (WebSocket). It reads server/config_local.json — make sure it
# binds the right port. The original repo defaults to 8000; we move it to 8001
# so it can coexist with the static client on 8000.
if [ -f server/config_local.json ]; then
	sed -i 's/"port"[[:space:]]*:[[:space:]]*[0-9]\+/"port": 8001/' server/config_local.json
elif [ -f server/config_local.json-dist ]; then
	cp server/config_local.json-dist server/config_local.json
	sed -i 's/"port"[[:space:]]*:[[:space:]]*[0-9]\+/"port": 8001/' server/config_local.json
fi

# Client config points the browser at the WS endpoint. Empty host = same
# origin; port 443 = TLS via Caddy; dispatcher off = direct WS connect.
if [ -f client/config/config_build.json ]; then
	cat > client/config/config_build.json <<'JSON'
{ "host": "", "port": 443, "dispatcher": false }
JSON
	cp client/config/config_build.json client/config/config_local.json
fi

node server/js/main.js &
GAME_PID=$!

http-server client/ -p 8000 -a 0.0.0.0 --cors -s &
HTTP_PID=$!

wait -n
echo "BrowserQuest: a child process exited; shutting down" >&2
kill $GAME_PID $HTTP_PID 2>/dev/null || true
exit 1
