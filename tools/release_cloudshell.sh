#!/usr/bin/env bash
# One command for a Play release from Google Cloud Shell (or any Linux box with gcloud signed in to the project):
#   curl -fsSL https://raw.githubusercontent.com/nehmebassel/tinker/main/tools/release_cloudshell.sh | bash
# Clones/updates the repo, installs the toolchain under /tmp (Cloud Shell's home is only 5 GB), builds web + the
# R8 release bundle with the real Firebase config, signs it with the upload key from Secret Manager, and uploads it
# to the internal testing track (Play's pre-launch report runs it on real devices). Production is promoted by a
# person in Play Console.
# Settings (environment): PROJECT, ANDROID_APP_ID, PLAY_SERVICE_ACCOUNT, TRACK, REF, SKIP_UPLOAD=1.
set -euo pipefail
PROJECT=${PROJECT:-gen-lang-client-0293187856}
ANDROID_APP_ID=${ANDROID_APP_ID:-1:1053857179342:android:aca0010d2fd3a1fb5e929f}
PLAY_SERVICE_ACCOUNT=${PLAY_SERVICE_ACCOUNT:-tinker-api@$PROJECT.iam.gserviceaccount.com}
TRACK=${TRACK:-internal}
REF=${REF:-main}
W=${WORK:-/tmp/tinker-release}
mkdir -p "$W"
export XDG_DATA_HOME=$W/xdg-data XDG_CONFIG_HOME_GODOT=$W/xdg-config GRADLE_USER_HOME=$W/gradle
export ANDROID_HOME=$W/android-sdk
if [ -d "$W/tinker/.git" ]; then git -C "$W/tinker" fetch -q --depth 1 origin "$REF" && git -C "$W/tinker" checkout -q FETCH_HEAD
else git clone -q --depth 1 --branch "$REF" https://github.com/nehmebassel/tinker "$W/tinker"; fi
cd "$W/tinker"
# Godot reads editor settings from XDG_CONFIG_HOME; keep gcloud's own config where it is.
export CLOUDSDK_CONFIG=${CLOUDSDK_CONFIG:-$HOME/.config/gcloud}
export XDG_CONFIG_HOME=$XDG_CONFIG_HOME_GODOT
if ! command -v gradle >/dev/null || ! gradle --version 2>/dev/null | grep -q "Gradle 8"; then
  [ -x "$W/gradle-8.14.3/bin/gradle" ] || { curl -fsSL -o "$W/g.zip" https://services.gradle.org/distributions/gradle-8.14.3-bin.zip && unzip -qo "$W/g.zip" -d "$W" && rm "$W/g.zip"; }
  export GRADLE=$W/gradle-8.14.3/bin/gradle
fi
# JDK 17 for the Android Gradle plugin.
J17=$(ls -d /usr/lib/jvm/*17* 2>/dev/null | head -1 || true); [ -n "$J17" ] && export JAVA_HOME=$J17
bash tools/setup.sh
export PATH=$W/tinker/tools:$PATH
PROJECT=$PROJECT ANDROID_APP_ID=$ANDROID_APP_ID bash tools/build_clients.sh
PROJECT=$PROJECT bash tools/build_aab.sh | tee "$W/aab.log"
AAB=$(ls -t build/play/tinker-*.aab | head -1)
CODE=$(basename "$AAB" .aab | cut -d- -f2)
cp "$AAB" "$W/"
[ -f "build/play/mapping-$CODE.txt" ] && cp "build/play/mapping-$CODE.txt" "$W/"
echo "Bundle: $W/$(basename "$AAB")"
if [ "${SKIP_UPLOAD:-0}" != "1" ]; then
  PLAY_SERVICE_ACCOUNT=$PLAY_SERVICE_ACCOUNT python3 tools/play_upload.py "$AAB" --track "$TRACK" \
    --mapping "build/play/mapping-$CODE.txt" --name "$(sed -nE 's/^config\/version="([^"]+)"/\1/p' game/project.godot)"
fi
