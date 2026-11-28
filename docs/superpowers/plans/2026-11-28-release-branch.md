# Release Branch Workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every release go through a short-lived `release/X.Y.Z` branch and a pull request, then tag the merged `master` commit.

**Architecture:** Rewrite `scripts/release.sh` as a two-phase tool: `prepare` creates the release branch and PR, `--tag` tags the merged `master` commit. Add an ancestry check to the release workflow and update the bilingual release docs. No permanent release branch is introduced.

**Tech Stack:** Bash 3.2-compatible shell, git, GitHub CLI (`gh`), GitHub Actions, SwiftPM/Make (existing).

**Spec:** `docs/superpowers/specs/2026-11-28-release-branch-design.md`

## Global Constraints

- `master` is protected and requires the `test` status check; no bypass actors.
- Release tags use `X.Y.Z` without a leading `v`.
- The `release tags` ruleset protects `refs/tags/[0-9]*.[0-9]*.[0-9]*`; tags cannot be deleted or force-pushed.
- Never push directly to `master`; the release PR is the only path.
- The release tag must point at a commit on `master`.
- English and Chinese documentation must stay in sync.
- Do not commit or push unless the user asks; leave changes in the working tree.
- No new runtime dependencies. The script must work with macOS `/bin/bash` 3.2.
- `gh` is required only for `--push` in the prepare phase; the tag phase uses plain `git`.

## Review Focus

- A release note is the only allowed dirty path during prepare. Any other modified or untracked file must abort before a branch is created.
- An existing local or remote `release/X.Y.Z` branch must abort, never overwrite or reuse it.
- `--tag` before the release PR is merged must abort because `master` still has the old version or no release note.
- A tag that is not an ancestor of `master` must fail the release workflow.
- `--push` without `gh` authentication must fail before pushing the release branch.

---

### Task 1: Rewrite `scripts/release.sh` as a two-phase release tool

**Files:**
- Modify: `scripts/release.sh` (full rewrite)
- Test: temporary clone created during the verification steps

**Interfaces:**
- Consumes: `CLI.version` in `Sources/MouseKeeperCLI/CLI.swift`, `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, `docs/releases/<version>.md`.
- Produces:
  - `./scripts/release.sh <version>` — prepare locally.
  - `./scripts/release.sh <version> --push` — prepare, push `release/<version>`, open a PR.
  - `./scripts/release.sh <version> --tag` — tag the merged `master` commit locally.
  - `./scripts/release.sh <version> --tag --push` — tag and push the tag.
  - Branch name: `release/<version>`.
  - Commit subject: `Release <version>`.
  - Tag message: `Mouse Keeper <version>`.

- [ ] **Step 1: Replace the script header, usage text, and option parsing**

Keep `set -euo pipefail`. Replace the old one-phase usage with the four commands above. Add `TAG=0`; parse `--tag` alongside `--push` and `--help`. Reject unknown options and more than one version argument.

The usage text must state that prepare allows only the release-note file to be dirty, and that `--tag` is run after the release PR merges.

- [ ] **Step 2: Add shared helpers before the phase functions**

Add these shell functions. Use relative repository paths for `git show`/`git cat-file`, and absolute paths only for editing.

```bash
CLI_PATH="Sources/MouseKeeperCLI/CLI.swift"
PLIST_PATH="Resources/Info.plist"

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
```

Add `ensure_clean_except_note(note)` that compares the path field exactly and fails if anything else is present:

```bash
ensure_clean_except_note() {
    local note="$1" line
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        [ "${line:3}" = "$note" ] || fail "uncommitted changes outside $note: ${line:3}"
    done <<< "$(git status --porcelain=v1 --untracked-files=all)"
}
```

Add a check that the note is not ignored:

```bash
if git check-ignore -q "$NOTES"; then
    fail "release note is ignored by git: $NOTES"
