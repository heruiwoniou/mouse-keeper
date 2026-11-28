# Bilingual Docs, Localization, and Release Automation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make mouse-keeper an English-first, bilingual (English/Simplified Chinese) project with a localized menu bar app, mandatory PR CI, explicit contribution/release rules, and tag-triggered GitHub Releases.

**Architecture:** Keep the existing low-coupling design. The menu bar app gains standard `.lproj` resources and a tiny `L10n` helper; the CLI stays English. Tests are split into deterministic model/resource checks for CI and a local full smoke test that moves the real cursor. Releases are built as universal DMGs by scripts and published by GitHub Actions only when tag, CLI version, plist version, and release notes agree.

**Tech Stack:** Swift 6, SwiftPM, AppKit, Bash, GitHub Actions, `hdiutil`, `lipo`, `gh`.

**Spec:** `docs/superpowers/specs/2026-11-28-i18n-docs-release-design.md`

## Global Constraints

- macOS 13+, Swift 6, SwiftPM; no new runtime dependencies.
- CLI remains English; JSON field names and `note` values stay stable English.
- App localizations are exactly `en` and `zh-Hans`; English is the fallback.
- All user-facing unit words are localized; only symbolic `pt` and `HH:mm` are exempt.
- Release tag format is `X.Y.Z` (no leading `v`); existing tags are not backfilled.
- GitHub slug is `heruiwoniou/mouse-keeper`; default branch is `master`.
- DMG is universal (`arm64` + `x86_64`), ad-hoc signed, not notarized.
- PR CI is mandatory; branch protection must require the `Tests` workflow.
- Release notes must be committed before tagging; workflow fails if missing.

## Review Focus

- macOS language selection: English UI on English systems, Chinese UI on Simplified-Chinese systems, no missing-key fallback leaking into normal UI.
- Universal DMG integrity: both architectures present in the app and embedded CLI, and the embedded CLI is a real file rather than a symlink.
- Release gate correctness: a mismatched tag/CLI/plist version or missing release note must stop publishing.
- CI honesty: disabling the real-cursor nudge on hosted runners must not hide daemon lifecycle, quiet-hours, or status regressions.
- Backward compatibility: install, uninstall, quiet-hours, and CLI JSON behavior must remain unchanged.

---

### Task 1: Deterministic tests and CI-safe smoke mode

**Files:**
- Create: `tests/idle-tracker.swift`
- Create: `tests/version.sh`
- Modify: `tests/smoke.sh`
- Modify: `Makefile`

**Interfaces:**
- Consumes: `IdleTracker` from `Sources/MouseKeeperCore/IdleTracker.swift`.
- Produces: `make test-ci`, which runs the deterministic suite; `MOUSE_KEEPER_TEST_NUDGE=0` skips only the real-cursor block in `tests/smoke.sh`.

- [ ] **Step 1: Write the failing idle-tracker test**

Create `tests/idle-tracker.swift` with a standalone executable that compiles with `IdleTracker.swift`. Cover:

```swift
// threshold boundary: false before, true at/after
// movement beyond epsilon resets lastActivity
// tiny movement within epsilon does not reset
// didNudge resets and schedules the next nudge one threshold later
// reset (quiet/sleep pause) restarts the interval
```

Use a `fail(_:)` helper that prints and exits non-zero, and print `ok - ...` for each passing case.

- [ ] **Step 2: Run it to verify it fails to compile or fails**

Run:

```bash
swiftc -O Sources/MouseKeeperCore/IdleTracker.swift tests/idle-tracker.swift -o /tmp/idle-tracker-test && /tmp/idle-tracker-test
```

Expected: the test binary compiles and passes once the assertions are written; if the test references a missing API, the failure identifies it.

- [ ] **Step 3: Write the version consistency test**

