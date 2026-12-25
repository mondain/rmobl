#!/usr/bin/env bash
# Tests the Linux audio engine against a temporary silent device, so that
# nothing is heard. Needs a running PulseAudio or PipeWire server, pactl and
# the libpulse development files.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="$root/build/linux-audio"
cmake -S "$root/linux/audio" -B "$build"
cmake --build "$build"

sink="rmobl_test_$$"
module="$(pactl load-module module-null-sink "sink_name=$sink")"
trap 'pactl unload-module "$module"' EXIT
PULSE_SINK="$sink" PULSE_SOURCE="$sink.monitor" timeout 60 "$build/voice_audio_test"