fi
```

- [ ] **Step 3: Implement `prepare_release` with the validation order from the spec**

Use `NOTES="docs/releases/$VERSION.md"` and `BRANCH="release/$VERSION"`.

The function must check, in this order:

1. Current branch is `master`.
2. `origin` exists and `git fetch --no-tags origin master` succeeds.
3. `NOTES` exists and is non-empty.
4. No local or remote tag `$VERSION`.
5. No local branch `$BRANCH` and no remote branch.
6. Local `master` is not ahead of `origin/master`:
   `git merge-base --is-ancestor master origin/master`.
7. `CURRENT="$(cli_version_at origin/master)"` is non-empty, is not equal to `$VERSION`, and is not newer than `$VERSION`:
   - equal: fail with “master is already at $VERSION; run --tag”.
   - `version_gt "$CURRENT" "$VERSION"`: fail “requested version is older than master”.
8. Only the release note is dirty.

Then:

```bash
git switch --no-track -c "$BRANCH" origin/master
```

Bump `CLI.version`, `CFBundleShortVersionString`, and `CFBundleVersion` (integer, plus one). Run:

```bash
tests/version.sh
make test
make dmg
```

Check `dist/mouse-keeper-$VERSION.dmg` exists. Stage only `$NOTES`, `$CLI_PATH`, and `$PLIST_PATH`; commit `Release $VERSION`.

Install an `EXIT` trap before creating the branch, with a `success` flag and a `commit_created` flag. Clear the trap inside the cleanup function to avoid recursion. On failure before the commit, restore both version files with `git checkout HEAD --`, unstage the release note with `git reset -q HEAD -- "$NOTES"`, switch back to `master`, and delete the local release branch. On failure after the commit, leave the branch in place and print recovery instructions. Set `success=1` only after the prepare phase finishes; the trap then exits without cleanup.

- [ ] **Step 4: Add the `--push` branch and PR flow**

When `PUSH=1`, check `gh` early in prepare, before creating the branch or running the build, so a missing or unauthenticated CLI cannot waste a full test/DMG run:

```bash
command -v gh >/dev/null || fail "gh is required for --push; install GitHub CLI or push the branch manually"
gh auth status >/dev/null 2>&1 || fail "gh is not authenticated; run gh auth login"
```

Push with `git push -u origin "$BRANCH"`. If the push fails, print `git push -u origin "$BRANCH"` as the recovery command and exit non-zero; the release commit remains on the local branch. Check for an existing open PR:

```bash
gh pr list --head "$BRANCH" --state open --json url --jq '.[0].url // empty'
```

If one exists, print its URL. Otherwise create it:

```bash
gh pr create \
    --base master \
    --head "$BRANCH" \
    --title "Release $VERSION" \
    --body-file "$NOTES"
```

Print the next step: wait for `test`, merge with squash or rebase, delete the branch, then run `./scripts/release.sh "$VERSION" --tag --push`.

Without `--push`, print the push and `gh pr create` commands instead.

- [ ] **Step 5: Implement `tag_release`**

The tag phase must:

1. Require a clean working tree.
2. `git fetch --no-tags origin master`.
3. Reject an existing local or remote tag `$VERSION`.
4. `git switch master`; run `git merge --ff-only origin/master`. Fail if the merge fails. Then require `HEAD` to equal `origin/master`; fail if local `master` is ahead. This prevents tagging an unpushed local commit.
5. Run `tests/version.sh`; require both `CLI.version` and `CFBundleShortVersionString` to equal `$VERSION`.
6. Require `git cat-file -e "HEAD:$NOTES"` and a non-empty note.
7. Create `git tag -a "$VERSION" -m "Mouse Keeper $VERSION"`.
8. With `--push`, run `git push origin "$VERSION"`. If the push fails, print `git push origin "$VERSION"` as the recovery command and exit non-zero; the local tag remains. Without `--push`, print that command.

Do not push `master` in this phase. Do not create the tag before the version and note are on `master`.

- [ ] **Step 6: Run syntax and help checks**

Run:

```bash
bash -n scripts/release.sh
./scripts/release.sh --help
```

Expected: syntax check exits 0; help lists `--push`, `--tag`, and all four commands.

Confirm the `gh` checks run before the branch is pushed:

```bash
GH_LINE="$(grep -n 'command -v gh' scripts/release.sh | cut -d: -f1)"
PUSH_LINE="$(grep -n '^        git push -u origin' scripts/release.sh | cut -d: -f1)"
[ "$GH_LINE" -lt "$PUSH_LINE" ]
```

Expected: exit 0.

- [ ] **Step 7: Run negative checks in a temporary clone**

Create a temporary bare remote and clone:

```bash
TMP="$(mktemp -d)"
git clone --bare . "$TMP/origin.git"
git clone "$TMP/origin.git" "$TMP/repo"
cd "$TMP/repo"
git config user.name "Release Test"
git config user.email "release-test@example.com"
```

Verify:

```bash
./scripts/release.sh 9.9          # fails: version must be X.Y.Z
./scripts/release.sh 9.9.9        # fails: missing release note
cp docs/releases/TEMPLATE.md docs/releases/9.9.9.md
touch scratch.txt
./scripts/release.sh 9.9.9        # fails: dirty file outside the note
rm scratch.txt
git tag 9.9.9
if ./scripts/release.sh 9.9.9; then
    echo "expected failure: tag already exists" >&2
    exit 1
