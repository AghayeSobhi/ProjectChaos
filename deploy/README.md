# Project Chaos — production stack

Browser game (BrowserQuest), federated Matrix chat (Synapse + Element), unified
SSO (Authentik), an admin/monitoring suite (Portainer + Grafana +
Prometheus + cAdvisor + node-exporter + Synapse-Admin), behind Caddy with
automatic Let's Encrypt — all glued together with a single docker compose
file.

## TL;DR

```bash
# 1. Put the repo on the server
git clone <your-fork-url> /opt/projectchaos
cd /opt/projectchaos/deploy

# 2. Generate secrets + bring everything up
sudo bash scripts/install.sh

# 3. Create the first Authentik admin
#    https://auth.tootmarikienemahk.store/if/flow/initial-setup/

# 4. Wire Synapse OIDC + BrowserQuest forward-auth (one-time, in Authentik UI)
#    See "SSO setup" and "Game gating" below.

# 5. Apply firewall + fail2ban
sudo bash scripts/harden.sh

# 6. (Optional) Install systemd unit so it boots on reboot
sudo cp systemd/chaos-stack.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now chaos-stack
```

---

## Public URLs

| URL                                              | Service                       |
| ------------------------------------------------ | ----------------------------- |
| `https://tootmarikienemahk.store`                | Landing + donation panel      |
| `https://game.tootmarikienemahk.store`           | BrowserQuest (SSO-gated)      |
| `https://chat.tootmarikienemahk.store`           | Element web (Matrix client)   |
| `https://matrix.tootmarikienemahk.store`         | Synapse (client + federation) |
| `https://matrix.tootmarikienemahk.store:8448`    | Federation listener           |
| `https://auth.tootmarikienemahk.store`           | Authentik (SSO / IdP)         |
| `https://admin.tootmarikienemahk.store`          | Portainer (containers)        |
| `https://synapse-admin.tootmarikienemahk.store`  | Synapse-Admin (Matrix users)  |
| `https://grafana.tootmarikienemahk.store`        | Grafana dashboards            |

Federation discovery is published automatically at
`https://tootmarikienemahk.store/.well-known/matrix/server` and
`/.well-known/matrix/client` by Caddy.

---

## Credentials

All secrets live in `deploy/.env` (mode `0600`). `init-secrets.sh` generates
random values for every `__CHANGE_ME__` placeholder.

| What                              | Where                                                |
| --------------------------------- | ---------------------------------------------------- |
| Authentik bootstrap admin         | `AUTHENTIK_BOOTSTRAP_EMAIL` / `..._PASSWORD` in `.env` |
| Authentik API token (bootstrap)   | `AUTHENTIK_BOOTSTRAP_TOKEN` in `.env`                |
| Grafana admin                     | `GRAFANA_ADMIN_USER` / `..._PASSWORD` in `.env`        |
| Synapse registration shared secret| `SYNAPSE_REGISTRATION_SHARED_SECRET` in `.env`         |
| Postgres passwords                | `SYNAPSE_DB_PASSWORD`, `AUTHENTIK_PG_PASS` in `.env`   |
| Portainer admin                   | Set in browser on first visit                        |

> **Rotate the server's root password.** It was shared in the chat that
> originated this deployment.

---

## SSO setup (one-time, in the Authentik UI)

The first Authentik launch presents an "initial setup" flow at
`/if/flow/initial-setup/`. Sign in with the bootstrap email/password.

### Synapse OIDC provider

1. **Applications → Providers → Create → OAuth2/OpenID Provider**:
   - Name: `Synapse`
   - Authorization flow: *default-provider-authorization-explicit-consent*
   - Client type: *Confidential*
   - Redirect URIs:
     ```
     https://matrix.tootmarikienemahk.store/_synapse/client/oidc/callback
     ```
   - Signing key: any RSA key (Authentik provides one by default)
   - **Save**, then copy `Client ID` and `Client Secret`.
2. **Applications → Applications → Create**:
   - Name: `Synapse`, slug: `synapse`, provider: the one you just made.
3. Put the values in `.env`:
   ```env
   SYNAPSE_OIDC_CLIENT_ID=...
   SYNAPSE_OIDC_CLIENT_SECRET=...
   ```
