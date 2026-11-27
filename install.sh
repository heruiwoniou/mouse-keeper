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

UNINSTALL=0
NO_PERMISSION=0
START=0

usage() {
    cat <<EOF
Usage: ./install.sh [options]

Build mouse-keeper and install it to \$PREFIX/bin (default: ~/.local/bin),
then request macOS Accessibility permission.

Options:
  --uninstall       Stop the daemon and remove the installed binary and state
  --no-permission   Do not request Accessibility permission
  --start           Start the daemon after installing
  -h, --help        Show this help

Environment:
  PREFIX            Install prefix (default: \$HOME/.local)

Examples:
  ./install.sh
  PREFIX=/usr/local ./install.sh
  ./install.sh --uninstall
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --uninstall) UNINSTALL=1 ;;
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

# Keep the manifest and uninstall paths absolute even with a relative PREFIX.
case "$PREFIX" in
    /*) ;;
    *) PREFIX="$PWD/$PREFIX" ;;
esac
BIN_DIR="$PREFIX/bin"
INSTALLED="$BIN_DIR/$BINARY"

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
if [ -x "$INSTALLED" ] && old_status="$("$INSTALLED" status --json 2>/dev/null)"; then
    was_running=1
    old_idle="$(printf '%s\n' "$old_status" | sed -n 's/.*"idleThreshold" : \([0-9.]*\).*/\1/p')"
    old_distance="$(printf '%s\n' "$old_status" | sed -n 's/.*"distance" : \([0-9.]*\).*/\1/p')"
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

if [ "$START" -eq 1 ] || [ "$was_running" -eq 1 ]; then
    echo "==> starting daemon"
    start_args=()
    if [ -n "$old_idle" ]; then
        start_args+=(--idle "$old_idle")
    fi
    if [ -n "$old_distance" ]; then
        start_args+=(--distance "$old_distance")
    fi
    "$INSTALLED" start "${start_args[@]}"
else
    echo ""
    echo "installed. next:"
    echo "  mouse-keeper start      # default: 3m idle, 1pt nudge"
    echo "  mouse-keeper status"
    echo "  mouse-keeper uninstall  # stop and remove everything"
fi