fi
git tag -d 9.9.9
git branch release/9.9.9
if ./scripts/release.sh 9.9.9; then
    echo "expected failure: branch already exists" >&2
    exit 1
fi
git branch -D release/9.9.9
```

Expected: each `release.sh` command exits non-zero with the specific error above; the tag and branch cleanup commands succeed.

- [ ] **Step 8: Prepare a release in the temporary clone**

Run:

```bash
./scripts/release.sh 9.9.9
```

Expected:

```bash
[ "$(git branch --show-current)" = "release/9.9.9" ]
[ "$(git log -1 --format=%s)" = "Release 9.9.9" ]
[ -z "$(git tag --list 9.9.9)" ]
git show HEAD:Sources/MouseKeeperCLI/CLI.swift | grep -q 'static let version = "9.9.9"'
git show HEAD:Resources/Info.plist | grep -A1 CFBundleShortVersionString | grep -q '<string>9.9.9</string>'
```

Expected: all checks pass; `master` is unchanged and no tag exists.

- [ ] **Step 9: Verify `--tag` refuses to run before merge**

Run:

```bash
if ./scripts/release.sh 9.9.9 --tag; then
    echo "expected failure before merge" >&2
    exit 1
fi
```

Expected: non-zero exit because `master` is still at the old version.

Merge and push `master` to the temporary remote, then tag:

```bash
git switch master
git merge --ff-only release/9.9.9
git push origin master
./scripts/release.sh 9.9.9 --tag
```

Expected:

```bash
[ "$(git tag --list 9.9.9)" = "9.9.9" ]
[ "$(git rev-parse 9.9.9^{commit})" = "$(git rev-parse master)" ]
```

Do not pass `--push`; the tag stays local. Remove the temporary directory afterward.

- [ ] **Step 10: Run `git diff --check`**

Run `git diff --check` in the real repository. Expected: no output.

---

### Task 1a: Fix the fresh-checkout universal build

**Files:**
- Modify: `scripts/build-universal.sh`
- Test: fresh temporary clone, `make dmg`

**Interfaces:**
- Consumes: `swift build --arch`, `swift build --show-bin-path`.
- Produces: `build/universal/mouse-keeper` and `build/universal/mouse-keeper-bar`, each containing `arm64` and `x86_64`.

The current script assumes binaries live at `.build/<arch>-apple-macosx/release/`. Swift 6.4 writes both architectures to one output directory (`.build/out/Products/Release`), so a fresh clone has no per-arch paths and `lipo` fails. The release workflow runs on a fresh runner, so this must be fixed before the first release.

- [ ] **Step 1: Build and copy each architecture before the next one**

For each arch in `arm64 x86_64`:

```bash
swift build -c release --arch "$arch" --product mouse-keeper
swift build -c release --arch "$arch" --product mouse-keeper-bar
bin_path="$(swift build -c release --arch "$arch" --show-bin-path)"
cp "$bin_path/mouse-keeper" "$OUT/mouse-keeper-$arch"
cp "$bin_path/mouse-keeper-bar" "$OUT/mouse-keeper-bar-$arch"
```

Copy immediately after each build because the next `--arch` build overwrites the shared output directory.

- [ ] **Step 2: Combine and clean up**

Use `lipo -create` on the per-arch copies, remove the intermediate copies, and keep the existing `lipo -info` checks for both architectures.

- [ ] **Step 3: Verify in a fresh temporary clone**

Clone the repository into a temporary directory with no `.build` directory, then run:

```bash
make dmg
lipo -info build/universal/mouse-keeper-bar
lipo -info build/universal/mouse-keeper
```

Expected: `make dmg` exits 0; both `lipo -info` outputs contain `arm64` and `x86_64`.

- [ ] **Step 4: Run `git diff --check`**

Run `git diff --check`. Expected: no output.

---

### Task 2: Require release tags to be on `master`

**Files:**
- Modify: `.github/workflows/release.yml:20-33`
- Test: Ruby YAML parse

**Interfaces:**
- Consumes: the `X.Y.Z` tag pushed by `scripts/release.sh --tag --push`.
- Produces: a workflow that rejects tags whose commit is not an ancestor of `origin/master`.

- [ ] **Step 1: Check out full history**

Change the checkout step to:

```yaml
      - name: Check out tagged commit
        uses: actions/checkout@v5
        with:
          fetch-depth: 0