Create executable `tests/version.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_VERSION="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' "$ROOT/Sources/MouseKeeperCLI/CLI.swift")"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
[ -n "$CLI_VERSION" ] && [ "$CLI_VERSION" = "$PLIST_VERSION" ] || { echo "version mismatch: cli=$CLI_VERSION plist=$PLIST_VERSION" >&2; exit 1; }
if [ -n "${GITHUB_REF_NAME:-}" ]; then
    [ "$GITHUB_REF_NAME" = "$CLI_VERSION" ] || { echo "tag mismatch: tag=$GITHUB_REF_NAME version=$CLI_VERSION" >&2; exit 1; }
fi
echo "ok - version consistency ($CLI_VERSION)"
```

- [ ] **Step 4: Add the CI-safe nudge switch to `tests/smoke.sh`**

Wrap only the real-cursor nudge block (the section that starts a 2s daemon and waits for `nudgeCount`) in:

```bash
if [ "${MOUSE_KEEPER_TEST_NUDGE:-1}" = "1" ]; then
    # existing nudge test
else
    echo "skip - real-cursor nudge disabled (MOUSE_KEEPER_TEST_NUDGE=0)"
fi
```

Do not skip config persistence, quiet-window suppression, start/stop, status, or cleanup checks.

- [ ] **Step 5: Add the tests to `Makefile`**

Add targets:

```make
test: build
	MOUSE_KEEPER_TEST_NUDGE=1 bash tests/smoke.sh

test-ci: build
	MOUSE_KEEPER_TEST_NUDGE=0 bash tests/smoke.sh
```

Make `tests/smoke.sh` compile and run `tests/idle-tracker.swift`, `tests/version.sh`, and the existing pure tests.

- [ ] **Step 6: Run the deterministic suite**

Run:

```bash
make test-ci
```

Expected: all checks pass; the nudge block prints the explicit skip; quiet-window and lifecycle checks still pass.

- [ ] **Step 7: Commit**

```bash
git add Makefile tests/smoke.sh tests/idle-tracker.swift tests/version.sh
git commit -m "test: add deterministic CI suite"
```

---

### Task 2: Localization infrastructure

**Files:**
- Create: `Resources/en.lproj/Localizable.strings`
- Create: `Resources/zh-Hans.lproj/Localizable.strings`
- Create: `Sources/MouseKeeperBar/L10n.swift`
- Create: `tests/localization.swift`
- Modify: `Resources/Info.plist`
- Modify: `scripts/build-app.sh`
- Modify: `Makefile`

**Interfaces:**
- Produces: `L10n.string(_ key: String) -> String` and `L10n.format(_ key: String, _ arguments: CVarArg...) -> String`.
- Produces: app bundle containing `Contents/Resources/en.lproj` and `Contents/Resources/zh-Hans.lproj`.

- [ ] **Step 1: Write the failing localization resource test**

Create `tests/localization.swift` that takes the repo root as its first argument and:

- parses both `Localizable.strings` files with `PropertyListSerialization`;
- asserts key sets are identical;
- asserts no value is empty;
- extracts format specifiers (`%@`, `%d`, `%ld`, `%.0f`, `%f`, `%%`) and asserts each key has the same specifier sequence in both languages;
- prints `ok - localization resources`.

Compile/run it in `tests/smoke.sh`; it must fail before the resource files exist.

- [ ] **Step 2: Run it to verify it fails**

Run:

```bash
swiftc -O tests/localization.swift -o /tmp/localization-test && /tmp/localization-test "$PWD"
```

Expected: FAIL because `Resources/en.lproj/Localizable.strings` is missing.

- [ ] **Step 3: Add the resource files and helper**

Create both `.strings` files with an initial shared key (for example `app.name = "Mouse Keeper";`) and UTF-8 encoding.

Create `Sources/MouseKeeperBar/L10n.swift`:

```swift
import Foundation

enum L10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .main, value: key, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }
}
```

- [ ] **Step 4: Declare localizations in `Info.plist`**

Set:

```xml
<key>CFBundleDevelopmentRegion</key>
<string>en</string>
<key>CFBundleLocalizations</key>
<array>
    <string>en</string>
    <string>zh-Hans</string>
</array>
```

- [ ] **Step 5: Copy `.lproj` directories in `scripts/build-app.sh`**

After copying `Info.plist` and `AppIcon.icns`, copy every `"$ROOT/Resources"/*.lproj` directory into `"$APP/Contents/Resources/"`.

