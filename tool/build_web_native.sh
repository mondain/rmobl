#!/usr/bin/env bash
# Builds the Reticulum-C module the web app loads into web/native/.
# Needs Emscripten, CMake 3.22 or newer, Git and Node.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="$root/build/web-native"

emcmake cmake -S "$root/native" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release -DRMOBL_BUILD_OPUS=OFF -DBUILD_TESTING=ON
cmake --build "$build" --parallel
ctest --test-dir "$build" --output-on-failure

mkdir -p "$root/web/native"
cp "$build/rmobl_reticulum_web.js" "$build/rmobl_reticulum_web.wasm" "$root/web/native/"
