#!/usr/bin/env bash
# Prepare a release branch and pull request, or tag a merged release.
# Releases go through release/<version>; master is never pushed directly.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_PATH="Sources/MouseKeeperCLI/CLI.swift"
PLIST_PATH="Resources/Info.plist"
CLI_FILE="$ROOT/$CLI_PATH"
PLIST="$ROOT/$PLIST_PATH"
PUSH=0
TAG=0
PREPARE_COMMIT_CREATED=0
PREPARE_SUCCESS=0

usage() {
    cat <<'EOF'
usage: scripts/release.sh <version> [--push] [--tag]

Two-phase release flow:
  scripts/release.sh X.Y.Z               prepare release/X.Y.Z locally
  scripts/release.sh X.Y.Z --push        prepare, push the branch, open a PR
  scripts/release.sh X.Y.Z --tag         tag the merged master commit locally
  scripts/release.sh X.Y.Z --tag --push  tag and push the tag

Prepare:
  1. validate the version and release note
  2. create release/<version> from origin/master
  3. update CLI.version, CFBundleShortVersionString, CFBundleVersion
  4. run tests/version.sh, make test, and make dmg
  5. commit "Release <version>"
  6. with --push, push the branch and open a PR to master

Only docs/releases/<version>.md may be dirty before prepare. The release
note is committed with the version bump. Merge the PR with squash or rebase,
then run --tag. The tag phase never pushes master; it only creates and pushes
the version tag. Older tags are never pushed implicitly.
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
        --tag)
            TAG=1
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
NOTES="docs/releases/$VERSION.md"
BRANCH="release/$VERSION"

cli_version_at() {
    git show "$1:$CLI_PATH" | sed -n 's/.*static let version = "\([^"]*\)".*/\1/p'
}

version_gt() {
    awk -F. -v a="$1" -v b="$2" 'BEGIN {
        split(a, x, ".")
        split(b, y, ".")
        for (i = 1; i <= 3; i++) {
            if (x[i] + 0 > y[i] + 0) exit 0
            if (x[i] + 0 < y[i] + 0) exit 1
        }
        exit 1
    }'
}

local_tag_exists() {
    git rev-parse -q --verify "refs/tags/$1" >/dev/null
}

remote_tag_exists() {
    git ls-remote --exit-code --tags origin "refs/tags/$1" >/dev/null 2>&1
}

remote_branch_exists() {
    git ls-remote --exit-code --heads origin "$1" >/dev/null 2>&1
}

ensure_clean_except_note() {
    local note="$1" line
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        [ "${line:3}" = "$note" ] ||
            fail "uncommitted changes outside $note: ${line:3}"
    done <<< "$(git status --porcelain=v1 --untracked-files=all)"
}

require_clean_tree() {
    [ -z "$(git status --porcelain=v1 --untracked-files=all)" ] ||
        fail "working tree has uncommitted changes; commit or stash them first"
}

