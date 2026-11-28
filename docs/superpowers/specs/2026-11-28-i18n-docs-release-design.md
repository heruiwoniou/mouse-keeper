# Bilingual docs, app localization, and automated releases

Date: 2026-11-28
Status: Approved and implemented on master. The release flow is superseded by
[the release branch design](2026-11-28-release-branch-design.md).

## Intent

Turn mouse-keeper from a Chinese-only, manually released project into a
project that outside contributors can read, test, translate, and release
repeatably:

- English is the default documentation language; complete Simplified
  Chinese mirrors are kept alongside.
- The menu bar app is localized in English and Simplified Chinese.
- Contribution rules are explicit and enforced by pull-request CI.
- A tag push builds and publishes the DMG automatically, but only when the
  matching release document already exists.

The CLI remains an English, script-friendly interface. It is not localized
in this iteration.

## Goals

1. `README.md` is English; `README.zh-CN.md` is a complete Chinese mirror.
2. `CONTRIBUTING.md` and `docs/RELEASING.md` have English and Chinese
   versions.
3. The menu bar app ships `en` and `zh-Hans` localizations and follows the
   macOS preferred language, falling back to English.
4. All app UI strings are removed from Swift source and stored in
   `Localizable.strings`; a test enforces key and format-specifier parity.
5. Pull-request CI builds and runs the deterministic test suite.
6. A version tag creates a GitHub Release with the DMG, SHA256 checksum, and
   the matching bilingual release notes.
7. A local release script synchronizes versions, runs the full test suite,
   commits, and creates the annotated tag.
8. README badges show Tests, version, license, and macOS support.

## Non-goals

- Localizing the CLI or its `--json` contract. Machine-readable values stay
  stable English.
- Adding languages other than `en` and `zh-Hans`.
- Developer ID signing and Apple notarization. Releases remain ad-hoc signed;
  the first-launch Gatekeeper caveat stays documented.
- A full changelog service or release-notes generation from commit messages.
- A website or documentation site generator.

## Anti-goals

- Two divergent READMEs with different instructions.
- A release workflow that publishes a tag whose version, app bundle, and
  release notes disagree.
- CI that silently skips the only test covering a behavior.
- A localization layer that requires the app target to link
  `MouseKeeperCore`, breaking the existing low-coupling design.

## Constraints

- macOS 13+, Swift 6, SwiftPM; no new runtime dependencies.
- GitHub-hosted macOS runners are the release environment.
- The repository currently has no git remote. The workflows can be written
  and reviewed, but they cannot run until the project is pushed to GitHub.
- App signing is ad-hoc (`codesign --sign -`); notarization is out of scope.
- The menu bar app deliberately does not depend on `MouseKeeperCore`; it only
  invokes the CLI and decodes JSON.
- The app bundle is assembled by `scripts/build-app.sh`, not Xcode.

## Approaches considered

### Localization

1. **Standard `.lproj/Localizable.strings` + `NSLocalizedString` (chosen).**
   Native macOS behavior, system-language selection, translator-friendly
   files. Requires copying the `.lproj` directories into the app bundle and
   a completeness test.
2. **In-code `[String: String]` dictionaries.** Simpler resource lookup, but
   not standard, harder for translators, and encourages string sprawl.
3. **Third-party localization package.** Adds a dependency for no benefit;
   conflicts with the project's small, dependency-free design.

### Release notes

1. **One bilingual file per version: `docs/releases/<version>.md` (chosen).**
   The file is a release gate. The workflow uses it verbatim as the GitHub
   Release body. Easy to review with the version bump.
2. **A single `CHANGELOG.md`; workflow extracts the section.** Good for a
   long history, but parsing and section-boundary mistakes are avoidable.
3. **GitHub auto-generated release notes.** No release document to review,
   and the project wants an explicit release note requirement.

### CI test strategy

1. **Run the existing full smoke test on GitHub Actions.** This moves the
   real cursor and depends on a GUI session; it is flaky on hosted macOS
   runners.
2. **Deterministic CI plus full local test (chosen).** CI runs model,
   localization, version, and daemon-lifecycle tests with the real-nudge
   block disabled. Contributors and the release script run the full
   cursor-nudge smoke test locally. The CI output prints an explicit skip,
   not a silent pass.

## Detailed design

### 1. Documentation

Add or replace:

```
README.md                         English, default
README.zh-CN.md                   Simplified Chinese
CONTRIBUTING.md                   English
CONTRIBUTING.zh-CN.md             Simplified Chinese
docs/RELEASING.md                 English release process
docs/RELEASING.zh-CN.md           Chinese release process
docs/releases/TEMPLATE.md         Bilingual release-note template
docs/releases/<version>.md        Bilingual release notes per version
LICENSE                           MIT
```

Each translated document starts with a language switch:

```markdown
English | [简体中文](README.zh-CN.md)
```

The English README keeps the current technical content but is restructured
with a table of contents and links to contributing, releasing, and license.
The Chinese README is a full mirror, not a short summary.

