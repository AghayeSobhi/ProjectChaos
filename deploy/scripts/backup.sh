#!/usr/bin/env bash
# Project Chaos — backup script.
# Dumps Postgres databases, snapshots Docker named volumes, and tarballs the
# deploy/ tree (configs + .env). Output: /root/chaos-backups/<timestamp>/.
set -euo pipefail

cd "$(dirname "$0")/.."
DEPLOY_DIR="$(pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="${BACKUP_ROOT:-/root/chaos-backups}/$TS"
mkdir -p "$OUT"

log()  { printf '\033[1;36m[backup]\033[0m %s\n' "$*"; }

# ---- Postgres dumps --------------------------------------------------------
log "Dumping Synapse Postgres"
docker compose exec -T synapse-db \
	sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
	| gzip > "$OUT/synapse-db.sql.gz"

log "Dumping Authentik Postgres"
docker compose exec -T authentik-db \
	sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
	| gzip > "$OUT/authentik-db.sql.gz"

# ---- Volume snapshots ------------------------------------------------------
log "Snapshotting Docker volumes"
for vol in chaos_synapse_data chaos_authentik_media chaos_authentik_templates \
           chaos_authentik_certs chaos_caddy_data chaos_caddy_config \
           chaos_grafana_data chaos_prometheus_data chaos_portainer_data; do
	docker run --rm \
		-v "$vol":/src:ro \
		-v "$OUT":/dst \
		alpine tar -C /src -czf "/dst/${vol}.tgz" . || true
done

# ---- Configs + env ---------------------------------------------------------
log "Bundling configs"
tar --exclude='./synapse/generated' \
	-czf "$OUT/deploy-configs.tgz" \
	-C "$DEPLOY_DIR" .

log "Backup complete: $OUT"
ls -lh "$OUT"
