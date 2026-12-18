#!/usr/bin/env bash
# Install an APK on the running emulator, open Tinker, look around and fail on a crash or a script error.
# Usage: tools/emulator_check.sh <apk> <out_dir>
set -u
APK="$1"; OUT="$2"; PKG="my.otono.tinker"
mkdir -p "$OUT"
adb wait-for-device
adb install -r "$APK" || exit 1
adb logcat -c
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null
shot() { sleep "$2"; adb exec-out screencap -p > "$OUT/$1.png"; echo "shot $1"; }
shot 01_start 20
read -r W H < <(adb shell wm size | sed -E 's/.* ([0-9]+)x([0-9]+).*/\1 \2/')
tap() { adb shell input tap "$1" "$2"; }
# Close any first-run card (tap the middle), then the screen as it stands.
tap $((W/2)) $((H*3/4)); shot 02_after_tap 4
adb shell input keyevent KEYCODE_BACK; shot 03_back 3
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null; shot 04_resume 5
# A short random walk over the UI (fixed seed so a failure can be repeated).
adb shell monkey -p "$PKG" -s 4242 --throttle 400 --pct-syskeys 0 --pct-appswitch 0 120 >/dev/null 2>&1
shot 05_monkey 3
adb logcat -d > "$OUT/logcat.txt"
PID_OK=$(adb shell pidof "$PKG" || true)
fail=0
if grep -E "FATAL EXCEPTION|SIGSEGV|SIGABRT" "$OUT/logcat.txt" | grep -v "^--" >/dev/null; then echo "crash in logcat"; fail=1; fi
if grep -E "SCRIPT ERROR|USER SCRIPT ERROR|Parse Error" "$OUT/logcat.txt" >/dev/null; then
  echo "Godot script error:"; grep -E -A3 "SCRIPT ERROR|Parse Error" "$OUT/logcat.txt" | head -40; fail=1; fi
if [ -z "$PID_OK" ]; then echo "app not running at the end"; fail=1; fi
exit $fail