README badges go directly below the title:

```markdown
[![Tests](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml/badge.svg)](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml)
[![Version](https://img.shields.io/github/v/release/heruiwoniou/mouse-keeper?display_name=tag&sort=semver&color=yellow)](https://github.com/heruiwoniou/mouse-keeper/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black.svg)](https://www.apple.com/macos/)
```

`heruiwoniou/mouse-keeper` is the assumed GitHub slug until a remote is
added. The version badge reads from GitHub Releases, so it does not need to
be edited on every release. No CII Best Practices badge is added because the
project is not enrolled.

### 2. App localization

Resources:

```
Resources/en.lproj/Localizable.strings
Resources/zh-Hans.lproj/Localizable.strings
```

`Resources/Info.plist`:

- `CFBundleDevelopmentRegion` = `en`
- `CFBundleLocalizations` = `[en, zh-Hans]`

`scripts/build-app.sh` copies every `Resources/*.lproj` directory into
`Contents/Resources/` in the assembled app, next to `Info.plist` and the
icon. This keeps the standard `Bundle.main` lookup working without adding a
SwiftPM resource bundle to the app target.

`scripts/build-dmg.sh` currently writes a Chinese-only `安装说明.txt`. Replace
it with two files in the DMG:

- `INSTALL.txt` — English
- `安装说明.txt` — Simplified Chinese

Both cover install, first launch, usage, permissions, and uninstall. The
existing Chinese-only note is not left as the sole shipped instruction.

Add `Sources/MouseKeeperBar/L10n.swift`:

```swift
enum L10n {
    static func string(_ key: String) -> String
    static func format(_ key: String, _ arguments: CVarArg...) -> String
}
```

The helper uses `NSLocalizedString` with `Bundle.main`, `value: key` for a
visible missing-key fallback, and localized format strings for interpolated
values. Dynamic UI strings use format keys such as
`menu.status.nudges` = `"Nudged %d times"` / `"已微动 %d 次"`, not string
concatenation.

Convert all Chinese string literals in:

- `Sources/MouseKeeperBar/StatusController.swift` (~96)
- `Sources/MouseKeeperBar/QuietHoursPrompt.swift` (~15)
- `Sources/MouseKeeperBar/QuietTime.swift` (~2)
- `Sources/MouseKeeperBar/CLIClient.swift` (~2)

Keep these stable and untranslated:

- CLI JSON field names and `note` values (`quiet hours`, `screen locked`,
  `display asleep`, `mouse button held`).
- Symbolic units and formats: `pt`, `HH:mm`, `s`/`m`/`h` only where they are
  machine-style shorthand.
- `mouse-keeper` and `Mouse Keeper` product names.

All user-facing unit words are localized, including “minutes”, “hours”,
“seconds”, “ago”, and their Chinese equivalents. “Only symbolic units are
exempt” is the rule; a literal English UI must not retain Chinese duration
words.

The app follows the macOS preferred language. English is the development
region fallback. There is no in-app language picker in this iteration.
Traditional Chinese is not a separate localization; it falls back according
to macOS language matching.

### 3. CLI language policy

The CLI remains English. This iteration removes the remaining
user-visible Chinese from `QuietHours.displayText` / `summary` and keeps
Chinese *input* aliases (for example duration units and `关闭`) for backward
compatibility. No `--lang` flag or environment variable is added.

### 4. Contribution rules

`CONTRIBUTING.md` (and the Chinese mirror) covers:

- Reporting bugs and requesting features.
- Branch and pull-request workflow.
- Build and test commands, including the local GUI-only nudge test.
- Swift style: Swift 6, no new dependencies, small focused changes.
- Commit messages: imperative English subject.
- Localization changes: update both `.strings` files; keys and format
  specifiers must match.
- Any behavior change needs a test.
- Release notes are required before a release tag.
- PR CI must pass before merge.
- No secrets or credentials in commits.

Add `LICENSE` (MIT, copyright 2026 heruiwoniou).

### 5. Versioning and release process

The version lives in exactly two source locations:

- `Sources/MouseKeeperCLI/CLI.swift` (`CLI.version`)
- `Resources/Info.plist` (`CFBundleShortVersionString`)

`CFBundleVersion` is an independent build number; the release script
increments it by one.

Add `scripts/release.sh <version> [--push]`:

1. Validate `X.Y.Z`, require a clean working tree, and require
   `docs/releases/<version>.md` to already exist. The release note is written
   and committed in a normal commit before this script runs, so it can be
   reviewed with the version bump.
2. Run `make test` on the clean tree (full local suite, including the real
   nudge).
3. Update both version locations and increment `CFBundleVersion`.
4. Build the DMG once to verify the bundled version.
5. If any build or verification step fails, restore the version files with
   `git checkout --`.
