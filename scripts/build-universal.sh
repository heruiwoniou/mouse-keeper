#!/usr/bin/env bash
# Build arm64 and x86_64 slices and combine them into universal binaries.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/universal"

mkdir -p "$OUT"

for arch in arm64 x86_64; do
    echo "==> building $arch"
    swift build -c release --arch "$arch" --product mouse-keeper
    swift build -c release --arch "$arch" --product mouse-keeper-bar
done

echo "==> combining slices"
lipo -create \
    "$ROOT/.build/arm64-apple-macosx/release/mouse-keeper" \
    "$ROOT/.build/x86_64-apple-macosx/release/mouse-keeper" \
    -output "$OUT/mouse-keeper"
lipo -create \
    "$ROOT/.build/arm64-apple-macosx/release/mouse-keeper-bar" \
    "$ROOT/.build/x86_64-apple-macosx/release/mouse-keeper-bar" \
    -output "$OUT/mouse-keeper-bar"

chmod +x "$OUT/mouse-keeper" "$OUT/mouse-keeper-bar"

for binary in "$OUT/mouse-keeper" "$OUT/mouse-keeper-bar"; do
    info="$(lipo -info "$binary")"
    case "$info" in
        *arm64*) ;;
        *)
            echo "error: $binary is missing arm64: $info" >&2
            exit 1
            ;;
    esac
    case "$info" in
        *x86_64*) ;;
        *)
            echo "error: $binary is missing x86_64: $info" >&2
            exit 1
            ;;
    esac
    echo "$info"
done