4. Re-run the installer to re-render Synapse's config and restart it:
   ```bash
   sudo bash scripts/install.sh
   docker compose restart synapse
   ```
5. On `https://chat.tootmarikienemahk.store` you should now see "Sign in with
   Project Chaos SSO".

### Game gating (BrowserQuest behind Authentik forward-auth)

1. **Applications → Outposts → Create → Embedded outpost (`authentik
   Embedded Outpost`)** is created automatically; just add the game app to it.
2. **Applications → Providers → Create → Proxy Provider**:
   - Name: `BrowserQuest`
   - External host: `https://game.tootmarikienemahk.store`
   - Mode: *Forward auth (single application)*
3. **Applications → Applications → Create**:
   - Name: `BrowserQuest`, slug: `browserquest`, provider: the proxy provider.
4. Edit the embedded outpost and add `BrowserQuest` to it.

Caddy already references the outpost on `game.tootmarikienemahk.store` via the
`forward_auth_authentik` snippet, so as soon as the outpost knows about the app
the gate goes live.

---

## User & permission management

| Task                                  | How                                                                 |
| ------------------------------------- | ------------------------------------------------------------------- |
| Add an SSO user                       | Authentik → *Directory → Users → Create*                             |
| Reset a user's password               | Authentik → user → *Reset password*                                  |
| Grant admin in Authentik              | Authentik → *Directory → Groups → `authentik Admins` → add user*      |
| Promote a Matrix user to admin        | `synapse-admin.tootmarikienemahk.store` → user → toggle "Admin"      |
| Create a Matrix user manually         | `docker compose exec synapse register_new_matrix_user -c /data/homeserver.yaml -u <name> -a http://localhost:8008` |
| Deactivate a Matrix account           | Synapse-Admin → user → *Deactivate*                                  |
| Restrict who can sign up              | Already restricted — registration only via SSO or admin shared-secret |

---

## Running the stack

```bash
cd /opt/projectchaos/deploy

# Start / stop everything
docker compose up -d
docker compose down

# Restart a single service
docker compose restart synapse

# Tail logs
docker compose logs -f synapse
docker compose logs -f caddy

# Update images
docker compose pull && docker compose up -d
```

Everything is configured with `restart: unless-stopped`, plus the systemd unit
in `systemd/chaos-stack.service` brings the stack back after host reboots.

---

## Backups

```bash
sudo bash scripts/backup.sh          # → /root/chaos-backups/<timestamp>/
sudo bash scripts/restore.sh /root/chaos-backups/<timestamp>/
```

What gets backed up:

- Synapse Postgres dump (`synapse-db.sql.gz`)
- Authentik Postgres dump (`authentik-db.sql.gz`)
- All named Docker volumes (`*.tgz`)
- The full `deploy/` tree minus the regenerated Synapse config
  (`deploy-configs.tgz`)

The first run of `install.sh` also writes a one-time pre-install backup of the
host's existing `nginx`/`caddy`/`docker`/`ssh`/`ufw`/`letsencrypt`/`fail2ban`
configs to `/root/full-backup-<date>/`.

---

## SSL renewal

Caddy renews automatically. To check:

```bash
docker compose exec caddy caddy list-certificates
```

To force a renewal:

```bash
docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
```

If you ever change `DOMAIN` or `ACME_EMAIL`, edit `.env` and run
`docker compose up -d caddy` — Caddy picks up the new values via env vars.

---

## Donation wallets

Edit `landing/donate/wallets.json` (mounted read-only into Caddy at
`/srv/landing/donate/wallets.json`). The page picks them up on the next refresh
— no rebuild, no restart.

```json
[
	{ "name": "Bitcoin",  "symbol": "BTC", "address": "bc1q..." },
	{ "name": "Ethereum", "symbol": "ETH", "address": "0x..."  }
]
```

Addresses still set to `REPLACE_WITH_*` render as a disabled "Not yet
configured" button.

---

## Monitoring

- **Grafana** → `https://grafana.tootmarikienemahk.store` (admin creds in
  `.env`). A "Chaos — Host & Containers" dashboard is provisioned out of the
  box.
- **Prometheus** is internal only (not exposed publicly). Reach it from the
  host with `docker compose exec prometheus wget -qO- localhost:9090/-/healthy`.
