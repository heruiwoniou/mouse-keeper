#!/usr/bin/env bash
# End-to-end smoke test. Starts a real daemon for a few seconds with a 2s
# threshold and stops it again. The cursor moves by 1 point and is restored.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/mouse-keeper"
STATE="$HOME/Library/Application Support/mouse-keeper"
TMP_DIR="$(mktemp -d)"
FAILED=0

cleanup() {
    "$BIN" stop >/dev/null 2>&1 || true
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# A tiny helper that reports the cursor position, so a failed nudge can be
# attributed either to real user mouse movement or to a genuine bug.
CURSOR_PROBE="$TMP_DIR/cursor-position"
if command -v swiftc >/dev/null 2>&1 &&
    swiftc -O "$ROOT/tests/cursor-position.swift" -o "$CURSOR_PROBE" >/dev/null 2>&1; then
    :
else
    CURSOR_PROBE=""
fi

cursor_position() {
    if [ -n "$CURSOR_PROBE" ]; then
        "$CURSOR_PROBE" 2>/dev/null || true
    fi
}

check() {
    local description="$1"
    shift
    if "$@"; then
        echo "ok   - $description"
    else
        echo "FAIL - $description" >&2
        FAILED=1
    fi
}

nudge_seen() {
    local output
    output="$("$BIN" status --json || true)"
    grep -Eq '"nudgeCount" : [1-9]' <<<"$output"
}

running() {
    local output
    output="$("$BIN" status --json || true)"
    grep -q '"running" : true' <<<"$output"
}

not_running() {
    local output
    output="$("$BIN" status --json || true)"
    grep -q '"running" : false' <<<"$output"
}

# Help/version/validation do not touch the daemon.
check "help exits 0" bash -c "'$BIN' --help >/dev/null"
check "invalid duration is rejected" bash -c "! '$BIN' start --idle nope 2>/dev/null"

cleanup
check "not running at test start" not_running

"$BIN" start --idle 2 --distance 1 >/dev/null
check "daemon is running after start" running
check "second start is a no-op" bash -c "'$BIN' start --idle 2 | grep -q 'already running'"

# A mouse that is actively being used will (correctly) prevent the nudge. Sample
# the cursor so that this is reported as a skip instead of a false failure.
cursor_moved=0
initial_position="$(cursor_position)"
for _ in $(seq 1 60); do
    if nudge_seen; then
        break
    fi
    if [ -n "$initial_position" ] &&
        [ "$initial_position" != "$(cursor_position)" ]; then
        cursor_moved=1
    fi
    perl -e 'select(undef, undef, undef, 0.2)'
done

if ! nudge_seen; then
    # Give the daemon a moment to publish the state after a last-moment nudge.
    perl -e 'select(undef, undef, undef, 0.5)'
fi

if nudge_seen; then
    echo "ok   - cursor is nudged after the threshold"
    check "nudge is logged" bash -c "grep -q 'nudged at' '$STATE/mouse-keeper.log'"
elif [ "$cursor_moved" -eq 1 ]; then
    echo "ok   - nudge skipped: cursor was moved during the test (correct behavior)"
else
    echo "FAIL - no nudge while the cursor stayed idle" >&2
    FAILED=1
fi

"$BIN" stop >/dev/null
check "daemon stopped" not_running
check "pid file removed" bash -c "test ! -e '$STATE/daemon.json'"
check "state file removed" bash -c "test ! -e '$STATE/state.json'"
check "stop is idempotent" bash -c "'$BIN' stop | grep -q 'not running'"

if [ "$FAILED" -ne 0 ]; then
    echo "smoke test FAILED" >&2
    exit 1
fi
echo "smoke test passed"
