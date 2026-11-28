#!/usr/bin/env bash
# Prepare a release, run the full local suite, bump versions, build the DMG,
# commit, and create an annotated tag. Pushing is explicit.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_FILE="$ROOT/Sources/MouseKeeperCLI/CLI.swift"
PLIST="$ROOT/Resources/Info.plist"
PUSH=0

usage() {
    cat <<'EOF'
usage: scripts/release.sh <version> [--push]

Prepares and tags a release. The working tree must be clean and
docs/releases/<version>.md must already exist and be committed.

Steps:
  1. validate the version and release note
  2. run the full local test suite (make test)
  3. update CLI.version, CFBundleShortVersionString, CFBundleVersion
  4. build the universal DMG
  5. commit "Release <version>" and create annotated tag <version>

Without --push, prints the two exact push commands. With --push, pushes the
current branch and only the new tag. Older tags are never pushed implicitly.
EOF
}

fail() {
    echo "error: $*" >&2
    exit 1
}

while [ $# -gt 0 ]; do
    case "$1" in
        --push)
            PUSH=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            fail "unknown option: $1"
            ;;
        *)
            [ -z "${VERSION:-}" ] || fail "only one version may be given"
            VERSION="$1"
            ;;
    esac
    shift
done

[ -n "${VERSION:-}" ] || {
    usage >&2
    exit 2
}
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
    fail "version must be X.Y.Z, got: $VERSION"
}

cd "$ROOT"

if ! git diff --quiet || ! git diff --cached --quiet; then
    fail "working tree has uncommitted changes; commit them first"
fi
if [ -n "$(git ls-files --others --exclude-standard)" ]; then
    fail "working tree has untracked files; commit them first"
fi
if git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null; then
    fail "tag $VERSION already exists"
fi

NOTES="docs/releases/$VERSION.md"
[ -s "$NOTES" ] || {
    fail "missing release notes: $NOTES (copy docs/releases/TEMPLATE.md)"
}

echo "==> running full local test suite"
make test

echo "==> bumping version"
BUILD_NUMBER="$(
    /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST"
)"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || {
    fail "CFBundleVersion is not an integer: $BUILD_NUMBER"
}
NEXT_BUILD="$((BUILD_NUMBER + 1))"

restore_versions() {
    git checkout -- "$CLI_FILE" "$PLIST"
}
trap restore_versions ERR

/usr/bin/sed -i '' -E \
    "s/(static let version = \")[^\"]*(\")/\\1$VERSION\\2/" \
    "$CLI_FILE"
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleShortVersionString $VERSION" \
    "$PLIST"
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleVersion $NEXT_BUILD" \
    "$PLIST"

tests/version.sh

echo "==> building universal DMG"
make dmg
DMG="$ROOT/dist/mouse-keeper-$VERSION.dmg"
[ -f "$DMG" ] || fail "DMG was not created: $DMG"

trap - ERR
git add "$CLI_FILE" "$PLIST"
git commit -m "Release $VERSION"
git tag -a "$VERSION" -m "Mouse Keeper $VERSION"

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
echo ""
echo "Created commit and tag for Mouse Keeper $VERSION."
echo "DMG: $DMG"
if [ "$PUSH" -eq 1 ]; then
    git push origin "$BRANCH"
    git push origin "$VERSION"
else
    echo "Push with:"
    echo "  git push origin $BRANCH"
    echo "  git push origin $VERSION"
fi
