#!/usr/bin/env bash
# Builds the Reticulum-C bridge and the voice codecs as static libraries for iOS.
# Writes librmobl_native.a and libcodec2.a under
# ios/native/<iphoneos|iphonesimulator>/, which the Runner links through
# ios/Flutter/*.xcconfig. Needs Xcode, CMake 3.22 or newer and Git. The first
# build downloads the pinned Reticulum-C, libopus and Codec2 sources.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# Said outright: with Makefiles, a bare --parallel puts no limit on the jobs.
jobs="$(sysctl -n hw.ncpu)"

for sdk in iphoneos iphonesimulator; do
    # Not the Xcode generator: when cross compiling, Codec2 first builds a code
    # generator for this machine, and expects the Makefile layout.
    build="$root/build/ios-make/$sdk"
    cmake -S "$root/native" -B "$build" -G "Unix Makefiles" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
        -DBUILD_TESTING=OFF
    cmake --build "$build" --parallel "$jobs" \
        --target rmobl_reticulum rmobl_opus rmobl_codec2
    out="$root/ios/native/$sdk"
    mkdir -p "$out"
    # One archive, so that the app needs a single -force_load. Codec2 itself is
    # kept apart, so that only the parts the app calls are linked.
    libtool -static -o "$out/librmobl_native.a" \
        $(find "$build" -name '*.a' ! -name libcodec2.a \
            ! -path '*codec2_native*' | sort)
    cp "$build/_deps/codec2-build/src/libcodec2.a" "$out/libcodec2.a"
done
