#!/usr/bin/env bash
set -euo pipefail

output=${1:?usage: $0 OUTPUT_BINARY}
root=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT

protocols=${WAYLAND_PROTOCOLS_DIR:-/usr/share/wayland-protocols}
fake=${KWIN_FAKE_INPUT_XML:-/usr/share/plasma-wayland-protocols/fake-input.xml}
sources=()
for xml in "$fake" "$protocols"/unstable/{pointer-constraints/pointer-constraints-unstable-v1,relative-pointer/relative-pointer-unstable-v1}.xml \
    "$protocols/stable/xdg-shell/xdg-shell.xml"; do
    name=$(basename "$xml" .xml)
    wayland-scanner client-header "$xml" "$work/$name-client.h"
    wayland-scanner private-code "$xml" "$work/$name-protocol.c"
    sources+=("$work/$name-protocol.c")
done
cc -std=c11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter -I "$work" \
    "$root/kwin-capture-native.c" "${sources[@]}" -lwayland-client -o "$output"
