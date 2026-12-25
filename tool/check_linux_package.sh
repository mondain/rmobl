#!/usr/bin/env bash
# Fails unless a Linux package holds what someone who did not build it needs,
# and nothing that only works on the machine that did.
set -euo pipefail

archive="${1:?usage: check_linux_package.sh ARCHIVE}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tar -C "$work" -xzf "$archive"
root="$work/$(basename "$archive" .tar.gz)"

fail() { echo "$*" >&2; exit 1; }

for file in rmobl lib/libapp.so lib/libflutter_linux_gtk.so \
    lib/librmobl_reticulum.so lib/librmobl_opus.so lib/librmobl_codec2.so \
    data/icudtl.dat README.txt LICENSE licenses/codec2.txt \
    licenses/webrtc.txt licenses/abseil.txt licenses/bzip2.txt; do
    [[ -f "$root/$file" ]] || fail "Missing $file"
done
[[ -x "$root/rmobl" ]] || fail "rmobl is not executable"

for binary in "$root/rmobl" "$root"/lib/*.so; do
    name="${binary#"$root/"}"
    dynamic="$(readelf -d "$binary")"
    if grep -q 'libjvm' <<<"$dynamic"; then fail "$name needs Java"; fi
    while read -r entry; do
        [[ "$entry" == '$ORIGIN'* ]] || fail "$name looks for libraries in $entry"
    done < <(sed -n 's/.*R[UN]*PATH.*\[\(.*\)\]/\1/p' <<<"$dynamic" | tr ':' '\n')
    missing="$(ldd "$binary" | grep 'not found' || true)"
    [[ -z "$missing" ]] || fail "$name: $missing"
done
echo "$(basename "$archive") is complete"