- **Portainer** → `https://admin.tootmarikienemahk.store` for container
  start/stop/restart, log streaming, console access.

---

## Hardening notes

`scripts/harden.sh` configures:

- UFW: deny in / allow out, with 22, 80, 443/tcp+udp, 8448/tcp open. SSH is
  rate-limited.
- Fail2ban with the `sshd` jail (banaction = `ufw`).
- A small `sysctl` ruleset (`/etc/sysctl.d/99-chaos.conf`).

It deliberately **does not** disable `PermitRootLogin` or
`PasswordAuthentication`. The script ends with a step-by-step lockdown
procedure to do that yourself once you've confirmed key-based access works,
because doing it remotely without a verified second access path is how people
lock themselves out.

---

## Recovery cheatsheet

| Symptom                                  | Try this first                                                     |
| ---------------------------------------- | ------------------------------------------------------------------ |
| `docker compose ps` shows a service down | `docker compose logs <name>` then `docker compose restart <name>`  |
| Caddy can't issue a cert                 | DNS not yet propagated, port 80 blocked, or rate-limited; `docker compose logs caddy` |
| Synapse won't start                      | Check `synapse/generated/homeserver.yaml`; rerun `scripts/install.sh` |
| Federation broken                        | Test with [federation tester](https://federationtester.matrix.org/#tootmarikienemahk.store) |
| SSO login loops                          | Verify OIDC callback URL in Authentik exactly matches Synapse's |
| Need to roll back                        | `bash scripts/restore.sh /root/chaos-backups/<previous>` |
| Nuke and pave                            | `docker compose down -v` (destroys volumes!) then `bash scripts/install.sh` |

---

## File locations

| Path                                       | What                              |
| ------------------------------------------ | --------------------------------- |
| `deploy/docker-compose.yml`                | Stack definition                  |
| `deploy/.env`                              | Secrets (mode 600)                |
| `deploy/Caddyfile`                         | Reverse proxy + TLS               |
| `deploy/synapse/homeserver.yaml.template`  | Synapse config template           |
| `deploy/synapse/generated/homeserver.yaml` | Rendered config (do not edit)     |
| `deploy/element/config.json`               | Element web client config         |
| `deploy/landing/`                          | Apex static site                  |
| `deploy/landing/donate/wallets.json`       | Donation addresses                |
| `deploy/prometheus/prometheus.yml`         | Scrape config                     |
| `deploy/grafana/provisioning/`             | Datasources + dashboards          |
| `deploy/scripts/install.sh`                | Installer / re-renderer           |
| `deploy/scripts/backup.sh`                 | Backup script                     |
| `deploy/scripts/restore.sh`                | Restore script                    |
| `deploy/scripts/harden.sh`                 | UFW + fail2ban + sysctl           |
| `deploy/systemd/chaos-stack.service`       | Boot-on-reboot unit               |
| `deploy/fail2ban/jail.local`               | Fail2ban jail                     |
| `/root/full-backup-<date>/`                | Pre-install backup of host configs|
| `/root/chaos-backups/<timestamp>/`         | Periodic backups                  |

---

## Installed services (one-line summary)

- **Caddy** 2.8 — reverse proxy + ACME (auto Let's Encrypt) + HTTP/3
- **BrowserQuest** — Mozilla MMORPG, dockerized from upstream archive
- **Synapse** (matrixdotorg/synapse) — Matrix homeserver, federation on
- **Element Web** — Matrix client at `chat.<domain>`
- **Authentik** 2024.10 — OIDC IdP for Synapse + forward-auth gate for the
  game
- **Postgres 16** ×2 — separate DBs for Synapse and Authentik
- **Redis 7** — Authentik task broker / cache
- **Synapse-Admin** — web UI for Matrix user management
- **Portainer CE** — container management UI
- **Prometheus** — metrics
- **Grafana** — dashboards (provisioned with one starter dashboard)
- **cAdvisor**, **node-exporter** — host + container metrics

---

## What this repo does not do

- It does not SSH into your server for you. Run `install.sh` on the server.
- It does not point DNS for you. Confirm A/AAAA records before running.
- It does not implant the Authentik OIDC client into Synapse automatically —
  you create the OIDC provider once in the UI, paste two values into `.env`,
  and re-run the installer. (We could automate this with the Authentik blueprint
  API later if you want.)
