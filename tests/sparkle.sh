#!/usr/bin/env bash
# Verifies the Sparkle update configuration that does not need network access.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$ROOT/Resources/Info.plist"
FEED="https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml"

feed="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$PLIST")"
[ "$feed" = "$FEED" ] || {
    echo "FAIL - SUFeedURL is $feed" >&2
    exit 1
}

key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$PLIST")"
[ "${#key}" -eq 44 ] || {
    echo "FAIL - SUPublicEDKey is not a base64 EdDSA public key" >&2
    exit 1
}

[ "$(/usr/libexec/PlistBuddy -c 'Print :SUEnableAutomaticChecks' "$PLIST")" = "true" ] || {
    echo "FAIL - automatic checks are disabled" >&2
    exit 1
}
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUScheduledCheckInterval' "$PLIST")" = "86400" ] || {
    echo "FAIL - check interval is not one day" >&2
    exit 1
}
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUAllowsAutomaticUpdates' "$PLIST")" = "true" ] || {
    echo "FAIL - automatic updates are disabled" >&2
    exit 1
}

[ -x "$ROOT/scripts/make-appcast.sh" ] || {
    echo "FAIL - scripts/make-appcast.sh is not executable" >&2
    exit 1
}
bash -n "$ROOT/scripts/make-appcast.sh"

echo "sparkle tests passed"
