# Contributing to mouse-keeper

English | [简体中文](CONTRIBUTING.zh-CN.md)

Thanks for helping improve mouse-keeper. This guide covers the development
workflow, tests, localization rules, and the release-note requirement.

## Reporting bugs

Include:

- macOS version and Mac architecture (Apple Silicon or Intel);
- how mouse-keeper was installed (install.sh or DMG);
- the exact command or menu action;
- `mouse-keeper status --json` and relevant log lines from
  `~/Library/Application Support/mouse-keeper/mouse-keeper.log`;
- whether Accessibility is granted to the app, the daemon, or the terminal.

Remove personal paths or other sensitive data before posting logs.

## Feature requests

Explain the problem first, then the proposed behavior. Keep the scope small and
consistent with the project's two-layer design: the CLI owns behavior, and the
menu bar app only invokes the CLI.

## Development setup

Requirements:

- macOS 13+
- Swift 6 toolchain (Xcode Command Line Tools are enough)

Build and test:

```sh
make build     # release build of the CLI and menu bar app
make test      # full local suite, including the real cursor nudge
make test-ci   # deterministic suite used by CI
make app       # dev app bundle in dist/
make dmg       # universal DMG in dist/
```

`make test` moves the real cursor and needs a GUI session. `make test-ci` prints
an explicit skip for only the real-cursor block; it still covers configuration,
daemon lifecycle, quiet-hours suppression, status, idle scheduling,
localization, and version consistency. Do not make CI silently skip anything
else.

The smoke test uses a temporary `MOUSE_KEEPER_STATE_DIR`; it never touches real
settings.

## Pull requests

1. Fork the repository and create a focused branch.
2. Make one logical change per commit, with an imperative English subject.
3. Add or update tests for behavior changes.
4. Update both READMEs or both contributing/releasing documents when user-facing
   documentation changes.
5. Run `make test` locally and `make test-ci` before pushing.
6. Open a pull request describing the problem, the change, and the tests run.
7. The `Tests` workflow must pass. Branch protection requires it before merge.

Keep changes small. Do not add third-party runtime dependencies without
discussing them first. The menu bar target must not link `MouseKeeperCore`; it
controls the daemon only through the documented CLI and JSON.

## Localization

The menu bar app ships exactly two localizations:

- `Resources/en.lproj/Localizable.strings`
- `Resources/zh-Hans.lproj/Localizable.strings`

Rules:

- Add the same key to both files.
- Keep format specifiers (`%@`, `%ld`, `%d`, `%.0f`) identical in kind and order.
- Use `L10n.string` or `L10n.format`; do not concatenate translated fragments.
- Do not leave Chinese string literals in `Sources/MouseKeeperBar`.
- Keep CLI output and JSON field names in English. The CLI is a stable scripting
  interface, not a localized UI.

Run:

```sh
swiftc -O -parse-as-library tests/localization.swift -o /tmp/localization-test
/tmp/localization-test "$PWD"
rg -n '"[^"]*[\p{Han}][^"]*"' Sources/MouseKeeperBar
```

The last command must produce no output.

## Release notes

Every release tag needs a bilingual file at `docs/releases/<version>.md` before
the tag is created. Add it on the `release/<version>` branch and merge it
through the release pull request; do not commit it directly to `master`. Start
from `docs/releases/TEMPLATE.md`. The tag is created on the merged `master`
commit, and the release workflow fails if the note is missing or if the tag, CLI
version, and Info.plist version do not agree.

See [docs/RELEASING.md](docs/RELEASING.md) for the full process.

## Code style

- Swift 6, SwiftPM, AppKit; no new runtime dependencies.
- Prefer small focused types and explicit names.
- Keep time-based idle logic monotonic (`ProcessInfo.systemUptime`); use wall
  clock only for quiet hours and sleep detection.
- Keep `status --json` backward compatible; add fields rather than renaming
  existing ones.
- Keep the app's CLI-only coupling intact.

## Security

Do not commit credentials, tokens, signing certificates, notarization secrets,
or personal data. Report security issues privately to the maintainer rather than
opening a public issue with exploit details.

## License

By contributing, you agree that your contribution is licensed under the MIT
License in [LICENSE](LICENSE).
