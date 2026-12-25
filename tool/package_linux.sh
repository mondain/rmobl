#!/usr/bin/env bash
# Packs the release build from `flutter build linux` for people to download.
# Writes build/rmobl-linux-x64-<version>.tar.gz.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
bundle="$root/build/linux/x64/release/bundle"
[[ -x "$bundle/rmobl" ]] || { echo "Run flutter build linux first" >&2; exit 1; }
version="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$root/pubspec.yaml")"
name="rmobl-linux-x64-$version"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
out="$work/$name"
mkdir "$out"
cp -a "$bundle/." "$out/"
chmod 755 "$out"
# The jni plugin's library is built here, but the Linux app does not use it. It
# needs Java and looks for it where the build machine has it.
rm -f "$out/lib/libdartjni.so"
cp "$root/LICENSE" "$out/"
cp -r "$root/assets/licenses" "$out/licenses"
cat > "$out/README.txt" <<TEXT
RMobl $version for Linux, x86-64

Needs Ubuntu 24.04 or newer, or another system with glibc 2.38 or newer, with
GTK 3, and PulseAudio or PipeWire for sound. On Ubuntu:

    sudo apt install libgtk-3-0t64 libpulse0 libegl1 libgles2

Run it from this folder, or from anywhere by its full path:

    ./rmobl

Calls and push-to-talk need a Reticulum node to connect to, or for push-to-talk
an RNode radio on USB or Bluetooth. Pair a Bluetooth radio first, in the
system's Bluetooth settings. For a USB radio, add yourself to the dialout group,
then log out and in:

    sudo usermod -aG dialout \$USER

Calls have echo cancellation (WebRTC AEC3). It has had little testing, so use
headphones if the other side hears itself.

Setup and full documentation:
https://github.com/mondain/rmobl/tree/v$version#readme

RMobl is MIT licensed, see LICENSE. Its source, with the build that links the
libraries, is at https://github.com/mondain/rmobl/tree/v$version

The licenses of every bundled library are in the app, under About RMobl, View
licenses. Those of the C libraries are also in licenses/.

lib/librmobl_codec2.so holds Codec2 1.2.0, under the LGPL 2.1, and may be
replaced. Its source is attached to the release this file came from, as
codec2-1.2.0-source.tar.gz.

The app includes the Dart packages bluez and dbus, under the Mozilla Public
License 2.0, unmodified. About RMobl says where to get their source.
TEXT
tar -C "$work" -czf "$root/build/$name.tar.gz" "$name"
echo "build/$name.tar.gz"

# The LGPL asks that Codec2's source be offered where its binary is. This is the
# checkout the build compiled.
codec2="$root/build/linux/x64/release/_deps/codec2-src"
git -C "$codec2" archive --prefix=codec2-1.2.0/ \
    -o "$root/build/codec2-1.2.0-source.tar.gz" HEAD
echo "build/codec2-1.2.0-source.tar.gz"
