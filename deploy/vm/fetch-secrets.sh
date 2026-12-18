#!/usr/bin/env bash
# Writes /etc/tinker/tinker.env (root only, mode 600) from Secret Manager, so no secret ever sits in the
# repo or in docker-compose.yml. Run on the VM as root; needs gcloud signed in as the VM's service
# account with Secret Manager access to these secrets. Prep only: not run yet (item 35).
#
#   PROJECT=<gcp project> sudo -E bash deploy/vm/fetch-secrets.sh
#
# Secrets (create each in Secret Manager first; a missing optional one is skipped):
#   tinker-admin-token        ADMIN_TOKEN          shared admin token (turn it off once an owner account exists)
#   tinker-admin-session-key  ADMIN_SESSION_KEY    signs admin sign-in sessions
#   tinker-stripe-secret      STRIPE_SECRET_KEY    optional
#   tinker-stripe-webhook     STRIPE_WEBHOOK_SECRET optional
#   tinker-facebook-secret    FACEBOOK_APP_SECRET  optional (Facebook sign-in, off by default)
#   tinker-playgames-secret   PLAY_GAMES_CLIENT_SECRET optional (Play Games sign-in, off by default)
#   tinker-firebase-web       FIREBASE_WEB_CONFIG  optional (web push)
#   tinker-firebase-android   FIREBASE_ANDROID_CONFIG optional (Android push)
#   tinker-vapid-key          FCM_VAPID_KEY        optional (web push)
set -euo pipefail
PROJECT=${PROJECT:?set PROJECT}
OUT=/etc/tinker/tinker.env
G="gcloud --project=$PROJECT --quiet"
umask 077
mkdir -p /etc/tinker
tmp=$(mktemp)
{
  echo "GOOGLE_CLOUD_PROJECT=$PROJECT"
  echo "FIRESTORE_DATABASE=${FIRESTORE_DATABASE:-tinker}"
} >"$tmp"
add() {  # secret name, env name, required?
  local v
  if v=$($G secrets versions access latest --secret="$1" 2>/dev/null); then
    # One line per variable: JSON configs are kept on one line.
    printf '%s=%s\n' "$2" "$(printf '%s' "$v" | tr -d '\n')" >>"$tmp"
  elif [ "$3" = required ]; then
    echo "missing required secret $1" >&2; rm -f "$tmp"; exit 1
  else
    echo "skip $1 (not set)"
  fi
}
add tinker-admin-token ADMIN_TOKEN required
add tinker-admin-session-key ADMIN_SESSION_KEY required
add tinker-stripe-secret STRIPE_SECRET_KEY optional
add tinker-stripe-webhook STRIPE_WEBHOOK_SECRET optional
add tinker-facebook-secret FACEBOOK_APP_SECRET optional
add tinker-playgames-secret PLAY_GAMES_CLIENT_SECRET optional
add tinker-firebase-web FIREBASE_WEB_CONFIG optional
add tinker-firebase-android FIREBASE_ANDROID_CONFIG optional
add tinker-vapid-key FCM_VAPID_KEY optional
mv "$tmp" "$OUT"
chmod 600 "$OUT"
echo "wrote $OUT ($(wc -l <"$OUT") lines; values not printed)"
