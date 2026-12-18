# Tinker API on AWS (2026-12-18)

Written to be read cold by whoever runs the server next.

## Why
On 18 Dec 2026 every Google Cloud billing account Bassel can see was closed. Cloud Run (`tinker-api`, europe-west1),
Firestore (`tinker`) and Secret Manager in project gen-lang-client-0293187856 stopped (BILLING_DISABLED). Bassel: "Move it to AWS".

## What runs where
- Machine: Lightsail `otono-games` (eu-north-1a, static IP `otono-games-ip` 13.63.169.71, plan small_3_0: 2 vCPU, 2 GB,
  60 GB disk, $12 a month, 2 GB swap file). Bassel chose it on 18 Dec 2026 ("Buy and move") so small games do not share the
  OnCharge/Otonomy standby `oncharge-otonomy` (51.21.91.10), whose CPU credits ran out. Tinker ran there from 19:33 to 19:46 UTC;
  its stopped `tinker-api` container is kept there as a fallback. Caps stay: 1 GB memory, 1.5 CPU, one Godot replay at a time.
- Code: `/opt/tinker/src`, copied from a checkout of nehmebassel/Tinker (no git or deploy key on this machine; to update,
  copy a newer checkout over it, or add a read-only deploy key and `git clone` there).
- Container `tinker-api` (deploy/aws/docker-compose.yml), image built on the machine from deploy/vm/Dockerfile.
- Data: `/opt/tinker/data/tinker.db` (SQLite, WAL). Nightly copies in `/opt/tinker/data/backups` (7 kept).
- Boot secrets: `/etc/tinker/tinker.env` (mode 600): `ADMIN_TOKEN`, `ADMIN_SESSION_KEY`, made with `openssl rand` by install.sh.
  Every other setting is in the admin console.
- HTTPS: Caddy from deploy/aws/stack/ in `/opt/stack` (container `stack-caddy-1`, network `stack_default`). DNS
  `tinker.otono.my` A → 13.63.169.71, proxied by Cloudflare (zone otono.my, SSL mode Full, so Caddy's own certificate is fine).
  deploy/aws/Caddyfile.snippet is for a machine that already runs a stack Caddy.
- Daily jobs: inside the server (`SCHEDULE_JOBS=1`): generate 22:10 UTC, notify 07:05 UTC, database copy 03:30 UTC.

## Fresh machine
```bash
sudo apt-get install -y docker.io docker-compose-v2 sqlite3      # Ubuntu 24.04
sudo docker network create stack_default
sudo cp -r /opt/tinker/src/deploy/aws/stack /opt/stack && (cd /opt/stack && sudo docker compose up -d)
sudo bash /opt/tinker/src/deploy/aws/install.sh
```
Moving machines: stop `tinker-api` on the old one first, then copy `/opt/tinker/data` (with the -wal and -shm files) and
`/etc/tinker/tinker.env`, start it on the new one, then change the DNS record.

## Install / update
```bash
cd /opt/tinker/src    # copy the newer checkout here first
sudo bash deploy/aws/install.sh
```
First admin owner (the owner types the password; it is not shown):
```bash
sudo docker compose -f deploy/aws/docker-compose.yml exec tinker-api node scripts/create-owner.js you@example.com
```
Then in the console: Server & boards → API address and public address = `https://tinker.otono.my`.

## Turning push on later
Push needs a Firebase service-account key. Put it at `/etc/tinker/firebase.json` (mode 600), mount it read-only into the
container, set `GOOGLE_APPLICATION_CREDENTIALS=/etc/tinker/firebase.json` and `PUSH_ENABLED=true`, run install.sh again.
Tokens registered meanwhile are kept, so devices do not have to register again.

## Restore a copy
```bash
sudo docker compose -f deploy/aws/docker-compose.yml stop tinker-api
sudo cp /opt/tinker/data/backups/tinker-YYYY-MM-DD.db /opt/tinker/data/tinker.db && sudo rm -f /opt/tinker/data/tinker.db-wal /opt/tinker/data/tinker.db-shm
sudo docker compose -f deploy/aws/docker-compose.yml start tinker-api
```

## Not carried over
Scoreboards, friends, wallets and admin accounts lived in Firestore, which cannot be read while billing is closed. Level progress
is kept on each phone. If billing comes back, a Firestore export can be loaded later (not written yet).

## Back to Google
Cloud Run keeps working with Firestore (no `DB_PATH`). Point the console's API address back and the games follow it.
