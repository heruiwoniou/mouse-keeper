#!/usr/bin/env bash
# Build arm64 and x86_64 slices and combine them into universal binaries.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/universal"

mkdir -p "$OUT"
rm -f \
    "$OUT/mouse-keeper-arm64" \
    "$OUT/mouse-keeper-x86_64" \
    "$OUT/mouse-keeper-bar-arm64" \
    "$OUT/mouse-keeper-bar-x86_64"

for arch in arm64 x86_64; do
    echo "==> building $arch"
    swift build -c release --arch "$arch" --product mouse-keeper
    swift build -c release --arch "$arch" --product mouse-keeper-bar

    # SwiftPM reuses one output directory across --arch builds, so copy each
    # slice before starting the next architecture.
    bin_path="$(swift build -c release --arch "$arch" --show-bin-path)"
    cp "$bin_path/mouse-keeper" "$OUT/mouse-keeper-$arch"
    cp "$bin_path/mouse-keeper-bar" "$OUT/mouse-keeper-bar-$arch"
done

echo "==> combining slices"
lipo -create \
    "$OUT/mouse-keeper-arm64" \
    "$OUT/mouse-keeper-x86_64" \
    -output "$OUT/mouse-keeper"
lipo -create \
    "$OUT/mouse-keeper-bar-arm64" \
    "$OUT/mouse-keeper-bar-x86_64" \
    -output "$OUT/mouse-keeper-bar"

rm -f \
    "$OUT/mouse-keeper-arm64" \
    "$OUT/mouse-keeper-x86_64" \
    "$OUT/mouse-keeper-bar-arm64" \
    "$OUT/mouse-keeper-bar-x86_64"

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
