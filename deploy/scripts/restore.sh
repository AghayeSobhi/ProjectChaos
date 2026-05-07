#!/usr/bin/env bash
# Project Chaos — restore from a backup directory created by backup.sh.
# Usage: bash scripts/restore.sh /root/chaos-backups/20260101-120000
set -euo pipefail

cd "$(dirname "$0")/.."

SRC="${1:-}"
[ -n "$SRC" ] || { echo "usage: $0 <backup-dir>" >&2; exit 2; }
[ -d "$SRC" ] || { echo "not a directory: $SRC" >&2; exit 1; }

log() { printf '\033[1;36m[restore]\033[0m %s\n' "$*"; }

log "Stopping app services (keeping db engines running for restore)"
docker compose stop synapse element synapse-admin authentik-server authentik-worker grafana prometheus

# ---- Postgres restores -----------------------------------------------------
if [ -f "$SRC/synapse-db.sql.gz" ]; then
	log "Restoring Synapse Postgres"
	gunzip -c "$SRC/synapse-db.sql.gz" | \
		docker compose exec -T synapse-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
fi
if [ -f "$SRC/authentik-db.sql.gz" ]; then
	log "Restoring Authentik Postgres"
	gunzip -c "$SRC/authentik-db.sql.gz" | \
		docker compose exec -T authentik-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
fi

# ---- Volume restores -------------------------------------------------------
for vol in chaos_synapse_data chaos_authentik_media chaos_authentik_templates \
           chaos_authentik_certs chaos_caddy_data chaos_caddy_config \
           chaos_grafana_data chaos_prometheus_data chaos_portainer_data; do
	tarball="$SRC/${vol}.tgz"
	[ -f "$tarball" ] || continue
	log "Restoring volume $vol"
	docker run --rm \
		-v "$vol":/dst \
		-v "$SRC":/src:ro \
		alpine sh -c "rm -rf /dst/* /dst/.[!.]* 2>/dev/null; tar -C /dst -xzf /src/${vol}.tgz"
done

log "Bringing services back up"
docker compose up -d

log "Restore complete from $SRC"