6. Commit `Release <version>`.
7. Create annotated tag `<version>`.
8. Push only the new commit and the new tag (`git push origin master` then
   `git push origin <version>`), never `--follow-tags`; older local tags must
   not accidentally trigger the release workflow. Without `--push`, print
   those exact commands.

`docs/RELEASING.md` documents the same steps as a manual fallback and the
GitHub Actions result to verify.

### 6. Workflows

#### `.github/workflows/test.yml` (mandatory PR CI)

Trigger:

- `pull_request`
- `push` to `master` and `main`

Steps:

1. Checkout.
2. Print Swift version.
3. Run `make test-ci`.
4. Upload no artifacts; this is a gate.

Permissions: `contents: read`. Concurrency cancels superseded PR runs.

#### `.github/workflows/release.yml`

Trigger: push of a tag matching `X.Y.Z` (no leading `v`, matching existing
tags).

Permissions: `contents: write`.

Steps:

1. Checkout the tagged commit.
2. Validate the tag is `X.Y.Z`.
3. Read `CLI.version` and `CFBundleShortVersionString`; fail unless both
   equal the tag.
4. Require non-empty `docs/releases/<version>.md`.
5. Run `make test-ci` (deterministic suite; the release script already ran
   the full local suite).
6. Run `make dmg`.
7. Generate `dist/SHA256SUMS` for the DMG.
8. Create the GitHub Release with the release-notes file as the body, then
   upload the DMG and checksum. If the release already exists, update its
   body and overwrite the assets (`gh release upload --clobber`).
9. Use `GITHUB_TOKEN`; no personal access token or notarization secrets are
   required.

The release is not notarized. The workflow and README keep the existing
right-click-to-open Gatekeeper instructions.

`CONTRIBUTING.md` and `docs/RELEASING.md` state that GitHub branch protection
must require the `Tests` workflow before merge. Branch protection is a
repository setting, not a workflow file; enabling it is a one-time setup
step after the first push.

### 7. Tests

Keep the existing tests and add:

- `tests/idle-tracker.swift`
  - threshold boundary, movement reset, `didNudge` reset, pause/reset, and
    movement-epsilon behavior.
- `tests/localization.swift`
  - `en` and `zh-Hans` key sets are identical.
  - no empty values.
  - format specifiers match in kind and order.
  - no Chinese string literals remain in `Sources/MouseKeeperBar/*.swift`.
- `tests/version.sh`
  - `CLI.version` equals `CFBundleShortVersionString`.
  - when `GITHUB_REF_NAME` is set to a version tag, the tag equals both.
- `tests/smoke.sh`
  - add `MOUSE_KEEPER_TEST_NUDGE` (default `1`). CI sets `0` and prints an
    explicit skip for only the real-cursor block.
  - all config, persistence, quiet-window, lifecycle, and status checks still
    run in CI.

Makefile:

```make
test: build          # full local suite, real cursor nudge
	MOUSE_KEEPER_TEST_NUDGE=1 bash tests/smoke.sh

test-ci: build       # deterministic CI suite
	MOUSE_KEEPER_TEST_NUDGE=0 bash tests/smoke.sh
```

The deterministic suite covers the logic that the real-nudge block would
otherwise hide. The full local test remains a contribution and release
requirement.

### 8. Release notes

`docs/releases/TEMPLATE.md` and every `<version>.md` contain both languages:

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

The workflow appends the SHA256 checksum section. The release file is the
single source of truth for the GitHub Release body.

## Acceptance criteria

- English README, Chinese README, English/Chinese CONTRIBUTING, and
  English/Chinese RELEASING exist and link to each other.
- README badges render on GitHub once the repository is pushed.
- The app displays English on an English macOS and Chinese on a
  Simplified-Chinese macOS.
- No Chinese UI string literals remain in `Sources/MouseKeeperBar`.
- `make test` passes locally; `make test-ci` passes in CI.
- A pushed tag creates a GitHub Release with the DMG, SHA256, and the exact
  release-notes body.
- A tag with a mismatched app/CLI version or a missing release note fails the
  workflow before publishing.
- Existing install, uninstall, quiet-hours, and low-coupling behavior is
  unchanged.

## Confirmed decisions

1. **DMG architecture.** Universal (arm64 + x86_64). The build script builds
   both slices and combines the menu bar app and embedded CLI with `lipo`.
   CI verifies both architectures are present.
2. **Backfilling releases.** Start GitHub Releases at the next version.
   `0.0.1`–`0.2.0` are not backfilled and must not be pushed as release
   tags. The release script pushes only the new tag.
3. **GitHub slug and default branch.** `heruiwoniou/mouse-keeper`,
   default branch `master`. Badge URLs use that slug; PR CI triggers on
   `master` and `main` for future compatibility.

## Builder calls

- Exact `.strings` key names and English/Chinese wording.
- Whether Chinese UI uses “微动” or keeps “nudge” as a technical term.
- Exact badge colors beyond the requested Tests/version badges.
- Whether the Chinese release-note section is translated by the release
  author or copied from the English section when the change is trivial.
