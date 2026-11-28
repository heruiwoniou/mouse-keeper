#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_VERSION="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$ROOT/Sources/MouseKeeperCLI/CLI.swift")"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"

if [ -z "$CLI_VERSION" ]; then
    echo "error: could not read CLI.version" >&2
    exit 1
fi
if [ "$CLI_VERSION" != "$PLIST_VERSION" ]; then
    echo "error: version mismatch: CLI=$CLI_VERSION Info.plist=$PLIST_VERSION" >&2
    exit 1
fi

if [ "${GITHUB_REF_TYPE:-}" = "tag" ] && [ -n "${GITHUB_REF_NAME:-}" ]; then
    if [ "$GITHUB_REF_NAME" != "$CLI_VERSION" ]; then
        echo "error: tag mismatch: tag=$GITHUB_REF_NAME version=$CLI_VERSION" >&2
        exit 1
    fi
    echo "ok   - tag and version agree ($CLI_VERSION)"
else
    echo "ok   - version consistency ($CLI_VERSION)"
fi
