#!/usr/bin/env bash
# Generate a signed Sparkle appcast for a built DMG.
#
# The private EdDSA key is read from SPARKLE_PRIVATE_KEY (CI secret) or from
# SPARKLE_PRIVATE_KEY_FILE (local use). Never pass the key on the command line.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-}"
OUT="${2:-$ROOT/dist/appcast.xml}"
GENERATE_APPCAST="${SPARKLE_BIN:+$SPARKLE_BIN/}generate_appcast"

usage() {
    cat <<'EOF'
usage: scripts/make-appcast.sh <version> [output-path]

Requires SPARKLE_BIN (directory containing generate_appcast) or
generate_appcast on PATH, and either SPARKLE_PRIVATE_KEY or
SPARKLE_PRIVATE_KEY_FILE. The DMG must already exist at
dist/mouse-keeper-<version>.dmg.
EOF
}

if [ -z "$VERSION" ] ||
    [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
then
    usage >&2
    exit 2
fi

DMG="$ROOT/dist/mouse-keeper-$VERSION.dmg"
[ -f "$DMG" ] || {
    echo "error: missing DMG: $DMG" >&2
    exit 1
}
command -v "$GENERATE_APPCAST" >/dev/null 2>&1 || {
    echo "error: generate_appcast not found: $GENERATE_APPCAST" >&2
    echo "       set SPARKLE_BIN to the Sparkle tools directory." >&2
    exit 1
}

if [ -z "${SPARKLE_PRIVATE_KEY_FILE:-}" ] && [ -z "${SPARKLE_PRIVATE_KEY:-}" ]; then
    echo "error: set SPARKLE_PRIVATE_KEY or SPARKLE_PRIVATE_KEY_FILE" >&2
    exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mouse-keeper-appcast.XXXXXX")"
cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

cp "$DMG" "$WORK/"
mkdir -p "$(dirname "$OUT")"

COMMON_ARGS=(
    --download-url-prefix "https://github.com/heruiwoniou/mouse-keeper/releases/download/$VERSION/"
    --full-release-notes-url "https://github.com/heruiwoniou/mouse-keeper/releases/tag/$VERSION"
    -o "$OUT"
    "$WORK"
)

echo "==> generating signed appcast"
if [ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]; then
    "$GENERATE_APPCAST" \
        --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" \
        "${COMMON_ARGS[@]}"
else
    printf '%s' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST" \
        --ed-key-file - \
        "${COMMON_ARGS[@]}"
fi

[ -s "$OUT" ] || {
    echo "error: appcast was not created: $OUT" >&2
    exit 1
}
grep -q "<sparkle:version>" "$OUT" || {
    echo "error: appcast has no sparkle:version" >&2
    exit 1
}
grep -q "sparkle:edSignature=" "$OUT" || {
    echo "error: appcast enclosure is not EdDSA signed" >&2
    exit 1
}
grep -q "releases/download/$VERSION/mouse-keeper-$VERSION.dmg" "$OUT" || {
    echo "error: appcast has the wrong DMG URL" >&2
    exit 1
}
if command -v xmllint >/dev/null 2>&1; then
    xmllint --noout "$OUT"
fi

echo "appcast: $OUT"
