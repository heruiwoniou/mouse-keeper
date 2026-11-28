#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Mouse Keeper"
OUT_DIR="$ROOT/dist"
CLI_PATH=""
EMBED_CLI=0
UNIVERSAL=0

usage() {
    cat <<'EOF'
usage: build-app.sh [--cli <path>] [--embed-cli] [--universal] [--output <dir>]

Builds the menu bar app, generates the app icon, and assembles an ad-hoc
signed app bundle.

By default --cli is symlinked into the bundle so the UI uses the same installed
command as the terminal. Pass --embed-cli to copy a real CLI binary into the
bundle instead, making the app self-contained (used by the DMG installer).
Pass --universal to build arm64 + x86_64 slices for both products.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --cli)
            [ $# -ge 2 ] || { echo "error: --cli requires a path" >&2; exit 2; }
            CLI_PATH="$2"
            shift
            ;;
        --embed-cli)
            EMBED_CLI=1
            ;;
        --universal)
            UNIVERSAL=1
            ;;
        --output)
            [ $# -ge 2 ] || { echo "error: --output requires a directory" >&2; exit 2; }
            OUT_DIR="$2"
            shift
            ;;
        -h|--help)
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

if [ "$UNIVERSAL" -eq 1 ]; then
    "$ROOT/scripts/build-universal.sh"
    BAR_PATH="$ROOT/build/universal/mouse-keeper-bar"
    CLI_PATH="${CLI_PATH:-$ROOT/build/universal/mouse-keeper}"
else
    echo "==> building menu bar app"
    if ! (cd "$ROOT" && swift build -c release --product mouse-keeper-bar); then
        echo "error: failed to build mouse-keeper-bar" >&2
        exit 1
    fi
    BAR_PATH="$ROOT/.build/release/mouse-keeper-bar"
    CLI_PATH="${CLI_PATH:-$ROOT/.build/release/mouse-keeper}"
fi

if [ ! -x "$CLI_PATH" ]; then
    echo "error: mouse-keeper CLI not found or not executable: $CLI_PATH" >&2
    echo "       run 'make build' or 'swift build -c release' first." >&2
    exit 1
fi
if [ ! -x "$BAR_PATH" ]; then
    echo "error: mouse-keeper-bar not found or not executable: $BAR_PATH" >&2
    exit 1
fi
CLI_PATH="$(cd "$(dirname "$CLI_PATH")" && pwd)/$(basename "$CLI_PATH")"

echo "==> generating app icon"
"$ROOT/scripts/make-icon.sh" "$ROOT/build/AppIcon.icns" >/dev/null

APP="$OUT_DIR/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BAR_PATH" "$APP/Contents/MacOS/"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Standard .lproj folders let Bundle.main resolve NSLocalizedString without
# adding a SwiftPM resource bundle to the menu bar target.
for lproj in "$ROOT/Resources"/*.lproj; do
    [ -d "$lproj" ] || continue
    cp -R "$lproj" "$APP/Contents/Resources/"
done

# Sparkle is linked dynamically. The framework ships inside the app bundle and
# the executable finds it through this rpath; no system-wide install is needed.
# SwiftPM extracts the binary artifact under .build/artifacts; the products
# directory used by some toolchain versions is kept as a fallback.
SPARKLE_FRAMEWORK="$(
    find "$ROOT/.build/artifacts" -name Sparkle.framework -type d \
        2>/dev/null | head -n 1 || true
)"
if [ -z "$SPARKLE_FRAMEWORK" ] ||
    [ ! -d "$SPARKLE_FRAMEWORK" ]
then
    SPARKLE_FRAMEWORK="$ROOT/.build/out/Products/Release/Sparkle.framework"
fi
[ -d "$SPARKLE_FRAMEWORK" ] || {
    echo "error: Sparkle.framework not found under $ROOT/.build" >&2
    echo "       run swift build -c release first." >&2
    exit 1
}
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/mouse-keeper-bar" \
    | grep -q "@executable_path/../Frameworks"
then
    install_name_tool -add_rpath "@executable_path/../Frameworks" \
        "$APP/Contents/MacOS/mouse-keeper-bar"
fi

if [ "$EMBED_CLI" -eq 1 ]; then
    # A real copy makes the app self-contained: the DMG can be installed by
    # dragging it to Applications without a separate CLI installation.
    install -m 755 "$CLI_PATH" "$APP/Contents/Resources/mouse-keeper"
    codesign --force --sign - "$APP/Contents/Resources/mouse-keeper" \
        >/dev/null 2>&1 \
        || codesign --force --sign - "$APP/Contents/Resources/mouse-keeper"
else
    # A symlink, not a copy: one CLI installation is the single source of truth.
    ln -sfn "$CLI_PATH" "$APP/Contents/Resources/mouse-keeper"
fi

# Ad-hoc signing is enough for a locally built, non-sandboxed menu bar app.
codesign --force --sign - "$APP" >/dev/null 2>&1 \
    || codesign --force --sign - "$APP"

echo "$APP"