```

The full history is required for `git merge-base`.

- [ ] **Step 2: Add the ancestry check before version validation**

Insert a step after checkout:

```yaml
      - name: Verify tag is on master
        run: |
          git fetch --no-tags origin master
          git merge-base --is-ancestor "$GITHUB_SHA" origin/master
```

The step must fail when the tag is not an ancestor of `origin/master`.

- [ ] **Step 3: Validate the workflow YAML**

Run:

```bash
ruby -e 'require "yaml"; YAML.load_file(".github/workflows/release.yml")'
```

Expected: exit 0, no output.

- [ ] **Step 4: Exercise the ancestry check locally**

Create a throwaway clone, tag a commit that is not on `master`, and confirm the check rejects it:

```bash
TMP="$(mktemp -d)"
git clone . "$TMP/repo"
cd "$TMP/repo"
git config user.name "Release Test"
git config user.email "release-test@example.com"
git switch -c not-master
git commit --allow-empty -m "not a release"
git tag 9.9.9
git fetch --no-tags origin master
if git merge-base --is-ancestor "$(git rev-parse 9.9.9^{commit})" origin/master; then
    echo "expected ancestry check to reject the tag" >&2
    exit 1
fi
echo "ok - tag is not on master"
```

Expected: prints `ok - tag is not on master` and exits 0. Remove the temporary directory afterward.

- [ ] **Step 5: Confirm the step order**

Read the workflow and confirm:

```text
checkout → Verify tag is on master → Show Swift version → Validate tag and version
```

Expected: the ancestry check runs before any release validation or publishing.

- [ ] **Step 6: Run `git diff --check`**

Run `git diff --check`. Expected: no output.

---

### Task 3: Update the bilingual release documentation

**Files:**
- Modify: `docs/RELEASING.md`
- Modify: `docs/RELEASING.zh-CN.md`
- Modify: `README.md:477,489-493`
- Modify: `README.zh-CN.md:464,476-480`
- Modify: `CONTRIBUTING.md:94-101`
- Modify: `CONTRIBUTING.zh-CN.md:86-92`
- Modify: `docs/superpowers/specs/2026-11-28-release-branch-design.md` (status line only)
- Modify: `docs/superpowers/specs/2026-11-28-i18n-docs-release-design.md` (superseded note)

**Interfaces:**
- Consumes: the two-phase script interface from Task 1.
- Produces: matching English and Chinese instructions with no direct `git push origin master` release step.

- [ ] **Step 1: Rewrite `docs/RELEASING.md` sections 1–2**

Replace the “prepare release note” and “run the release script” sections with:

1. Create `docs/releases/X.Y.Z.md` from `docs/releases/TEMPLATE.md`. It does not need to be committed yet.
2. Run `./scripts/release.sh X.Y.Z` to create `release/X.Y.Z`, bump versions, run the full local suite, build the DMG, and commit.
3. Run `./scripts/release.sh X.Y.Z --push` to push the branch and open a PR to `master`.
4. Wait for the required `test` check; merge with squash or rebase; delete the branch.
5. Run `./scripts/release.sh X.Y.Z --tag --push` to tag the merged `master` commit and push the tag.

State explicitly that the tag is created only after the merge, and that the script never pushes `master`.

- [ ] **Step 2: Rewrite the manual fallback in `docs/RELEASING.md`**

Replace direct master push with:

1. Create `release/X.Y.Z` from `origin/master`.
2. Add the release note and bump versions.
3. Run `make test`, `tests/version.sh`, and `make dmg`.
4. Commit `Release X.Y.Z`, push the branch, and open a PR.
5. After the PR merges, `git switch master`, `git pull --ff-only`, create the annotated tag, and push only the tag.

- [ ] **Step 3: Update the branch-protection section**

State that `master` requires the `test` check and that both `master` and release tags are protected by rulesets. Mention that the tag ruleset blocks deletion and force pushes.

- [ ] **Step 4: Mirror the same changes in `docs/RELEASING.zh-CN.md`**

Keep the section numbering, commands, and warnings identical to the English version. Do not leave the old “push current branch and tag” instructions.

- [ ] **Step 5: Update the README project layout and release section**

Change the layout comment to:

```text
scripts/release.sh          # prepare release branch/PR, then tag merged master
```

Update the Releasing section to describe the two phases and the required `test` check. Do not describe a direct master push.

- [ ] **Step 6: Mirror the README changes in `README.zh-CN.md`**

Keep the English and Chinese release descriptions aligned.

- [ ] **Step 7: Update `CONTRIBUTING.md` release notes**

Change the release-note paragraph to say the note is added on the `release/X.Y.Z` branch, reviewed in the release PR, and must be on `master` before the tag is created.

- [ ] **Step 8: Mirror the CONTRIBUTING change in `CONTRIBUTING.zh-CN.md`**

Keep both files aligned.

- [ ] **Step 9: Mark the design approved**

Change the status line in `docs/superpowers/specs/2026-11-28-release-branch-design.md` from `Status: Proposed` to `Status: Approved`.

- [ ] **Step 10: Mark the old release flow superseded**

At the top of `docs/superpowers/specs/2026-11-28-i18n-docs-release-design.md`, add a note that the release flow is superseded by the release branch design. Leave the rest of the historical document unchanged.

- [ ] **Step 11: Check for stale direct-push instructions**

Run:

```bash
if grep -RInE 'git push origin master|git push origin [$]BRANCH|push the current branch and only the new tag' \
    docs/RELEASING.md docs/RELEASING.zh-CN.md README.md README.zh-CN.md \
    CONTRIBUTING.md CONTRIBUTING.zh-CN.md; then
    echo "stale direct-push instructions found" >&2
    exit 1
fi
```

Expected: no matches in release instructions. Historical design/plan documents may still mention the old flow; do not rewrite history.

- [ ] **Step 12: Run `git diff --check`**

Run `git diff --check`. Expected: no output.

---

### Task 4: Final verification

**Files:**
- No new files.

- [ ] **Step 1: Run the full local test suite**

```bash
make test
```

Expected: exit 0, including the real cursor nudge.

- [ ] **Step 2: Run the deterministic CI suite**

```bash
make test-ci
```

Expected: exit 0; the real-nudge block prints an explicit skip.

- [ ] **Step 3: Run the version and workflow checks**

```bash
tests/version.sh
bash -n scripts/release.sh
ruby -e 'require "yaml"; YAML.load_file(".github/workflows/release.yml")'
```

Expected: all exit 0.

- [ ] **Step 4: Review the final diff**

Run:

```bash
git diff --stat
git diff --check
git status --short
```

Expected: only the intended files are modified; no whitespace errors. The user has not asked for a commit, so leave the changes uncommitted.