prepare_release() {
    [ "$(git rev-parse --abbrev-ref HEAD)" = "master" ] ||
        fail "run the prepare phase from master"
    git remote get-url origin >/dev/null 2>&1 ||
        fail "missing git remote: origin"

    if [ "$PUSH" -eq 1 ]; then
        command -v gh >/dev/null 2>&1 ||
            fail "gh is required for --push; install GitHub CLI or push the branch manually"
        gh auth status >/dev/null 2>&1 ||
            fail "gh is not authenticated; run gh auth login"
    fi

    [ -s "$NOTES" ] ||
        fail "missing release notes: $NOTES (copy docs/releases/TEMPLATE.md)"
    if git check-ignore -q "$NOTES"; then
        fail "release note is ignored by git: $NOTES"
    fi

    echo "==> fetching origin/master"
    git fetch --no-tags origin master

    if local_tag_exists "$VERSION"; then
        fail "tag $VERSION already exists locally"
    fi
    if remote_tag_exists "$VERSION"; then
        fail "tag $VERSION already exists on origin"
    fi
    if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
        fail "branch $BRANCH already exists locally"
    fi
    if remote_branch_exists "$BRANCH"; then
        fail "branch $BRANCH already exists on origin"
    fi
    if ! git merge-base --is-ancestor master origin/master; then
        fail "local master has commits not on origin/master; push or reset them first"
    fi

    local current
    current="$(cli_version_at origin/master)"
    [ -n "$current" ] || fail "could not read CLI.version from origin/master"
    if [ "$current" = "$VERSION" ]; then
        fail "origin/master is already at $VERSION; run: scripts/release.sh $VERSION --tag"
    fi
    if version_gt "$current" "$VERSION"; then
        fail "requested version $VERSION is older than origin/master ($current)"
    fi

    ensure_clean_except_note "$NOTES"

    echo "==> creating $BRANCH from origin/master"
    git switch --no-track -c "$BRANCH" origin/master

    local dmg build_number next_build

    cleanup_prepare() {
        local rc=$?
        trap - EXIT ERR
        if [ "$PREPARE_SUCCESS" -eq 1 ]; then
            exit 0
        fi

        echo "error: release preparation failed; restoring version files" >&2
        git checkout HEAD -- "$CLI_PATH" "$PLIST_PATH" 2>/dev/null || true
        git reset -q HEAD -- "$NOTES" 2>/dev/null || true

        if [ "$PREPARE_COMMIT_CREATED" -eq 0 ]; then
            git switch master >/dev/null 2>&1 || true
            git branch -D "$BRANCH" >/dev/null 2>&1 || true
            echo "Kept the release note at $NOTES for the next attempt." >&2
        else
            echo "The release commit is still on $BRANCH." >&2
            echo "Fix the failure, then push: git push -u origin $BRANCH" >&2
        fi

        exit "$rc"
    }
    trap cleanup_prepare EXIT

    echo "==> bumping version"
    build_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
    [[ "$build_number" =~ ^[0-9]+$ ]] ||
        fail "CFBundleVersion is not an integer: $build_number"
    next_build="$((build_number + 1))"

    /usr/bin/sed -i '' -E \
        "s/(static let version = \")[^\"]*(\")/\\1$VERSION\\2/" \
        "$CLI_FILE"
    /usr/libexec/PlistBuddy \
        -c "Set :CFBundleShortVersionString $VERSION" \
        "$PLIST"
    /usr/libexec/PlistBuddy \
        -c "Set :CFBundleVersion $next_build" \
        "$PLIST"

    tests/version.sh

    echo "==> running full local test suite"
    make test

    echo "==> building universal DMG"
    make dmg
    dmg="$ROOT/dist/mouse-keeper-$VERSION.dmg"
    [ -f "$dmg" ] || fail "DMG was not created: $dmg"

    git add "$NOTES" "$CLI_PATH" "$PLIST_PATH"
    git commit -m "Release $VERSION"
    PREPARE_COMMIT_CREATED=1

    echo ""
    echo "Created $BRANCH with commit Release $VERSION."
    echo "DMG: $dmg"

    if [ "$PUSH" -eq 1 ]; then
        echo "==> pushing $BRANCH"
        git push -u origin "$BRANCH"

        local pr_url
        pr_url="$(gh pr list --head "$BRANCH" --state open --json url --jq '.[0].url // empty')"
        if [ -n "$pr_url" ]; then
            echo "PR: $pr_url"
        else
            echo "==> opening pull request"
            gh pr create \
                --base master \
                --head "$BRANCH" \
                --title "Release $VERSION" \
                --body-file "$NOTES"
        fi
    else
        echo "Push and open a PR with:"
        echo "  git push -u origin $BRANCH"
        echo "  gh pr create --base master --head $BRANCH --title \"Release $VERSION\" --body-file $NOTES"
    fi

    echo ""
    echo "After the test check passes, merge the PR with squash or rebase and delete the branch."
    echo "Then run: scripts/release.sh $VERSION --tag --push"

    PREPARE_SUCCESS=1
}

tag_release() {
    require_clean_tree
    git remote get-url origin >/dev/null 2>&1 ||
        fail "missing git remote: origin"

    echo "==> fetching origin/master"
    git fetch --no-tags origin master

    if local_tag_exists "$VERSION"; then
        fail "tag $VERSION already exists locally"
    fi
    if remote_tag_exists "$VERSION"; then
        fail "tag $VERSION already exists on origin"
    fi

    git switch master
    if ! git merge --ff-only origin/master; then
        fail "local master has diverged from origin/master; reset or rebase before tagging"
    fi
    if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/master)" ]; then
        fail "local master is ahead of origin/master; reset or rebase before tagging"
    fi

    tests/version.sh

    local cli_version plist_version
    cli_version="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$CLI_FILE")"
    plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
    [ "$cli_version" = "$VERSION" ] ||
        fail "CLI.version is $cli_version on master, expected $VERSION"
    [ "$plist_version" = "$VERSION" ] ||
        fail "CFBundleShortVersionString is $plist_version on master, expected $VERSION"

    git cat-file -e "HEAD:$NOTES" 2>/dev/null ||
        fail "missing release note on master: $NOTES"
    [ -s "$NOTES" ] || fail "release note is empty: $NOTES"

    git tag -a "$VERSION" -m "Mouse Keeper $VERSION"
    echo "Created annotated tag $VERSION on $(git rev-parse --short HEAD)."

    if [ "$PUSH" -eq 1 ]; then
        if ! git push origin "$VERSION"; then
            echo "error: tag push failed. Retry: git push origin $VERSION" >&2
            exit 1
        fi
        echo "Pushed tag $VERSION. The release workflow will build and publish the DMG."
    else
        echo "Push with:"
        echo "  git push origin $VERSION"
    fi
}

if [ "$TAG" -eq 1 ]; then
    tag_release
else
    prepare_release
fi
