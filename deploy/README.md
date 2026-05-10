# VLESS VPN Panel — Deployment Suite

Fully automated deployment of a production-ready VLESS VPN management system
on **193.111.236.69**, using **3x-ui** panel and **Xray-core** with **VLESS + Reality**.

---

## Architecture

```
                    ┌──────────────────────────────────────┐
                    │          193.111.236.69               │
                    │                                       │
Client ─TCP:443──▶  │  Xray-core (VLESS + Reality)         │
Client ─TCP:8443─▶  │  Xray-core (VLESS + WebSocket/TLS)  │
Client ─TCP:2083─▶  │  Xray-core (VMess + gRPC)           │
Admin  ─TCP:2087─▶  │  3x-ui Panel (admin web UI)          │
SSH    ─TCP:22───▶  │  OpenSSH (rate-limited by UFW)        │
                    │                                       │
                    │  Fail2ban  │  UFW  │  BBR  │  sysctl  │
                    └──────────────────────────────────────┘
```

**Panel:** 3x-ui (latest)  
**Protocol:** VLESS + XTLS-Reality (primary) + WS/gRPC fallbacks  
**Protection:** UFW firewall + Fail2ban IDS  
**Performance:** BBR congestion control + TCP tuning  

---

## How to Deploy

### Step 1 — Copy scripts to server

```bash
# From your local machine:
scp -r deploy/ root@193.111.236.69:/root/vless-deploy/

# Or clone the repo directly on the server:
git clone <repo-url> /root/vless-deploy
```

### Step 2 — Run on the server

```bash
ssh root@193.111.236.69
cd /root/vless-deploy/deploy
chmod +x deploy.sh scripts/*.sh
bash deploy.sh
```

> **Takes approximately 3–8 minutes** depending on internet speed.

### Step 3 — Read the report

```bash
cat /root/VLESS-DEPLOYMENT-REPORT.txt
```

---

## What Gets Installed

| Component       | Purpose                                      |
|-----------------|----------------------------------------------|
| **3x-ui**       | Web-based VPN management panel               |
| **Xray-core**   | VLESS/VMess proxy engine (bundled in 3x-ui)  |
| **UFW**         | Firewall (iptables wrapper)                  |
| **Fail2ban**    | SSH + panel brute-force protection           |
| **qrencode**    | QR code generation for client configs        |
| **BBR**         | TCP congestion control (if kernel ≥ 4.9)     |
| **Watchdog**    | systemd timer — auto-restarts x-ui if down   |
| **Auto-update** | Weekly safe update check for 3x-ui           |

---

## Inbound Configurations

| Name               | Port | Protocol         | Security  | Use Case              |
|--------------------|------|------------------|-----------|-----------------------|
| VLESS-Reality-443  | 443  | VLESS            | Reality   | Primary (best)        |
| VLESS-WS-8443      | 8443 | VLESS+WebSocket  | TLS       | Fallback (CDN-ready)  |
| VMess-gRPC-2083    | 2083 | VMess+gRPC       | None      | Extra fallback        |

---

## Deployment Steps (Internal)

| Step | Script                     | Action                                        |
|------|----------------------------|-----------------------------------------------|
| 0    | `00-backup.sh`             | Full backup of existing configs               |
| 1    | `01-system-check.sh`       | OS detection, dependency install              |
| 2    | `02-system-optimize.sh`    | BBR, TCP tuning, sysctl                       |
| 3    | `03-install-3xui.sh`       | Download & install 3x-ui panel                |
| 4    | `04-configure-xray.sh`     | Generate keys, configure VLESS+Reality        |
| 5    | `05-configure-firewall.sh` | UFW rules, iptables hardening                 |
| 6    | `06-install-fail2ban.sh`   | Fail2ban with SSH + panel jails               |
| 7    | `07-autostart.sh`          | Watchdog timer, auto-update, maintenance cron |
| 8    | `08-verify.sh`             | Post-install health checks                    |
| 9    | `09-report.sh`             | Final credential + instructions report        |

---

## Idempotency

Re-running `deploy.sh` is **safe** — completed steps are tracked in  
`/root/.vless-deploy-state`. To force re-running a step, either:

```bash
# Re-run everything from scratch:
rm /root/.vless-deploy-state && bash deploy.sh

# Re-run one specific step:
bash scripts/08-verify.sh
```

---

## Adding a Domain (Optional but Recommended)

VLESS+Reality works **without a domain**. To add one for the panel and WebSocket fallback:

1. Add DNS A record: `vpn.yourdomain.com → 193.111.236.69`
2. Wait for propagation
3. `certbot certonly --standalone -d vpn.yourdomain.com`
4. In 3x-ui Panel → Settings → enable SSL, set cert paths
5. Panel URL becomes: `https://vpn.yourdomain.com:2087/<random-path>`

---

## Key Files After Deployment

| File                                  | Contents                          |
|---------------------------------------|-----------------------------------|
| `/root/VLESS-DEPLOYMENT-REPORT.txt`  | Full credentials & instructions   |
| `/root/.vless-credentials`           | Machine-readable credentials      |
| `/root/vless-qrcodes/`              | QR code images (PNG)              |
| `/etc/x-ui/x-ui.db`                 | Panel database (SQLite)           |
| `/usr/local/3x-ui/`                 | 3x-ui installation directory      |
| `/var/log/vless-deploy-*.log`        | Deployment logs                   |
| `/root/vless-backup-*.tar.gz`        | Pre-deployment backup             |

---

## Client Apps (Recommended)

| Platform | App                                            |
|----------|------------------------------------------------|
| Android  | v2rayNG, Hiddify, NekoBox                      |
| iOS      | Shadowrocket, Streisand, Hiddify               |
| Windows  | v2rayN, Hiddify, Nekoray                       |
| macOS    | Hiddify, ClashX Meta                           |
| Linux    | Hiddify, v2ray-core, xray-core                 |

All support VLESS+Reality. Scan the QR from `/root/vless-qrcodes/vless-reality.png`
or copy the VLESS URI from the report.
