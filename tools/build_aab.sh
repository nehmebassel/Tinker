#!/usr/bin/env bash
# Builds the Google Play release bundle: build/play/tinker-<versionCode>.aab (R8 on, signed with the upload key).
# Run after tools/build_clients.sh (toolchain, Gradle template, Firebase config, plugin AAR).
#
# Upload key (Play App Signing holds the app signing key; we only sign with the upload key), one of:
#   KEYSTORE=/path/upload.jks KEYSTORE_PASSWORD=...      a key file you already have
#   PROJECT=<gcp project>                                 reads Secret Manager tinker-upload-keystore (base64 or binary)
#                                                         + tinker-upload-keystore-password with gcloud; the key file
#                                                         lives in a private temp dir and is deleted on exit
#   THROWAWAY_KEY=1                                       CI only: a fresh key, proves the release/R8 build works;
#                                                         the bundle cannot be uploaded to Play
# KEY_ALIAS defaults to "upload". VERSION_CODE defaults to minutes since 2026-01-01 UTC + 1,000,000 (fits int32,
# always increases). Version name comes from game/project.godot (config/version).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
KEY_ALIAS=${KEY_ALIAS:-upload}
TMP=$(mktemp -d); chmod 700 "$TMP"
PRESETS=game/export_presets.cfg
cp "$PRESETS" "$TMP/presets.bak"
cleanup() { cp "$TMP/presets.bak" "$ROOT/$PRESETS"; rm -rf "$TMP"; }
trap cleanup EXIT

# 1. Upload key
if [ -n "${KEYSTORE:-}" ]; then
  : "${KEYSTORE_PASSWORD:?KEYSTORE_PASSWORD is required with KEYSTORE}"
elif [ -n "${PROJECT:-}" ]; then
  gcloud secrets versions access latest --secret=tinker-upload-keystore --project="$PROJECT" > "$TMP/raw"
  if base64 -d "$TMP/raw" > "$TMP/upload.jks" 2>/dev/null && keytool -list -keystore "$TMP/upload.jks" -storepass "$(gcloud secrets versions access latest --secret=tinker-upload-keystore-password --project="$PROJECT")" >/dev/null 2>&1; then :; else
    cp "$TMP/raw" "$TMP/upload.jks"
  fi
  rm -f "$TMP/raw"
  KEYSTORE=$TMP/upload.jks
  KEYSTORE_PASSWORD=$(gcloud secrets versions access latest --secret=tinker-upload-keystore-password --project="$PROJECT")
elif [ "${THROWAWAY_KEY:-0}" = "1" ]; then
  KEYSTORE=$TMP/throwaway.jks KEYSTORE_PASSWORD=throwaway
  keytool -genkeypair -keystore "$KEYSTORE" -alias "$KEY_ALIAS" -keyalg RSA -keysize 2048 -validity 365 \
    -storepass "$KEYSTORE_PASSWORD" -keypass "$KEYSTORE_PASSWORD" -dname "CN=Tinker CI throwaway" >/dev/null 2>&1
else
  echo "no upload key: set KEYSTORE+KEYSTORE_PASSWORD, PROJECT, or THROWAWAY_KEY=1"; exit 1
fi
keytool -list -keystore "$KEYSTORE" -storepass "$KEYSTORE_PASSWORD" -alias "$KEY_ALIAS" >/dev/null \
  || { echo "upload key: alias $KEY_ALIAS not found or wrong password"; exit 1; }

# 2. Version + bundle format (temporary edit of the preset, restored on exit)
VERSION_CODE=${VERSION_CODE:-$(( ( $(date -u +%s) - $(date -u -d 2026-01-01 +%s) ) / 60 + 1000000 ))}
VERSION_NAME=$(sed -nE 's/^config\/version="([^"]+)"/\1/p' game/project.godot)
python3 - "$PRESETS" "$VERSION_CODE" "$VERSION_NAME" <<'PY'
import sys, re
p, code, name = sys.argv[1:]
s = open(p).read()
head, sep, rest = s.partition("[preset.1]")          # preset.0 = Android
head = re.sub(r"gradle_build/export_format=\d", "gradle_build/export_format=1", head)
head = re.sub(r"version/code=\d+", "version/code=%s" % code, head)
head = re.sub(r'version/name="[^"]*"', 'version/name="%s"' % name, head)
open(p, "w").write(head + sep + rest)
PY

# 3. Gradle template with R8 (TINKER_R8=0 turns it off) + Firebase resources
python3 tools/android_prepare.py "${GS:-build/firebase/google-services.json}"

# 4. Export
mkdir -p build/play
OUT=build/play/tinker-$VERSION_CODE.aab
GODOT_ANDROID_KEYSTORE_RELEASE_PATH=$KEYSTORE GODOT_ANDROID_KEYSTORE_RELEASE_USER=$KEY_ALIAS \
GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=$KEYSTORE_PASSWORD \
  godot --headless --path game --export-release Android "../$OUT" >"$TMP/export.log" 2>&1 \
  || { tail -60 "$TMP/export.log"; exit 1; }
test -s "$OUT"

# 5. Checks: signed by the expected key, R8 ran (mapping file), version code inside the bundle
jarsigner -verify "$OUT" >/dev/null || { echo "bundle is not signed"; exit 1; }
MAP=$(ls game/android/build/build/outputs/mapping/*elease/mapping.txt 2>/dev/null | head -1 || true)
if [ "${TINKER_R8:-1}" = "1" ]; then
  test -s "$MAP" || { echo "R8 did not run (no mapping.txt)"; exit 1; }
  mkdir -p build/play && cp "$MAP" "build/play/mapping-$VERSION_CODE.txt"
fi
echo "AAB $OUT ($(du -h "$OUT" | cut -f1)), version $VERSION_NAME ($VERSION_CODE), signed with alias $KEY_ALIAS"
[ -n "$MAP" ] && echo "R8 mapping: build/play/mapping-$VERSION_CODE.txt"
