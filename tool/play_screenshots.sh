#!/usr/bin/env bash
# Takes the Google Play screenshots in store/google-play/screenshots/ on a
# running Android emulator: integration_test/store_screenshots_test.dart stages
# each screen with made-up peers and waits while this script photographs it.
#
# The test uninstalls the app when it finishes, deleting its identity and
# contacts, so this only runs on an emulator.
#
# Usage: tool/play_screenshots.sh [phone|tablet-7|tablet-10 ...]  (default: all)
# Set SERIAL to pick one of several emulators.
set -euo pipefail
cd "$(dirname "$0")/.."

adb=$(command -v adb || echo "${ANDROID_HOME:-$HOME/Android/Sdk}/platform-tools/adb")
serial=${SERIAL:-$("$adb" devices | awk '/^emulator-.*device$/ { print $1; exit }')}
[[ "$serial" == emulator-* ]] || { echo "start an emulator first" >&2; exit 1; }
package=org.gregoire.rmobl
shots=/data/data/$package/cache
device() { "$adb" -s "$serial" "$@"; }
demo() { device shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null; }

restore() {
  demo exit || true
  device shell wm size reset || true
  device shell wm density reset || true
}
trap restore EXIT

if [ $# -eq 0 ]; then set -- phone tablet-7 tablet-10; fi
for kind in "$@"; do
  # All 9:16, as Google Play asks.
  case "$kind" in
    phone) size=1080x1920 density=360 ;;
    tablet-7) size=1080x1920 density=320 ;;
    tablet-10) size=1440x2560 density=420 ;;
    *) echo "unknown kind: $kind" >&2; exit 2 ;;
  esac
  echo "== $kind ($size at $density dpi) on $serial"
  device shell wm size "$size"
  device shell wm density "$density"
  device shell settings put global sysui_demo_allowed 1
  demo enter
  demo clock -e hhmm 0941
  demo battery -e level 100 -e plugged false
  demo network -e wifi show -e level 4 -e mobile hide
  demo notifications -e visible false

  out=store/google-play/screenshots/$kind
  work=$(mktemp -d)
  flutter test integration_test/store_screenshots_test.dart -d "$serial" \
    --dart-define=SHOTS_DIR="$shots" >"$work/flutter.log" 2>&1 &
  runner=$!
  while kill -0 "$runner" 2>/dev/null; do
    # Fails until the app is installed and has asked.
    for req in $(device shell run-as $package ls cache 2>/dev/null | tr -d '\r' | grep '\.req$' || true); do
      name=${req%.req}
      device exec-out screencap -p >"$work/$name.png"
      device shell run-as $package rm "cache/$req"
      device shell run-as $package touch "cache/$name.ok"
    done
    sleep 0.2
  done
  if ! wait "$runner"; then
    tail -30 "$work/flutter.log"
    exit 1
  fi
  rm -rf "$out"
  mkdir -p "$out"
  for shot in "$work"/*.png; do
    # Play takes at most eight and no alpha channel.
    [[ "$shot" == *01-connect.png ]] && continue
    convert "$shot" -alpha off "PNG24:$out/$(basename "$shot")"
  done
  echo "   wrote $(ls "$out" | wc -l) screenshots to $out"
done
