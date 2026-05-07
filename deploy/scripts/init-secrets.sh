#!/usr/bin/env bash
# Generates a populated .env file from .env.example by replacing __CHANGE_ME__
# with cryptographically random values. Idempotent: refuses to overwrite an
# existing .env unless --force is passed.
set -euo pipefail

cd "$(dirname "$0")/.."

ENV_FILE="${ENV_FILE:-.env}"
EXAMPLE_FILE="${EXAMPLE_FILE:-.env.example}"
FORCE=0

for arg in "$@"; do
	case "$arg" in
		--force) FORCE=1 ;;
		*) echo "unknown arg: $arg" >&2; exit 2 ;;
	esac
done

if [ -f "$ENV_FILE" ] && [ "$FORCE" -ne 1 ]; then
	echo "$ENV_FILE already exists; refusing to overwrite (pass --force to replace)." >&2
	exit 1
fi

if [ ! -f "$EXAMPLE_FILE" ]; then
	echo "$EXAMPLE_FILE not found." >&2
	exit 1
fi

rand() { openssl rand -base64 48 | tr -d '\n=/+' | cut -c1-48; }

cp "$EXAMPLE_FILE" "$ENV_FILE.tmp"

# Replace each __CHANGE_ME__ with a fresh random value (one per occurrence).
python3 - "$ENV_FILE.tmp" <<'PY'
import os, secrets, string, sys, re
path = sys.argv[1]
with open(path) as f:
    s = f.read()
def gen():
    alphabet = string.ascii_letters + string.digits
    return ''.join(secrets.choice(alphabet) for _ in range(48))
s = re.sub(r'__CHANGE_ME__', lambda _m: gen(), s)
with open(path, 'w') as f:
    f.write(s)
PY

mv "$ENV_FILE.tmp" "$ENV_FILE"
chmod 600 "$ENV_FILE"
echo "Wrote $ENV_FILE with freshly generated secrets (mode 600)."
echo "Review it and adjust DOMAIN / ACME_EMAIL if needed."