- [ ] **Step 6: Run the test to verify it passes**

Run:

```bash
swiftc -O tests/localization.swift -o /tmp/localization-test && /tmp/localization-test "$PWD"
```

Expected: `ok - localization resources`.

- [ ] **Step 7: Build and inspect the app bundle**

Run:

```bash
make app
test -f "dist/Mouse Keeper.app/Contents/Resources/en.lproj/Localizable.strings"
test -f "dist/Mouse Keeper.app/Contents/Resources/zh-Hans.lproj/Localizable.strings"
/usr/libexec/PlistBuddy -c 'Print :CFBundleDevelopmentRegion' "dist/Mouse Keeper.app/Contents/Info.plist"
```

Expected: both files exist; development region is `en`.

- [ ] **Step 8: Commit**

```bash
git add Resources/en.lproj Resources/zh-Hans.lproj Resources/Info.plist Sources/MouseKeeperBar/L10n.swift scripts/build-app.sh tests/localization.swift tests/smoke.sh Makefile
git commit -m "feat: add app localization infrastructure"
```

---

### Task 3: Localize quiet-hours UI

**Files:**
- Modify: `Sources/MouseKeeperBar/QuietTime.swift`
- Modify: `Sources/MouseKeeperBar/QuietHoursPrompt.swift`
- Modify: `Resources/en.lproj/Localizable.strings`
- Modify: `Resources/zh-Hans.lproj/Localizable.strings`

**Interfaces:**
- Consumes: `L10n.string` and `L10n.format`.
- Produces: localized quiet-window preview, prompt labels, validation errors, save/cancel.

- [ ] **Step 1: Add keys for every quiet-hours string**

Add keys for:

- prompt title, explanation, “From”, “To”, “Preview:”, Save, Cancel;
- invalid time, digits-only, hour/minute range, incomplete time, equal times;
- overnight/day summary format;
- `HH:mm` hints and em dash fallback.

Use format keys where values are interpolated.

- [ ] **Step 2: Replace Chinese literals**

In `QuietTime.swift`, use `L10n.format("quiet.summary.overnight", start, end)` and `L10n.format("quiet.summary.sameDay", start, end)`.

In `QuietHoursPrompt.swift`, replace alert titles, button titles, labels, preview/error text, and validation messages with `L10n.string` / `L10n.format`.

- [ ] **Step 3: Build the app**

Run:

```bash
make app
```

Expected: build succeeds.

- [ ] **Step 4: Verify no Chinese literals remain in these two files**

Run:

```bash
rg -n '"[^"]*[\p{Han}][^"]*"' Sources/MouseKeeperBar/QuietTime.swift Sources/MouseKeeperBar/QuietHoursPrompt.swift
```

Expected: no output.

- [ ] **Step 5: Run localization resource test**

Run:

```bash
swiftc -O tests/localization.swift -o /tmp/localization-test && /tmp/localization-test "$PWD"
```

Expected: `ok - localization resources`.

- [ ] **Step 6: Commit**

```bash
git add Sources/MouseKeeperBar/QuietTime.swift Sources/MouseKeeperBar/QuietHoursPrompt.swift Resources/en.lproj/Localizable.strings Resources/zh-Hans.lproj/Localizable.strings
git commit -m "feat: localize quiet-hours UI"
```

---

### Task 4: Localize status menu and client errors

**Files:**
- Modify: `Sources/MouseKeeperBar/StatusController.swift`
- Modify: `Sources/MouseKeeperBar/CLIClient.swift`
- Modify: `Resources/en.lproj/Localizable.strings`
- Modify: `Resources/zh-Hans.lproj/Localizable.strings`

**Interfaces:**
- Consumes: `L10n.string` and `L10n.format`.
- Produces: fully localized menu, tooltips, accessibility labels, alerts, and duration/relative-time text.

- [ ] **Step 1: Add keys for status and menu strings**

Cover:

