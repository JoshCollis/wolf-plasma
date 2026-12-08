#!/usr/bin/env bash
# Build the local candidate from an exact, clean KWin checkout.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
source_dir=$(realpath -- "${1:?usage: $0 KWIN_SOURCE BUILD_DIRECTORY}")
mkdir -p -- "${2:?missing build directory}"
build_dir=$(realpath -- "$2")
patch="$root/build/kwin-v6.8.3-pointer-capture.patch"

test "$(git -C "$source_dir" rev-parse HEAD)" = 3e528155d822d41285a509d09751a88fa956267f
if [[ -z $(git -C "$source_dir" status --porcelain) ]]; then
    git -C "$source_dir" apply --check "$patch"
    git -C "$source_dir" apply "$patch"
else
    # Accept a rerun against exactly this patch, without masking other edits.
    git -C "$source_dir" diff --binary HEAD | cmp - "$patch"
    test -z "$(git -C "$source_dir" ls-files --others --exclude-standard)"
fi

cmake -S "$source_dir" -B "$build_dir" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release "-DCMAKE_CXX_FLAGS_RELEASE=${KWIN_RELEASE_FLAGS:--O2 -DNDEBUG}" \
    -DBUILD_TESTING=OFF -DKWIN_BUILD_X11=OFF -DKWIN_BUILD_KCMS=OFF \
    -DKWIN_BUILD_RUNNERS=OFF -DKWIN_BUILD_OVERVIEW=OFF
cmake --build "$build_dir" --target kwin_wayland --parallel "${KWIN_BUILD_JOBS:-4}"
