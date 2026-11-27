#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build/AppIcon.icns}"
PREVIEW="$(dirname "$OUT")/AppIcon-1024.png"

mkdir -p "$(dirname "$OUT")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swiftc -O "$ROOT/scripts/make-icon.swift" -o "$TMP/make-icon"
"$TMP/make-icon" "$TMP/AppIcon.iconset" "$PREVIEW" >/dev/null
iconutil -c icns "$TMP/AppIcon.iconset" -o "$OUT"
echo "$OUT"