- status (“Running”, “Stopped”, “Quiet”), nudge counts, last nudge, idle, pause reasons;
- start/stop, idle/distance/quiet submenus and presets, custom, current values;
- permissions: granted/not granted, daemon-only, app-posts-events, reset, open settings;
- “More”, open log, open state folder, choose CLI, reload, quit;
- missing CLI, status read failure, action failure, missing log/state path;
- tooltips and accessibility values;
- duration formatting (`seconds`, `minutes`, `hours`, `ago`, `just now`) and note-to-text mapping.

Use format keys for interpolated values. Keep `note` input values (`quiet hours`, `screen locked`, `display asleep`, `mouse button held`) unchanged.

- [ ] **Step 2: Replace Chinese literals**

Replace every Chinese string literal in `StatusController.swift` and `CLIClient.swift` with `L10n.string` or `L10n.format`. Rewrite `durationText`, `relativeText`, and `noteText` to use localized keys.

- [ ] **Step 3: Build the app**

Run:

```bash
make app
```

Expected: build succeeds.

- [ ] **Step 4: Verify no Chinese literals remain in the app target**

Run:

```bash
rg -n '"[^"]*[\p{Han}][^"]*"' Sources/MouseKeeperBar
```

Expected: no output.

- [ ] **Step 5: Run localization and deterministic tests**

Run:

```bash
swiftc -O tests/localization.swift -o /tmp/localization-test && /tmp/localization-test "$PWD"
make test-ci
```

Expected: both pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/MouseKeeperBar/StatusController.swift Sources/MouseKeeperBar/CLIClient.swift Resources/en.lproj/Localizable.strings Resources/zh-Hans.lproj/Localizable.strings
git commit -m "feat: localize status menu and errors"
```

---

### Task 5: Universal app and DMG build

**Files:**
- Create: `scripts/build-universal.sh`
- Modify: `scripts/build-app.sh`
- Modify: `scripts/build-dmg.sh`
- Modify: `Makefile`

**Interfaces:**
- Produces: `build/universal/mouse-keeper` and `build/universal/mouse-keeper-bar`, both `arm64` + `x86_64`.
- Produces: `make dmg` using `scripts/build-app.sh --universal --embed-cli`.

- [ ] **Step 1: Write `scripts/build-universal.sh`**

The script builds both products for each architecture:

```bash
swift build -c release --arch arm64 --product mouse-keeper
swift build -c release --arch arm64 --product mouse-keeper-bar
swift build -c release --arch x86_64 --product mouse-keeper
swift build -c release --arch x86_64 --product mouse-keeper-bar
```

Then `lipo -create` the two architecture-specific outputs into `build/universal/`, and verify each result with `lipo -info` containing both `arm64` and `x86_64`.

- [ ] **Step 2: Add `--universal` to `scripts/build-app.sh`**

When `--universal` is present:

- run `scripts/build-universal.sh`;
- use `build/universal/mouse-keeper-bar` as the app binary;
- default the embedded/symlinked CLI to `build/universal/mouse-keeper`;
- keep the existing `--cli` override working.

When `--universal` is absent, preserve the current host-architecture behavior.

- [ ] **Step 3: Make `scripts/build-dmg.sh` universal**

Call:

```bash
"$ROOT/scripts/build-app.sh" --universal --embed-cli --output "$STAGING"
```

After assembly, verify both the app binary and embedded CLI with:

```bash
lipo -info "$APP/Contents/MacOS/mouse-keeper-bar"
lipo -info "$APP/Contents/Resources/mouse-keeper"
```

Fail if either lacks `arm64` or `x86_64`.

- [ ] **Step 4: Update Makefile**

Keep `make build` and `make app` host-architecture for fast development. `make dmg` continues to call `scripts/build-dmg.sh` and now produces a universal DMG.

- [ ] **Step 5: Build and verify the DMG**

Run:

```bash
make dmg
```

Expected:

- `dist/mouse-keeper-<version>.dmg` exists;
- `hdiutil verify` passes;
- `codesign --verify --deep --strict` passes;
- both `lipo -info` checks contain `arm64` and `x86_64`.

- [ ] **Step 6: Commit**

```bash
git add scripts/build-universal.sh scripts/build-app.sh scripts/build-dmg.sh Makefile
git commit -m "build: produce universal DMG"
```

---

### Task 6: Release script, release notes template, and license

**Files:**
- Create: `scripts/release.sh`
- Create: `docs/releases/TEMPLATE.md`
- Create: `LICENSE`
- Modify: `Makefile`

**Interfaces:**
- Produces: `scripts/release.sh <version> [--push]`, which requires a clean tree and an existing `docs/releases/<version>.md`, runs `make test`, bumps versions, verifies the DMG, commits, tags, and optionally pushes only the new tag.

- [ ] **Step 1: Write the bilingual release-note template**

Create `docs/releases/TEMPLATE.md` with:

```markdown
# Mouse Keeper X.Y.Z

