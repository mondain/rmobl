#!/usr/bin/env bash
# Builds the Reticulum-C bridge and the voice codec as static libraries for iOS.
# Writes ios/native/<iphoneos|iphonesimulator>/librmobl_native.a, which the
# Runner links through ios/Flutter/*.xcconfig. Needs Xcode, CMake 3.22 or newer
# and Git. The first build downloads the pinned Reticulum-C and libopus sources.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

for sdk in iphoneos iphonesimulator; do
    build="$root/build/ios-native/$sdk"
    cmake -S "$root/native" -B "$build" -G Xcode \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
        -DBUILD_TESTING=OFF -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
    cmake --build "$build" --config Release --parallel \
        --target rmobl_reticulum rmobl_opus
    out="$root/ios/native/$sdk"
    mkdir -p "$out"
    # One archive, so that the app needs a single -force_load.
    libtool -static -o "$out/librmobl_native.a" \
        $(find "$build" -name '*.a' -path '*Release-*' | sort)
done
