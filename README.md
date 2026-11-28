# mouse-keeper

[![Tests](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml/badge.svg)](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml)
[![Version](https://img.shields.io/github/v/release/heruiwoniou/mouse-keeper?display_name=tag&sort=semver&color=yellow)](https://github.com/heruiwoniou/mouse-keeper/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black.svg)](https://www.apple.com/macos/)

English | [简体中文](README.zh-CN.md)

A small macOS “mouse keep-alive” tool. While it runs, a background daemon watches
the cursor: after 3 minutes without movement it moves the cursor by **1 point**
and puts it back immediately, with the smallest useful movement.

The project has two deliberately low-coupled layers:

- **CLI / daemon**: `mouse-keeper`, which owns all behavior and works without the app.
- **Menu bar app**: `Mouse Keeper.app`, which only invokes the CLI and displays its JSON.

The project and command name remain `mouse-keeper`; the installed app is
**Mouse Keeper** and the bundle is `Mouse Keeper.app`.

## Screenshots

| Menu | Updates |
|:---:|:---:|
| ![Mouse Keeper menu](docs/images/menu-en.png) | ![Updates submenu](docs/images/updates-en.png) |

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Requirements](#requirements)
- [Install](#install)
- [DMG installer](#dmg-installer)
- [Menu bar app](#menu-bar-app)
- [CLI](#cli)
- [App/CLI interface](#appcli-interface)
- [Permissions](#permissions)
- [How it works](#how-it-works)
- [File locations](#file-locations)
- [Uninstall](#uninstall)
- [Development](#development)
- [Contributing](#contributing)
- [Releasing](#releasing)
- [License](#license)

## Features

- Menu bar only: no main window and no Dock icon.
- Custom app icon and template menu bar icons:
  - running: cursor + mint pulse arc;
  - stopped: cursor + pause bars;
  - quiet hours: cursor + crescent moon.
- Left- or right-click menu:
  - start / stop;
  - idle thresholds: 1 / 3 / 5 / 10 / 15 / 30 minutes, 1 hour;
  - nudge distances: 1 / 2 / 3 / 5 pt;
  - quiet hours: off, 23:00–07:00, 22:00–08:00, 11:30–13:30,
    12:00–14:00, or a custom HH:mm window;
  - Accessibility status, request, reset, and System Settings shortcut;
  - open log, open state folder, choose CLI, reload;
  - quit.
- **Quiet hours**: one daily window, local wall clock, 24-hour format, minute
  precision. A start later than the end crosses midnight. The daemon keeps
  running but does not nudge inside the window; when the window ends, the idle
  timer restarts, so the first nudge comes after a full threshold.
- Screen lock, display sleep, and held mouse buttons pause nudging.
- System sleep suspends the daemon. On wake, the idle timer restarts so a fresh
  wake does not immediately move the cursor. If quiet hours ended during sleep,
  the same restart applies.
- If the user moves the cursor during a nudge, the tool does not pull it back.
- After Accessibility is granted to the app, the app posts a zero-delta
  `mouseMoved` event after each nudge to reset the system idle timer, even if
  the daemon itself is not trusted.
- English and Simplified Chinese UI. Follow the macOS preferred language or
  switch from the menu; the change applies immediately.
- Automatic updates through Sparkle: a daily check, **Updates → Check for
  Updates…**, and an EdDSA-signed appcast published with each release. The app
  stops the daemon before installing an update and starts it again afterwards.
- Universal DMG (`arm64` + `x86_64`) for macOS 13+.

## Requirements

- macOS 13 or later
- Swift 6 toolchain (Xcode Command Line Tools are enough)

## Install

```sh
./install.sh
```

The installer:

1. runs `swift build -c release`;
2. installs the CLI to `~/.local/bin/mouse-keeper`;
3. records the CLI path for uninstall;
4. requests macOS Accessibility access (`--no-permission` skips it);
5. builds and installs the menu bar app to `~/Applications/Mouse Keeper.app`;
6. records the app path for uninstall.

Open the app after installation:

```sh
open "$HOME/Applications/Mouse Keeper.app"
```

Options:

```sh
./install.sh --launch-app        # open the app after installing
./install.sh --no-app            # CLI only; do not build/install the app
./install.sh --start             # start the daemon immediately
./install.sh --no-permission     # skip the permission prompt (CI/headless)
PREFIX=/usr/local ./install.sh   # install the CLI under /usr/local/bin
APP_DIR=/Applications ./install.sh  # install the app under /Applications
./install.sh --uninstall         # uninstall (see below)
```

If the daemon is running, the installer stops the old instance and restores it
with the same `--idle`, `--distance`, and `--quiet` settings. If the menu bar app
is running, it quits the old app and reopens it after installation. `make install`
calls the same script.

## DMG installer

To build a drag-to-Applications DMG without installing the CLI first:

```sh
make dmg
# or
./scripts/build-dmg.sh
# creates dist/mouse-keeper-<version>.dmg
```

Open the DMG and drag `Mouse Keeper.app` onto the `Applications` shortcut, then
open it from Applications. The DMG app is self-contained: the CLI is embedded at
`Contents/Resources/mouse-keeper`, so you do not need `install.sh` or a `PATH`
entry.

- The app still appears only in the menu bar, with no main window or Dock icon.
- If macOS blocks the first launch, right-click the app in Finder and choose
  **Open**, or run:

  ```sh
  xattr -dr com.apple.quarantine "/Applications/Mouse Keeper.app"
  ```

- The DMG is ad-hoc signed, not notarized.
- The app checks for updates daily. Use **Updates → Check for Updates…** to
  check immediately, and **Updates → Automatically Check for Updates** to turn
  scheduled checks on or off. Updates are signed and verified before install.
- The first release with the updater must be installed manually once; later
  releases can update in place.
- Because the app is ad-hoc signed, replacing it can invalidate its
  Accessibility permission. If the menu reports not granted after an update,
  choose **Reset permission and request again…** and enable the app again.
- To update without the updater, stop the daemon and quit the old app, then
  drag the new app into Applications and replace it.
- To uninstall, choose **Stop** and **Quit Mouse Keeper**, then drag the app to
  the Trash. Optionally delete `~/Library/Application Support/mouse-keeper`.
- The `install.sh` app and the DMG app share the same bundle identifier; use one
  installation method at a time.

Choose:

- want the terminal command too: use `./install.sh`;
- want only the menu bar app: use the DMG.

## Menu bar app

```sh
open "$HOME/Applications/Mouse Keeper.app"
```

- It shows only a menu bar icon; there is no window and no Dock icon.
- Left- or right-click opens the menu. The menu shows running state, idle time,
  the last nudge, nudge count, and Accessibility status.
- The app refreshes every 2 seconds. `mouse-keeper start/stop/config set` from a
  terminal is reflected within 2 seconds.
- **Language** switches between **Follow System**, **English**, and
  **简体中文** immediately; the choice is saved for the next launch.
- **Updates** contains **Check for Updates…** and **Automatically Check for
  Updates**. The app checks once a day by default and verifies the EdDSA
  signature before installing.
- The app is optional; the CLI works on its own.
- **Quitting the app does not stop the daemon.** Use **Stop** in the menu or
  `mouse-keeper stop`.

The app locates the CLI in this order:

1. `MOUSE_KEEPER_BIN`;
2. the path saved by **Choose mouse-keeper command…**;
3. `Mouse Keeper.app/Contents/Resources/mouse-keeper` (a symlink from
   `install.sh`, a real copy in the DMG);
4. `~/.local/bin/mouse-keeper`;
5. `/usr/local/bin/mouse-keeper`;
6. `/opt/homebrew/bin/mouse-keeper`.

If none is found, the menu offers **Choose mouse-keeper command…**.

## CLI

```sh
mouse-keeper start                       # default: idle 3m, distance 1pt
mouse-keeper start --idle 5m             # 180 / 30s / 5m / 1h
mouse-keeper start --distance 2          # default 1pt, minimum 1pt
mouse-keeper start --quiet 23:00-07:00   # no nudges 23:00–07:00 daily
mouse-keeper config                      # show saved settings
mouse-keeper config --json               # machine-readable settings
mouse-keeper config set --idle 5m        # save; restarts a running daemon
mouse-keeper config set --quiet 11:30-13:30
mouse-keeper config set --quiet off      # disable quiet hours
mouse-keeper status                      # show state
mouse-keeper status --json               # machine-readable state
mouse-keeper restart --idle 3m           # restart with new settings
mouse-keeper stop                        # stop the daemon
mouse-keeper uninstall                   # stop and uninstall (interactive)
mouse-keeper doctor                      # paths / permissions / state
```

`--quiet` accepts `23:00-07:00`, `23:00–07:00`, `2300-0700`, and similar.
A start later than the end crosses midnight; equal start and end are rejected.
Quiet hours only suppress nudges; the daemon still runs and reports state.

`start` detaches the daemon from the terminal. Closing the terminal does not
stop it; use `mouse-keeper stop`. It does not start at login automatically
(you can add the app to Login Items manually; the project does not register it).

Settings passed to `start`, `restart`, or `config set` are saved to
`config.json` and survive a stop. A later `start` without flags reuses them.

## App/CLI interface

`Sources/MouseKeeperBar` does **not** depend on `MouseKeeperCore` and does not
read daemon files directly. It controls the daemon through the CLI and decodes
`status --json`; permission checks and activity events use system APIs only.

| Menu action | Call |
| --- | --- |
| Show state | `mouse-keeper status --json` (every 2s) |
| Start / stop | `mouse-keeper start` / `mouse-keeper stop` |
| Set idle threshold | `mouse-keeper config set --idle 5m` |
| Set distance | `mouse-keeper config set --distance 1` |
| Set quiet hours | `mouse-keeper config set --quiet 23:00-07:00` |
| Disable quiet hours | `mouse-keeper config set --quiet off` |
| Request Accessibility | app's own `AXIsProcessTrustedWithOptions` |
| Post activity | app's own `CGEvent(.mouseMoved)` when the daemon is untrusted |
| Reset app permission | `tccutil reset Accessibility <bundle-id>` |
| Open Accessibility settings | `x-apple.systempreferences:...Privacy_Accessibility` |

Key `status --json` fields:

```json
{
  "schemaVersion": 1,
  "running": true,
  "config": {
    "idleThreshold": 180,
    "distance": 1,
    "quietHours": { "start": "23:00", "end": "07:00" }
  },
  "idleThreshold": 180,
  "distance": 1,
  "quietHours": { "start": "23:00", "end": "07:00" },
  "quietActive": false,
  "idleSeconds": 42.5,
  "lastNudgeAt": "2026-11-27T01:14:22Z",
  "nudgeCount": 2,
  "accessibilityTrusted": true,
  "daemonAccessibilityTrusted": false,
  "logFile": "/Users/me/Library/Application Support/mouse-keeper/mouse-keeper.log",
  "stateDirectory": "/Users/me/Library/Application Support/mouse-keeper"
}
```

- `config` always comes from `config.json`, even while the daemon is stopped.
- `quietHours` / `config.quietHours` being `null` or absent means quiet hours are
  off. `quietActive` appears only while the daemon runs; `quietEndsAt` appears
  only inside the window.
- `running` decides whether the menu shows Start or Stop.
- `accessibilityTrusted` is the live check from the `status` CLI process;
  `daemonAccessibilityTrusted` is the daemon's own recorded state. The app also
  checks itself with `AXIsProcessTrusted()`, and when trusted it posts a
  zero-delta event after each nudge.
- `status` exits `3` when the daemon is not running; parse the JSON instead of
  treating exit code 3 as an error.
- `config set` restarts a running daemon immediately. Re-fetch `status --json`
  after it returns.
- Successful changes return `0`; invalid arguments return `2`.
- Set `MOUSE_KEEPER_STATE_DIR=/tmp/...` to isolate tests from real settings.
- The app and daemon are separate executables; TCC records permission per
  executable. Granting the app is enough when using the app, because it posts
  the activity event itself.

## Permissions

Moving the cursor needs **no** permission, so `start` has a visible effect
immediately.

macOS and chat/meeting apps only treat the movement as user activity (keeping
you online or resetting the system idle timer) when Accessibility is granted.
Choose one:

- **CLI only**: grant Accessibility to the terminal app running the command, or
  add `~/.local/bin/mouse-keeper` to the Accessibility list, then run
  `mouse-keeper restart`.
- **Menu bar app**: click **Accessibility: not granted, click to request…** in
  the app menu and grant **Mouse Keeper.app**. The app then posts a zero-delta
  `mouseMoved` after each nudge; the daemon does not need its own permission and
  does not need a restart. The menu shows
  **Accessibility: granted (app posts activity)**.

`install.sh` runs `mouse-keeper permission` to request access. If no prompt
appears, open:

**System Settings → Privacy & Security → Accessibility**

and add the terminal running the installer, or `~/.local/bin/mouse-keeper`.
Then run `mouse-keeper restart`.

If the menu shows not granted:

1. click **Accessibility: not granted, click to request…**;
2. if no prompt appears, click **Open Accessibility settings…**;
3. enable **Mouse Keeper** (app) or **mouse-keeper** (CLI);
4. reopen the app or click **Reload status**.

Without permission the cursor still moves via `CGWarpMouseCursorPosition`; only
the system HID idle timer may not reset. `status` and the menu show the current
permission state.

> The app is ad-hoc signed. Rebuilding or replacing it can invalidate the old
> TCC entry. If the checkbox is on but the menu still says not granted, choose
> **Reset permission and request again…**, then enable it again in System
> Settings.

### Manual permission setup

1. Open **System Settings → Privacy & Security → Accessibility**.
2. Add the terminal app (for example **iTerm** or **Terminal**) and enable it.
3. To grant only this tool, click `+`, press `Cmd+Shift+G`, enter
   `~/.local/bin/mouse-keeper`, and add it. Or show hidden files with
   `Cmd+Shift+.` and drag it from `~/.local/bin`.
4. For the menu bar app, add `~/Applications/Mouse Keeper.app` (install.sh) or
   `/Applications/Mouse Keeper.app` (DMG).
5. Quit and reopen the terminal for the permission to take effect.
6. If using only the CLI, restart and check:

```sh
mouse-keeper restart
mouse-keeper status     # accessibility state
mouse-keeper doctor     # permission state of this command process
```

Notes:

- A daemon started from a terminal usually inherits the terminal's permission;
  granting the terminal is the easiest path.
- When starting from the menu bar app, grant `Mouse Keeper.app`.
- When starting through launchd or SSH, grant the `mouse-keeper` binary itself.
- TCC records app and daemon separately. The app can post activity events even
  when `daemonAccessibilityTrusted` is `false`.
- Rebuilding or replacing the binary can invalidate its TCC entry; remove and
  re-add it if needed.
- macOS may ask again later; choose **Allow**.

## How it works

- The daemon reads the global cursor position every 0.1–0.5 seconds. Movement
  resets the idle timer.
- After `--idle` seconds without movement it nudges:
  - warp the cursor by 1pt, wait 60ms, warp back;
  - if Accessibility is granted, also post a real `mouseMoved` event so the
    system idle timer resets;
  - at a screen edge it tries another direction; if the user moves the cursor
    during the nudge, it does not fight them.
- Quiet hours use the local wall clock (`HH:mm`, half-open `[start, end)`):
  - inside the window every poll resets the idle timer, no nudge, and state
    records `note: "quiet hours"`;
  - when the window ends the timer resets once more, so the first nudge comes a
    full threshold later;
  - an overnight window is `start > end`, for example 23:00–07:00.
- Screen lock or main-display sleep pauses nudging and keeps resetting the timer,
  so synthetic events cannot wake the screen. Resuming starts a full threshold.
- System sleep suspends the process. On wake, the wall-clock/uptime gap is
  detected and the timer resets. A quiet window that ended during sleep is
  treated the same way.
- With a keep-awake tool such as Orca, the daemon keeps working as long as
  the system does not actually sleep. If such a tool prevents system sleep but
  the display still sleeps, mouse-keeper pauses while the display is asleep and
  restarts on wake.
- A `flock` lock file ensures one daemon at a time; the pid file lets `stop`
  target the exact process.
- SIGTERM/SIGINT clean up the pid/state files.
- The menu bar app uses `NSStatusItem`, the `.accessory` activation policy, and
  `LSUIElement`, so there is no window and no Dock icon. All behavior goes
  through the CLI.

## File locations

```
~/Library/Application Support/mouse-keeper/
├── config.json         # idleThreshold / distance / quietHours
├── daemon.json         # pid, executable, startup arguments
├── state.json          # recent activity, nudge count, permission state
├── daemon.lock         # flock single-instance lock
├── mouse-keeper.log    # daemon log
├── installed-binary    # CLI path recorded by install.sh
└── installed-app       # app path recorded by install.sh

~/Applications/Mouse Keeper.app/
├── Contents/Info.plist
├── Contents/MacOS/mouse-keeper-bar
├── Contents/Frameworks/Sparkle.framework
└── Contents/Resources/
    ├── AppIcon.icns
    ├── en.lproj/Localizable.strings
    ├── zh-Hans.lproj/Localizable.strings
    └── mouse-keeper -> ~/.local/bin/mouse-keeper
```

The `install.sh` app links `Contents/Resources/mouse-keeper` to the installed
CLI; the DMG app contains a real copy and works without `~/.local/bin`.

`daemon.json` and `state.json` are maintained by the running daemon;
`config.json`, logs, the lock file, `installed-binary`, and `installed-app`
remain until uninstall.

## Uninstall

After `install.sh`, these are equivalent:

```sh
mouse-keeper uninstall            # interactive
mouse-keeper uninstall --yes      # non-interactive
./install.sh --uninstall
make uninstall
```

Non-interactive stdin requires `--yes`.

For a DMG installation, choose **Stop** and **Quit Mouse Keeper**, then drag
`/Applications/Mouse Keeper.app` to the Trash. To remove all state as well:

```sh
rm -rf ~/Library/Application\ Support/mouse-keeper
```

The `install.sh` uninstall:

1. stops the daemon;
2. stops and removes the app it installed;
3. removes the CLI it installed (development `.build/...` binaries are left);
4. removes `~/Library/Application Support/mouse-keeper/`.

Use `--keep-state` to keep configuration, logs, and state.

macOS does not let the app revoke Accessibility automatically; remove
`mouse-keeper` / `Mouse Keeper.app` manually in **System Settings → Privacy &
Security → Accessibility**.

## Development

```sh
make build     # swift build -c release (CLI + menu bar app)
make test      # full local suite, including the real cursor nudge
make test-ci   # deterministic suite used by PR CI
make app       # dist/Mouse Keeper.app (host architecture, dev CLI symlink)
make run-app   # open the development app
make dmg       # universal dist/mouse-keeper-<version>.dmg
```

The full local suite includes a real cursor nudge; run it on a GUI session.
`make test-ci` prints an explicit skip for only that block and still checks
configuration, daemon lifecycle, quiet-hours suppression, status, localization,
versions, and idle scheduling.

The icon is generated by a script:

```sh
./scripts/make-icon.sh
# build/AppIcon.icns and build/AppIcon-1024.png
```

The smoke test uses `MOUSE_KEEPER_STATE_DIR` so it never touches real settings.
If you move the mouse during the full test, the nudge check reports `skipped`
instead of failing.

Project layout:

```
Sources/MouseKeeperCore/    # mouse control, idle logic, process/state files, daemon
Sources/MouseKeeperCLI/     # mouse-keeper command
Sources/MouseKeeperBar/     # menu bar app (CLI only, no Core dependency)
Resources/Info.plist        # app bundle settings
Resources/en.lproj/         # English UI strings
Resources/zh-Hans.lproj/    # Simplified Chinese UI strings
scripts/build-app.sh        # assemble and sign the app
scripts/build-universal.sh  # arm64 + x86_64 binaries
scripts/build-dmg.sh        # universal, self-contained DMG
scripts/make-appcast.sh     # sign the Sparkle appcast for a DMG
scripts/release.sh          # prepare release branch/PR, then tag merged master
scripts/make-icon.sh        # generate the icon
install.sh                  # install / permission / app / uninstall
tests/                      # deterministic, localization, Sparkle, and smoke tests
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Pull-request CI is required, and
localization changes must update both `en` and `zh-Hans`.

## Releasing

See [docs/RELEASING.md](docs/RELEASING.md). Releases go through a short-lived
`release/X.Y.Z` branch and a pull request. After it merges, a pushed `X.Y.Z`
tag builds the universal DMG, generates a signed `appcast.xml`, and publishes
both with a GitHub Release. The tag must point at a commit on `master`, and the
release note, tag, CLI version, and Info.plist version must agree. The stable
feed is `https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`.

## License

[MIT](LICENSE)
