#!/usr/bin/env bash
# Build, install, and optionally start mouse-keeper.
# Also handles uninstall so install.sh and `mouse-keeper uninstall` form one loop.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BINARY="mouse-keeper"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
INSTALLED="$BIN_DIR/$BINARY"
STATE_DIR="$HOME/Library/Application Support/mouse-keeper"
MANIFEST="$STATE_DIR/installed-binary"
APP_DIR="${APP_DIR:-$HOME/Applications}"
APP_BUNDLE="$APP_DIR/Mouse Keeper.app"
LEGACY_APP_BUNDLE="$APP_DIR/mouse-keeper.app"
APP_MANIFEST="$STATE_DIR/installed-app"

UNINSTALL=0
NO_PERMISSION=0
START=0
APP_ENABLED=1
LAUNCH_APP=0
TMP_DIR=""

usage() {
    cat <<EOF
Usage: ./install.sh [options]

Build mouse-keeper and install it to \$PREFIX/bin (default: ~/.local/bin),
then request macOS Accessibility permission and install the menu bar app to
\$APP_DIR/Mouse Keeper.app (default: ~/Applications).

Options:
  --uninstall       Stop the daemon and remove the CLI, menu bar app and state
  --no-app          Do not build or install the menu bar app
  --launch-app      Open the menu bar app after installing
  --no-permission   Do not request Accessibility permission
  --start           Start the daemon after installing
  -h, --help        Show this help

Environment:
  PREFIX            Install prefix (default: \$HOME/.local)
  APP_DIR           Menu bar app folder (default: \$HOME/Applications)

Examples:
  ./install.sh
  ./install.sh --launch-app
  PREFIX=/usr/local ./install.sh
  ./install.sh --uninstall
EOF
}

cleanup() {
    if [ -n "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

stop_app_at() {
    local app="$1"
    local executable="$app/Contents/MacOS/mouse-keeper-bar"
    if pgrep -f "$executable" >/dev/null 2>&1; then
        pkill -f "$executable" >/dev/null 2>&1 || true
        for _ in $(seq 1 20); do
            if ! pgrep -f "$executable" >/dev/null 2>&1; then
                return 0
            fi
            sleep 0.1
        done
        pkill -9 -f "$executable" >/dev/null 2>&1 || true
    fi
}

remove_app_at() {
    local app="$1"
    [ -n "$app" ] || return 0
    stop_app_at "$app"
    if [ -e "$app" ]; then
        rm -rf "$app"
        echo "removed $app"
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --uninstall) UNINSTALL=1 ;;
        --no-app) APP_ENABLED=0 ;;
        --launch-app) LAUNCH_APP=1 ;;
        --no-permission) NO_PERMISSION=1 ;;
        --start) START=1 ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "error: mouse-keeper only supports macOS" >&2
    exit 1
fi

# Keep all recorded paths absolute even with a relative PREFIX or APP_DIR.
case "$PREFIX" in
    /*) ;;
    *) PREFIX="$PWD/$PREFIX" ;;
esac
BIN_DIR="$PREFIX/bin"
INSTALLED="$BIN_DIR/$BINARY"

case "$APP_DIR" in
    /*) ;;
    *) APP_DIR="$PWD/$APP_DIR" ;;
esac
APP_BUNDLE="$APP_DIR/Mouse Keeper.app"
LEGACY_APP_BUNDLE="$APP_DIR/mouse-keeper.app"

if [ "$UNINSTALL" -eq 1 ]; then
    candidates=()
    if [ -f "$MANIFEST" ]; then
        recorded="$(head -n 1 "$MANIFEST" | tr -d '\r')"
        if [ -n "$recorded" ]; then
            candidates+=("$recorded")
        fi
    fi
    if [ "${#candidates[@]}" -eq 0 ] || [ "${candidates[0]}" != "$INSTALLED" ]; then
        candidates+=("$INSTALLED")
    fi

    # Prefer the binary's own uninstall command: it stops the daemon, removes
    # the binary and the state directory, and reports what it did.
    for candidate in "${candidates[@]}"; do
        [ -x "$candidate" ] || continue

        set +e
        "$candidate" uninstall --yes
        code=$?
        set -e

        if [ "$code" -eq 0 ]; then
            exit 0
        fi
        if [ "$code" -ne 2 ]; then
            echo "error: uninstall failed with exit code $code" >&2
            exit "$code"
        fi
        # Exit 2 means an older binary without the uninstall command.
        echo "warning: $candidate has no uninstall command; falling back" >&2
    done

    # Fallback for installations made by an older version.
    for candidate in "${candidates[@]}"; do
        if [ -x "$candidate" ]; then
            "$candidate" stop >/dev/null 2>&1 || true
        fi
    done

    recorded_app=""
    if [ -f "$APP_MANIFEST" ]; then
        recorded_app="$(head -n 1 "$APP_MANIFEST" | tr -d '\r')"
    fi
    remove_app_at "$APP_BUNDLE"
    if [ -n "$recorded_app" ] && [ "$recorded_app" != "$APP_BUNDLE" ]; then
        remove_app_at "$recorded_app"
    fi
    if [ "$LEGACY_APP_BUNDLE" != "$APP_BUNDLE" ]; then
        remove_app_at "$LEGACY_APP_BUNDLE"
    fi
    rm -f "$APP_MANIFEST"

    rm -f "$INSTALLED"
    rm -rf "$STATE_DIR"
    echo "removed $INSTALLED (if present)"
    echo "removed $STATE_DIR (if present)"
    echo "mouse-keeper uninstalled"
    exit 0
fi

command -v swift >/dev/null 2>&1 || {
    echo "error: Swift toolchain not found; install Xcode Command Line Tools first" >&2
    exit 1
}

echo "==> building"
(cd "$ROOT" && swift build -c release)

was_running=0
old_idle=""
old_distance=""
old_quiet_start=""
old_quiet_end=""
if [ -x "$INSTALLED" ] && old_status="$("$INSTALLED" status --json 2>/dev/null)"; then
    was_running=1
    old_idle="$(printf '%s\n' "$old_status" | sed -n 's/.*"idleThreshold" : \([0-9.]*\).*/\1/p' | head -n 1)"
    old_distance="$(printf '%s\n' "$old_status" | sed -n 's/.*"distance" : \([0-9.]*\).*/\1/p' | head -n 1)"
    old_quiet_start="$(printf '%s\n' "$old_status" | sed -n 's/.*"start" : "\([0-9][0-9]:[0-9][0-9]\)".*/\1/p' | head -n 1)"
    old_quiet_end="$(printf '%s\n' "$old_status" | sed -n 's/.*"end" : "\([0-9][0-9]:[0-9][0-9]\)".*/\1/p' | head -n 1)"
