# Moving the Tinker API from Cloud Run to the VM stack (item 35)

Status: **prep only. Nothing has been deployed and no server has been changed.** Bassel's yes is needed before step 1.

## Today

- Cloud Run service `tinker-api`, region europe-west1, project gen-lang-client-0293187856, Firestore database `tinker`.
- Cloud Scheduler calls `/admin/generate` (22:10 UTC) and `/admin/notify` (07:05 UTC); see `server/deploy.sh`.
- The released app (0.3.0) has the Cloud Run address built in (`game/project.godot` → `tinker/server_url`). That stays the shipped default.

## How installed games follow the move

From this branch on, the game reads `economy.server.api_base_url` from `GET /config` and keeps it in `user://api_base.json`.
If the console sets an https address, the game uses it from the next start. An address typed in the game's Settings still wins.
If the new address fails, the game falls back to the built-in one (`api.gd`, `_remote_bad`).
Players still on 0.3.0 keep calling Cloud Run, so Cloud Run stays up (min instances 0 = no cost when idle) until they update.

## Steps (after Bassel says yes)

1. Secrets in Secret Manager: `tinker-admin-token`, `tinker-admin-session-key` (required), optional Stripe, Facebook, Play Games and Firebase ones (list in `deploy/vm/fetch-secrets.sh`).
2. On the VM (as root, gcloud signed in as the VM's service account with Firestore and Secret Manager access):
   `PROJECT=gen-lang-client-0293187856 sudo -E bash deploy/vm/fetch-secrets.sh`
3. `docker compose -f deploy/vm/docker-compose.yml up -d --build` (listens on 127.0.0.1:8095 only; at most 2 Godot replays at once, `REPLAY_CONCURRENCY`).
4. Add `deploy/vm/Caddyfile.snippet` (or `nginx.conf.snippet`) to the stack's reverse proxy; DNS record for the chosen host (example `tinker.otono.my`) to the VM.
5. Check: `curl https://<host>/health`, then `/config`, then a score replay from the staging script (`tools/ci_daily.sh` steps against the new host).
6. Move the two Cloud Scheduler jobs to call the new host (or a cron on the VM with the admin token from `/etc/tinker/tinker.env`).
7. Admin console → Server & boards → API address and public address = `https://<host>`. Installed games of the new release follow it.
8. Cloud Run: keep the service, set max instances low and min 0; delete it only once the console shows no 0.3.0 players for a few weeks.

## Rollback

Clear the API address in the console. Games go back to the built-in Cloud Run address on their next start.
