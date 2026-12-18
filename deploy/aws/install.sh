#!/usr/bin/env bash
# Installs or updates the Tinker API on this machine from the checkout it is run in.
#   sudo bash deploy/aws/install.sh            # first install and every update (git pull first)
# Makes /etc/tinker/tinker.env once (random admin token and session key, mode 600; nobody types or sees them),
# builds the image here, starts it and waits for /health. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/../.."
ENV=/etc/tinker/tinker.env
if [ ! -s "$ENV" ]; then
  install -d -m 700 /etc/tinker
  umask 077
  printf 'ADMIN_TOKEN=%s\nADMIN_SESSION_KEY=%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" > "$ENV"
  echo "made $ENV"
fi
install -d -o 1000 -g 1000 /opt/tinker/data
docker network inspect "${EDGE_NETWORK:-stack_default}" >/dev/null 2>&1 || docker network create "${EDGE_NETWORK:-stack_default}"
docker compose -f deploy/aws/docker-compose.yml build
docker compose -f deploy/aws/docker-compose.yml up -d
for i in $(seq 1 60); do
  if curl -fsS -m 3 http://127.0.0.1:8095/health >/dev/null; then echo "tinker-api healthy ($(git rev-parse --short HEAD))"; exit 0; fi
  sleep 2
done
docker compose -f deploy/aws/docker-compose.yml logs --tail 80 tinker-api
exit 1
