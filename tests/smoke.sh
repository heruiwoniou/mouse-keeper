#!/usr/bin/env bash
# End-to-end smoke test. Starts a real daemon for a few seconds with a 2s
# threshold and stops it again. The cursor moves by 1 point and is restored.
#
# The whole test runs against a temporary MOUSE_KEEPER_STATE_DIR, so it never
# touches the user's real settings, log, or daemon.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/release/mouse-keeper"
TMP_DIR="$(mktemp -d)"
STATE="$TMP_DIR/state"
export MOUSE_KEEPER_STATE_DIR="$STATE"
FAILED=0

stop_daemon() {
    "$BIN" stop >/dev/null 2>&1 || true
}

cleanup() {
    stop_daemon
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

# Pure model tests (no daemon, no cursor) for the quiet-window boundaries.
QUIET_TEST="$TMP_DIR/quiet-hours-test"
if command -v swiftc >/dev/null 2>&1; then
    if swiftc -O \
        "$ROOT/Sources/MouseKeeperCore/QuietHours.swift" \
        "$ROOT/tests/quiet-hours.swift" \
        -o "$QUIET_TEST" >/dev/null 2>&1
    then
        check "quiet-hours boundaries" "$QUIET_TEST"
    else
        echo "FAIL - quiet-hours test did not compile" >&2
        FAILED=1
    fi

    QUIET_INPUT_TEST="$TMP_DIR/quiet-time-input-test"
    if swiftc -O \
        "$ROOT/Sources/MouseKeeperBar/L10n.swift" \
        "$ROOT/Sources/MouseKeeperBar/QuietTime.swift" \
        "$ROOT/Sources/MouseKeeperBar/QuietTimeInput.swift" \
        "$ROOT/tests/quiet-time-input.swift" \
        -o "$QUIET_INPUT_TEST" >/dev/null 2>&1
    then
        check "quiet-time input mask" "$QUIET_INPUT_TEST"
    else
        echo "FAIL - quiet-time input test did not compile" >&2
        FAILED=1
    fi

    IDLE_TEST="$TMP_DIR/idle-tracker-test"
    if swiftc -O \
        "$ROOT/Sources/MouseKeeperCore/IdleTracker.swift" \
        "$ROOT/tests/idle-tracker.swift" \
        -o "$IDLE_TEST" >/dev/null 2>&1
    then
        check "idle tracker scheduling" "$IDLE_TEST"
    else
        echo "FAIL - idle tracker test did not compile" >&2
        FAILED=1
    fi

    LOCALIZATION_TEST="$TMP_DIR/localization-test"
    if swiftc -O -parse-as-library \
        "$ROOT/tests/localization.swift" \
        -o "$LOCALIZATION_TEST" >/dev/null 2>&1
    then
        check "localization resources" "$LOCALIZATION_TEST" "$ROOT"
    else
        echo "FAIL - localization test did not compile" >&2
        FAILED=1
    fi

    LANGUAGE_TEST="$TMP_DIR/language-test"
    if swiftc -O -parse-as-library \
        "$ROOT/Sources/MouseKeeperBar/L10n.swift" \
        "$ROOT/tests/language.swift" \
        -o "$LANGUAGE_TEST" >/dev/null 2>&1
    then
        check "language override" "$LANGUAGE_TEST" "$ROOT"
    else
        echo "FAIL - language test did not compile" >&2
        FAILED=1
    fi

    UPDATE_HANDOFF_TEST="$TMP_DIR/update-handoff-test"
    if swiftc -O \
        "$ROOT/Sources/MouseKeeperBar/UpdateDaemonHandoff.swift" \
        "$ROOT/tests/update-handoff.swift" \
        -o "$UPDATE_HANDOFF_TEST" >/dev/null 2>&1
    then
        check "update daemon handoff" "$UPDATE_HANDOFF_TEST"
    else
        echo "FAIL - update handoff test did not compile" >&2
        FAILED=1
    fi
fi

check "version consistency" bash "$ROOT/tests/version.sh"
check "Sparkle update configuration" bash "$ROOT/tests/sparkle.sh"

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

config_has() {
    local key="$1"
    local value="$2"
    "$BIN" config --json 2>/dev/null | grep -q "\"$key\" : $value"
}

# Help/version/validation do not touch the daemon.
check "help exits 0" bash -c "'$BIN' --help >/dev/null"
check "invalid duration is rejected" bash -c "! '$BIN' start --idle nope 2>/dev/null"
check "config set without values is rejected" bash -c "! '$BIN' config set 2>/dev/null"
check "invalid quiet time is rejected" bash -c "! '$BIN' config set --quiet 24:00-07:00 2>/dev/null"
check "equal quiet times are rejected" bash -c "! '$BIN' config set --quiet 10:00-10:00 2>/dev/null"

stop_daemon
check "not running at test start" not_running

# Quiet hours persist while stopped and can be turned off again.
"$BIN" config set --quiet 23:00-07:00 >/dev/null
check "quiet start persists" bash -c "'$BIN' config --json | grep -q '\"start\" : \"23:00\"'"
check "quiet end persists" bash -c "'$BIN' config --json | grep -q '\"end\" : \"07:00\"'"
"$BIN" config set --quiet off >/dev/null
check "quiet off removes the window" bash -c "! '$BIN' config --json | grep -q '\"quietHours\"'"

# A window around the current time must suppress nudges entirely.
quiet_start="$(date -v-1H +%H:%M)"
quiet_end="$(date -v+1H +%H:%M)"
"$BIN" start --idle 1 --distance 1 --quiet "$quiet_start-$quiet_end" >/dev/null
check "quiet daemon is running" running
sleep 4
quiet_status="$("$BIN" status --json || true)"
check "quiet window is active" bash -c "grep -q '\"quietActive\" : true' <<< '$quiet_status'"
check "quiet window reports its end" bash -c "grep -q '\"quietEndsAt\"' <<< '$quiet_status'"
check "quiet window writes a note" bash -c "grep -q '\"note\" : \"quiet hours\"' <<< '$quiet_status'"
check "quiet window did not nudge" bash -c "! grep -Eq '\"nudgeCount\" : [1-9]' <<< '$quiet_status'"
"$BIN" stop >/dev/null
"$BIN" config set --quiet off >/dev/null


# Settings persist while the daemon is stopped.
"$BIN" config set --idle 4m --distance 2 >/dev/null
check "config persists while stopped" config_has idleThreshold 240
check "config distance persists" config_has distance 2
check "config set does not start the daemon" not_running

# start with no flags uses the saved settings.
"$BIN" start >/dev/null
check "daemon is running after start" running
check "start uses saved idle threshold" bash -c "'$BIN' status --json | grep -q '\"idleThreshold\" : 240'"
check "start uses saved distance" bash -c "'$BIN' status --json | grep -q '\"distance\" : 2'"
check "second start is a no-op" bash -c "'$BIN' start --idle 2 | grep -q 'already running'"
check "no-op start did not change running config" bash -c "'$BIN' status --json | grep -q '\"idleThreshold\" : 240'"

# Changing a setting while running restarts and applies it.
"$BIN" config set --idle 1m >/dev/null
check "config set restarts the daemon" running
check "live idle change applied" bash -c "'$BIN' status --json | grep -q '\"idleThreshold\" : 60'"
check "live change preserves distance" bash -c "'$BIN' status --json | grep -q '\"distance\" : 2'"
check "config file updated" config_has idleThreshold 60

"$BIN" stop >/dev/null
check "daemon stopped" not_running
check "config survives stop" bash -c "test -f '$STATE/config.json'"

# Short threshold for the actual nudge behavior.
"$BIN" start --idle 2 --distance 1 >/dev/null
check "short idle threshold saved" config_has idleThreshold 2

if [ "${MOUSE_KEEPER_TEST_NUDGE:-1}" = "1" ]; then
    # A mouse that is actively being used will (correctly) prevent the nudge.
    # Sample the cursor so that this is reported as a skip instead of a false
    # failure.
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
        # Give the daemon a moment to publish the state after a last-moment
        # nudge.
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
else
    echo "skip - real-cursor nudge disabled (MOUSE_KEEPER_TEST_NUDGE=0)"
fi

"$BIN" stop >/dev/null
check "daemon stopped" not_running
check "pid file removed" bash -c "test ! -e '$STATE/daemon.json'"
check "state file removed" bash -c "test ! -e '$STATE/state.json'"
check "config kept after stop" bash -c "test -f '$STATE/config.json'"
check "stop is idempotent" bash -c "'$BIN' stop | grep -q 'not running'"

if [ "$FAILED" -ne 0 ]; then
    echo "smoke test FAILED" >&2
    exit 1
fi
echo "smoke test passed"