fi

echo "==> installing to $INSTALLED"
mkdir -p "$BIN_DIR"
if [ -x "$INSTALLED" ]; then
    "$INSTALLED" stop >/dev/null 2>&1 || true
fi
install -m 755 "$ROOT/.build/release/$BINARY" "$INSTALLED"

# Record where we installed it so `mouse-keeper uninstall` can find the binary
# even when it is invoked from a development build.
mkdir -p "$STATE_DIR"
printf '%s\n' "$INSTALLED" >"$MANIFEST"

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        echo "warning: $BIN_DIR is not in PATH; add it to use 'mouse-keeper' directly"
        ;;
esac

if [ "$NO_PERMISSION" -eq 1 ]; then
    echo "==> skipped Accessibility permission request (--no-permission)"
    echo "    run 'mouse-keeper permission' later to enable idle-timer reset"
else
    echo "==> requesting Accessibility permission"
    "$INSTALLED" permission || true
fi

if [ "$APP_ENABLED" -eq 1 ]; then
    TMP_DIR="$(mktemp -d)"
    "$ROOT/scripts/build-app.sh" --cli "$INSTALLED" --output "$TMP_DIR"

    recorded_app=""
    if [ -f "$APP_MANIFEST" ]; then
        recorded_app="$(head -n 1 "$APP_MANIFEST" | tr -d '\r')"
    fi

    was_app_running=0
    for candidate in \
        "$APP_BUNDLE" \
        "$LEGACY_APP_BUNDLE" \
        ${recorded_app:+"$recorded_app"}
    do
        [ -n "$candidate" ] || continue
        if pgrep -f "$candidate/Contents/MacOS/mouse-keeper-bar" \
            >/dev/null 2>&1
        then
            was_app_running=1
        fi
        stop_app_at "$candidate"
    done

    mkdir -p "$APP_DIR"
    rm -rf "$APP_BUNDLE" "$LEGACY_APP_BUNDLE"
    if [ -n "$recorded_app" ] \
        && [ "$recorded_app" != "$APP_BUNDLE" ] \
        && [ "$recorded_app" != "$LEGACY_APP_BUNDLE" ]
    then
        rm -rf "$recorded_app"
    fi
    ditto "$TMP_DIR/Mouse Keeper.app" "$APP_BUNDLE"
    printf '%s\n' "$APP_BUNDLE" >"$APP_MANIFEST"
    echo "==> installed menu bar app to $APP_BUNDLE"

    if [ "$LAUNCH_APP" -eq 1 ] || [ "$was_app_running" -eq 1 ]; then
        open "$APP_BUNDLE"
    fi
fi

if [ "$START" -eq 1 ] || [ "$was_running" -eq 1 ]; then
    echo "==> starting daemon"
    start_args=()
    if [ -n "$old_idle" ]; then
        start_args+=(--idle "$old_idle")
    fi
    if [ -n "$old_distance" ]; then
        start_args+=(--distance "$old_distance")
    fi
    if [ -n "$old_quiet_start" ] && [ -n "$old_quiet_end" ]; then
        start_args+=(--quiet "$old_quiet_start-$old_quiet_end")
    fi
    "$INSTALLED" start "${start_args[@]}"
else
    echo ""
    echo "installed:"
    echo "  command: $INSTALLED"
    if [ "$APP_ENABLED" -eq 1 ]; then
        echo "  app:     $APP_BUNDLE"
    fi
    echo ""
    echo "next:"
    if [ "$APP_ENABLED" -eq 1 ]; then
        echo "  open \"$APP_BUNDLE\"    # menu bar app"
    fi
    echo "  mouse-keeper start      # default: 3m idle, 1pt nudge"
    echo "  mouse-keeper status"
    echo "  mouse-keeper uninstall  # stop and remove everything"
fi
