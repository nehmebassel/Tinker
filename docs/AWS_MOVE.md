# Tinker API on AWS (2026-12-18)

Written to be read cold by whoever runs the server next.

## Why
On 18 Dec 2026 every Google Cloud billing account Bassel can see was closed. Cloud Run (`tinker-api`, europe-west1),
Firestore (`tinker`) and Secret Manager in project gen-lang-client-0293187856 stopped (BILLING_DISABLED). Bassel: "Move it to AWS".

## What runs where
- Machine: Lightsail `oncharge-otonomy` (eu-north-1, 51.21.91.10, 2 vCPU, 3 GB). It is also the AWS standby for OnCharge and
  Otonomy, so Tinker is capped: 1 GB memory, 1.5 CPU, one Godot replay at a time.
- Code: a checkout of nehmebassel/Tinker at `/opt/tinker/src` (read-only deploy key on the machine).
- Container `tinker-api` (deploy/aws/docker-compose.yml), image built on the machine from deploy/vm/Dockerfile.
- Data: `/opt/tinker/data/tinker.db` (SQLite, WAL). Nightly copies in `/opt/tinker/data/backups` (7 kept).
- Boot secrets: `/etc/tinker/tinker.env` (mode 600): `ADMIN_TOKEN`, `ADMIN_SESSION_KEY`, made with `openssl rand` by install.sh.
  Every other setting is in the admin console.
- HTTPS: the stack's Caddy, block from deploy/aws/Caddyfile.snippet; DNS `tinker.otono.my` A → the machine (Cloudflare zone otono.my).
- Daily jobs: inside the server (`SCHEDULE_JOBS=1`): generate 22:10 UTC, notify 07:05 UTC, database copy 03:30 UTC.

## Install / update
```bash
cd /opt/tinker/src && git pull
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
