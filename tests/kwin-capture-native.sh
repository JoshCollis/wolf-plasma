#!/usr/bin/env bash
set -euo pipefail

kwin=$(realpath -- "${1:?usage: $0 CANDIDATE_KWIN_WAYLAND [PARENT_KWIN_WAYLAND]}")
parent_kwin=$(realpath -- "${2:-$kwin}")
test -x "$kwin" && test -x "$parent_kwin"
if [[ ! -r /dev/udmabuf || ! -w /dev/udmabuf ]] && ! compgen -G '/dev/dri/renderD*' >/dev/null; then
    echo "BLOCKED: KWin 6.8.3 needs a usable render node or read/write /dev/udmabuf." >&2
    exit 77
fi

root=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
export XDG_RUNTIME_DIR="$work/runtime"
parent_socket="$XDG_RUNTIME_DIR/capture-parent"
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/data"
export LIBGL_ALWAYS_SOFTWARE=1 MESA_SHADER_CACHE_DIR="$work"
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET DBUS_SESSION_BUS_ADDRESS
mkdir -m 700 "$XDG_RUNTIME_DIR" "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
mkdir -m 700 "$work/child-runtime" "$work/child-config"
ulimit -S -c 0

cleanup() {
    local rc=$?
    local logs=()
    trap - EXIT
    if (( rc != 0 )); then
        ls -l -- "$XDG_RUNTIME_DIR" "$work/child-runtime" >&2
        if [[ -n ${child_pid:-} ]] && ! kill -0 "$child_pid" 2>/dev/null; then
            wait "$child_pid" || printf 'Nested compositor exit: %s\n' "$?" >&2
        fi
    fi
    for pidfile in "$work/child.pid" "$work/parent.pid"; do
        if [[ -f $pidfile ]]; then
            kill "$(cat "$pidfile")" 2>/dev/null || true
        fi
    done
    for pid in "${fixture_pid:-}" "${child_pid:-}" "${parent_pid:-}"; do
        if [[ -n $pid ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
    for log in parent child fixture; do
        if [[ -f $work/$log.log ]]; then
            logs+=("$work/$log.log")
            if (( rc != 0 )); then
                printf '\n--- %s ---\n' "$log" >&2
                grep -E 'Accepting client connections on sockets|FATAL|No render device' "$work/$log.log" >&2 || true
                tail -65 "$work/$log.log" >&2
            fi
        fi
    done
    if [[ -n ${CAPTURE_LOG_DIR:-} && ${#logs[@]} -gt 0 ]]; then
        mkdir -p -- "$CAPTURE_LOG_DIR"
        cp -- "${logs[@]}" "$CAPTURE_LOG_DIR/"
    fi
    rm -r -- "$work"
    exit "$rc"
}
trap cleanup EXIT

if [[ -n ${CAPTURE_TEST_CLIENT:-} ]]; then
    client=$(realpath -- "$CAPTURE_TEST_CLIENT")
    test -x "$client"
else
    client="$work/client"
    bash "$root/build-kwin-capture-client.sh" "$client"
fi

export KWIN_COMPOSE=O2
options=(--width 640 --height 480 --no-lockscreen --no-kactivities --no-global-shortcuts)
# Expansion belongs to the subshell whose PID we record.
# shellcheck disable=SC2016
start='printf "%s\n" "$$" > "$1"; shift; exec "$@"'
dbus-run-session -- bash -c "$start" bash "$work/parent.pid" \
    "$parent_kwin" --virtual --socket capture-parent "${options[@]}" >"$work/parent.log" 2>&1 &
parent_pid=$!
for (( attempt=0; attempt<600; attempt++ )); do
    [[ -S $parent_socket ]] && break
    kill -0 "$parent_pid"
    sleep .1
done
test -S "$parent_socket"
timeout 200 "$client" "$work/child-runtime/wayland-0" >"$work/fixture.log" 2>&1 &
fixture_pid=$!
for (( attempt=0; attempt<400; attempt++ )); do
    if grep -q '^READY:' "$work/fixture.log"; then
        break
    fi
    kill -0 "$parent_pid"
    kill -0 "$fixture_pid"
    sleep .025
done
grep -q '^READY:' "$work/fixture.log"

WAYLAND_DEBUG=client XDG_RUNTIME_DIR="$work/child-runtime" XDG_CONFIG_HOME="$work/child-config" \
    dbus-run-session -- bash -c "$start" bash "$work/child.pid" \
    "$kwin" --wayland-display "$parent_socket" \
    --fullscreen "${options[@]}" >"$work/child.log" 2>&1 &
child_pid=$!
wait "$fixture_pid"
fixture_pid=
cat "$work/fixture.log"
# Assert the protocol events on the outer connection as well as native client behavior.
test "$(grep -Ec 'zwp_locked_pointer_v1[#@][0-9]+\.locked\(' "$work/child.log")" = 5
test "$(grep -Ec 'zwp_locked_pointer_v1[#@][0-9]+\.destroy\(' "$work/child.log")" = 5
printf '%s\n' 'PASS: five acknowledged outer Wayland locks, each destroyed'
