#!/usr/bin/env bash
# Takes the App Store screenshots in store/app-store/ on the iOS simulators:
# integration_test/store_screenshots_test.dart stages each screen with made-up
# peers and waits while this script photographs the simulator, with the status
# bar set to 9:41, full signal and a charging battery.
#
# "device" takes them on the connected iPhone instead, with the status bar the
# phone shows, since that cannot be overridden. The staging uses made-up peers
# and in-memory storage, so it does not touch the phone's identity or contacts.
# The pictures are the phone's own size, which is only a store size if the
# phone is a 6.9-inch or 6.5-inch model.
#
# Usage: tool/store_screenshots.sh [iphone|ipad|device ...]   (default: iphone ipad)
set -euo pipefail
cd "$(dirname "$0")/.."

name_of() {
  case "$1" in
    iphone) echo "iPhone 17 Pro Max" ;;
    ipad) echo "iPad Pro 13-inch (M5)" ;;
    device) echo "the connected iPhone" ;;
    *) echo "unknown device: $1" >&2; exit 2 ;;
  esac
}
out_of() {
  case "$1" in
    iphone) echo "store/app-store/iphone-6.9" ;;
    ipad) echo "store/app-store/ipad-13" ;;
    device) echo "store/app-store/iphone-device" ;;
  esac
}

udid_of() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    for device in devices:
        if device["name"] == name:
            print(device["udid"])
            sys.exit(0)
sys.exit("no simulator named " + name)
' "$1"
}

device_udid() {
  flutter devices --machine | python3 -c '
import json, sys
for d in json.load(sys.stdin):
    if d["targetPlatform"] == "ios" and not d["emulator"]:
        print(d["id"])
        sys.exit(0)
sys.exit("no iPhone is connected")
'
}

# Takes the screenshots on the connected iPhone. flutter test would uninstall
# the app, and iOS then forgets the developer trust, so --no-uninstall.
shoot_device() {
  local udid shots log runner done_shots=" "
  udid=$(device_udid)
  shots=$(mktemp -d)
  log="$shots/flutter.log"
  echo "== device: $udid"
  flutter test integration_test/store_screenshots_test.dart -d "$udid" \
    --no-uninstall >"$log" 2>&1 &
  runner=$!
  while kill -0 "$runner" 2>/dev/null; do
    for name in $(sed -n 's/.*STORE_SHOT \([0-9a-z-]*\).*/\1/p' "$log"); do
      case "$done_shots" in *" $name "*) continue ;; esac
      done_shots="$done_shots$name "
      flutter screenshot -d "$udid" --type=device -o "$shots/$name.png" >/dev/null
      echo "   took $name"
    done
    sleep 0.5
  done
  if ! wait "$runner"; then
    tail -30 "$log"
    exit 1
  fi
  out=$(out_of device)
  mkdir -p "$out"
  rm -f "$out"/*.png
  cp "$shots"/*.png "$out/"
  echo "   wrote $(ls "$shots"/*.png | wc -l | tr -d ' ') screenshots to $out"
}

if [ $# -eq 0 ]; then set -- iphone ipad; fi
for k in "$@"; do
  if [ "$k" = device ]; then shoot_device; continue; fi
  {
    udid=$(udid_of "$(name_of "$k")")
    shots=$(mktemp -d)
    echo "== $k: $(name_of "$k") ($udid)"
    xcrun simctl boot "$udid" 2>/dev/null || true
    xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl ui "$udid" appearance light
    xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charging \
      --batteryLevel 100 --wifiBars 3 --cellularBars 4 --cellularMode active

    flutter test integration_test/store_screenshots_test.dart -d "$udid" \
      --dart-define=SHOTS_DIR="$shots" >"$shots/flutter.log" 2>&1 &
    runner=$!
    while kill -0 "$runner" 2>/dev/null; do
      for req in "$shots"/*.req; do
        [ -e "$req" ] || continue
        name=$(basename "$req" .req)
        xcrun simctl io "$udid" screenshot --type=png "$shots/$name.png" >/dev/null 2>&1
        rm "$req"
        touch "$shots/$name.ok"
      done
      sleep 0.2
    done
    if ! wait "$runner"; then
      tail -30 "$shots/flutter.log"
      exit 1
    fi
    out=$(out_of "$k")
    mkdir -p "$out"
    rm -f "$out"/*.png
    cp "$shots"/*.png "$out/"
    xcrun simctl status_bar "$udid" clear
    echo "   wrote $(ls "$shots"/*.png | wc -l | tr -d ' ') screenshots to $out"
  }
done
git checkout -q pubspec.lock