## English

### Highlights
### Changes
### Fixes
### Upgrade notes

## 简体中文

### 亮点
### 变更
### 修复
### 升级说明
```

- [ ] **Step 2: Write `LICENSE`**

Add the standard MIT license text with `Copyright (c) 2026 heruiwoniou`.

- [ ] **Step 3: Write `scripts/release.sh`**

Implement:

1. Usage/help and version regex validation.
2. Clean-tree check (`git diff --quiet`, `git diff --cached --quiet`, no untracked files).
3. Require `docs/releases/<version>.md`.
4. Run `make test`.
5. Update `CLI.version` and `CFBundleShortVersionString`; increment `CFBundleVersion`.
6. Run `make dmg` and verify the DMG exists.
7. On failure after version bumps, restore `Sources/MouseKeeperCLI/CLI.swift` and `Resources/Info.plist` with `git checkout --`.
8. Commit `Release <version>`.
9. Create annotated tag `<version>`.
10. Without `--push`, print `git push origin master` and `git push origin <version>`. With `--push`, run those two commands only. Never use `--follow-tags`.

- [ ] **Step 4: Validate the script without creating a release**

Run:

```bash
bash -n scripts/release.sh
scripts/release.sh --help
scripts/release.sh 0.3
```

Expected: syntax passes; help exits 0; invalid version exits non-zero with a clear message.

- [ ] **Step 5: Commit**

```bash
git add scripts/release.sh docs/releases/TEMPLATE.md LICENSE Makefile
git commit -m "chore: add release script and license"
```

---

### Task 7: GitHub workflows

**Files:**
- Create: `.github/workflows/test.yml`
- Create: `.github/workflows/release.yml`

**Interfaces:**
- `test.yml` runs `make test-ci` on PRs and pushes to `master`/`main`.
- `release.yml` runs on `X.Y.Z` tags, validates versions and release notes, builds the universal DMG, and creates/updates the GitHub Release.

- [ ] **Step 1: Write `test.yml`**

Use `macos-15`, `actions/checkout@v4`, `contents: read`, `concurrency` to cancel superseded PR runs, and `make test-ci`.

- [ ] **Step 2: Write `release.yml`**

Use `macos-15`, `contents: write`, and tag trigger `[0-9]+.[0-9]+.[0-9]+`. Steps:

- checkout;
- validate tag format;
- run `tests/version.sh` with `GITHUB_REF_NAME`;
- require `docs/releases/$GITHUB_REF_NAME.md`;
- run `make test-ci`;
- run `make dmg`;
- create `dist/SHA256SUMS`;
- `gh release create` with `--notes-file`; if the release exists, `gh release upload --clobber` and `gh release edit --notes-file`;
- attach the DMG and checksum.

- [ ] **Step 3: Validate YAML syntax**

Run:

```bash
ruby -e 'require "yaml"; ARGV.each { |f| YAML.load_file(f); puts "ok - #{f}" }' .github/workflows/test.yml .github/workflows/release.yml
```

Expected: both files parse.

- [ ] **Step 4: Check workflow invariants**

Run:

```bash
rg -n 'make test-ci|notes-file|contents: write|SHA256SUMS|GITHUB_REF_NAME' .github/workflows
```

Expected: each required term appears.

- [ ] **Step 5: Commit**

```bash
git add .github/workflows/test.yml .github/workflows/release.yml
git commit -m "ci: add PR tests and tag release workflow"
```

---

### Task 8: English and Chinese project documentation

**Files:**
- Replace: `README.md`
- Create: `README.zh-CN.md`
- Create: `CONTRIBUTING.md`
- Create: `CONTRIBUTING.zh-CN.md`
- Create: `docs/RELEASING.md`
- Create: `docs/RELEASING.zh-CN.md`

**Interfaces:**
- Produces: English-first docs with Chinese mirrors, language switches, badges, and links to LICENSE and each other.

- [ ] **Step 1: Rewrite `README.md` in English**

Put badges directly below the title:

```markdown
[![Tests](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml/badge.svg)](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml)
[![Version](https://img.shields.io/github/v/release/heruiwoniou/mouse-keeper?display_name=tag&sort=semver&color=yellow)](https://github.com/heruiwoniou/mouse-keeper/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black.svg)](https://www.apple.com/macos/)
```

Include: features, requirements, install, DMG, menu bar app, CLI, low-coupling interface, permissions, how it works, file locations, uninstall, development, contributing, releasing, license. Mention English/Chinese app localization and universal DMG.

- [ ] **Step 2: Create `README.zh-CN.md`**

Full Chinese mirror with the same badges, language switch, structure, commands, and links. Do not shorten or omit sections.

- [ ] **Step 3: Write contribution rules**

`CONTRIBUTING.md` and `CONTRIBUTING.zh-CN.md`: bug reports, feature requests, PR workflow, build/test commands (`make test`, `make test-ci`), Swift style, no new dependencies, commit messages, localization key/format parity, tests for behavior changes, release note requirement, mandatory CI, no secrets.

- [ ] **Step 4: Write release process docs**

`docs/RELEASING.md` and `docs/RELEASING.zh-CN.md`: prepare release notes, run `scripts/release.sh`, push only the new tag, verify the GitHub Release, branch protection requiring `Tests`, no backfill of old tags, no notarization.

- [ ] **Step 5: Verify links and language switches**

Run:

```bash
for f in README.md README.zh-CN.md CONTRIBUTING.md CONTRIBUTING.zh-CN.md docs/RELEASING.md docs/RELEASING.zh-CN.md; do test -s "$f" && echo "ok - $f"; done
rg -n 'README\.zh-CN|README\.md|CONTRIBUTING|RELEASING|LICENSE' README.md README.zh-CN.md CONTRIBUTING.md CONTRIBUTING.zh-CN.md docs/RELEASING.md docs/RELEASING.zh-CN.md
```

Expected: all files exist and cross-links are present.

- [ ] **Step 6: Commit**

```bash
git add README.md README.zh-CN.md CONTRIBUTING.md CONTRIBUTING.zh-CN.md docs/RELEASING.md docs/RELEASING.zh-CN.md
git commit -m "docs: add English docs and Chinese mirrors"
```

---

### Task 9: Final verification

**Files:**
- No new files; fix any failures found.

- [ ] **Step 1: Run the deterministic suite**

```bash
make test-ci
```

Expected: all pass; nudge skip is explicit.

- [ ] **Step 2: Run the full local suite**

```bash
make test
```

Expected: full nudge test passes (or reports the documented cursor-moved skip).

- [ ] **Step 3: Build and inspect the universal DMG**

```bash
make dmg
DMG="dist/mouse-keeper-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist).dmg"
hdiutil verify "$DMG"
```

Mount or inspect the app inside; verify both architectures and embedded CLI.

- [ ] **Step 4: Verify localization resources and no Chinese UI literals**

```bash
swiftc -O tests/localization.swift -o /tmp/localization-test && /tmp/localization-test "$PWD"
! rg -n '"[^"]*[\p{Han}][^"]*"' Sources/MouseKeeperBar
```

- [ ] **Step 5: Verify git state**

```bash
git status --short
git log --oneline -5
```

Expected: clean working tree; commits are present.

- [ ] **Step 6: Commit any final fixes**

```bash
git add -A
git commit -m "chore: finalize bilingual release setup"
```
