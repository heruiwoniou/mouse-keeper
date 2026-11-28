# mouse-keeper

[![Tests](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml/badge.svg)](https://github.com/heruiwoniou/mouse-keeper/actions/workflows/test.yml)
[![版本](https://img.shields.io/github/v/release/heruiwoniou/mouse-keeper?display_name=tag&sort=semver&color=yellow)](https://github.com/heruiwoniou/mouse-keeper/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black.svg)](https://www.apple.com/macos/)

[English](README.md) | 简体中文

macOS 上的“鼠标保活”小工具。运行期间，后台 daemon 监视光标：连续 3 分钟没有移动时，
把光标移动 **1 个点** 并立刻复位，幅度尽可能小。

项目包含两层，彼此低耦合：

- **CLI / daemon**：`mouse-keeper`，负责全部实际功能，可脱离 App 独立使用。
- **菜单栏 App**：`Mouse Keeper.app`，只调用 CLI 并展示 CLI 的 JSON。

项目名和命令名仍然是 `mouse-keeper`；安装后的 App 显示名是 **Mouse Keeper**，
Finder 中的文件名是 `Mouse Keeper.app`。

## 截图

| 菜单与更新 |
|:---:|
| ![Mouse Keeper 菜单](docs/images/menu-zh-Hans.png) |

## 目录

- [功能](#功能)
- [截图](#截图)
- [要求](#要求)
- [安装](#安装)
- [DMG 安装包](#dmg-安装包)
- [菜单栏 App](#菜单栏-app)
- [CLI](#cli)
- [App 与 CLI 的接口](#app-与-cli-的接口)
- [权限](#权限)
- [工作原理](#工作原理)
- [文件位置](#文件位置)
- [卸载](#卸载)
- [开发](#开发)
- [贡献](#贡献)
- [发版](#发版)
- [许可证](#许可证)

## 功能

- 菜单栏 App 启动后**只有菜单栏图标**，没有主窗口，也没有 Dock 图标。
- 自行绘制的应用图标和菜单栏模板图标：
  - 运行中：光标 + 薄荷色脉冲弧；
  - 已停止：光标 + 暂停条；
  - 静默中：光标 + 月牙。
- 左键或右键点击菜单栏图标打开菜单：
  - 启动 / 停止；
  - 空闲时间：1 / 3 / 5 / 10 / 15 / 30 分钟、1 小时；
  - 移动幅度：1 / 2 / 3 / 5 pt；
  - 静默时段：关闭、23:00–07:00、22:00–08:00、11:30–13:30、
    12:00–14:00，或自定义 HH:mm 时间段；
  - 辅助功能权限状态、申请、重置、打开系统设置；
  - 打开日志、打开状态目录、选择 CLI、重新加载；
  - 退出。
- **静默时段**：每天一个时间窗口，使用本地时间、24 小时制、分钟精度；
  开始时间晚于结束时间表示跨夜。窗口内 daemon 继续运行，但不会 nudge；
  窗口结束时重新计时，第一次 nudge 发生在一个完整空闲阈值之后。
- 屏幕锁定、屏幕休眠或按住鼠标键（拖拽中）时自动跳过，不打断操作。
- 系统休眠期间 daemon 被挂起，不会 nudge；唤醒后重置空闲计时，避免刚唤醒
  就移动鼠标。如果静默时段在休眠期间结束，也从唤醒时重新计时。
- 如果用户恰好在 nudge 期间移动了鼠标，工具不会把光标拉回去。
- 菜单栏 App 获得「辅助功能」授权后，会在每次 nudge 后补发一个零位移
  `mouseMoved` 事件来重置系统空闲计时器；即使 daemon 本身没有该权限也能生效。
- 菜单栏 App 提供英文和简体中文界面，可跟随 macOS 首选语言，也可在菜单中手动
  切换，切换后立即生效。
- 通过 Sparkle 自动更新：默认每天检查一次，菜单提供 **更新 → 检查更新…**，
  每次发版都会发布带 EdDSA 签名的 appcast。安装更新前 App 会停止 daemon，
  更新完成后自动重新启动它。
- Universal DMG（`arm64` + `x86_64`），支持 macOS 13+。

## 要求

- macOS 13 或更高版本
- Swift 6 工具链（Xcode Command Line Tools 即可）

## 安装

```sh
./install.sh
```

安装脚本会依次完成：

1. `swift build -c release`；
2. 安装 CLI 到 `~/.local/bin/mouse-keeper`；
3. 记录 CLI 路径（供 `uninstall` 使用）；
4. **自动发起 macOS 辅助功能权限申请**（`--no-permission` 可跳过）；
5. 构建并安装菜单栏 App 到 `~/Applications/Mouse Keeper.app`；
6. 记录 App 路径（卸载时一并清理）。

安装完成后可以直接打开 App：

```sh
open "$HOME/Applications/Mouse Keeper.app"
```

可用选项：

```sh
./install.sh --launch-app        # 安装后自动打开菜单栏 App
./install.sh --no-app            # 只安装 CLI，不构建/安装 App
./install.sh --start             # 安装后立即启动 daemon
./install.sh --no-permission     # CI/无 GUI 环境：跳过权限申请
PREFIX=/usr/local ./install.sh   # CLI 安装到 /usr/local/bin
APP_DIR=/Applications ./install.sh  # App 安装到 /Applications
./install.sh --uninstall         # 卸载（见下文）
```

如果安装时 daemon 正在运行，脚本会先停止旧实例，安装完成后自动恢复运行，
并保留原来的 `--idle` / `--distance` / `--quiet` 配置。
如果安装时菜单栏 App 正在运行，脚本会先退出旧 App，安装完成后自动重新打开。
也兼容 `make install`（内部同样调用 `install.sh`）。

## DMG 安装包

如果不想先安装命令行工具，也可以生成一个可拖拽安装的 DMG：

```sh
make dmg
# 或
./scripts/build-dmg.sh
# 生成 dist/mouse-keeper-<version>.dmg
```

打开 DMG 后，把 `Mouse Keeper.app` 拖到旁边的 `Applications`（应用程序）文件夹，
然后从 Applications 打开即可。DMG 里的 App 是**自包含**的：命令行工具已经内嵌在
`Contents/Resources/mouse-keeper`，不需要另外运行 `install.sh`，也不需要把 CLI
放进 `PATH`。

- 打开后同样只有菜单栏图标，没有主窗口和 Dock 图标。
- 首次打开如果被 macOS 的开发者验证拦截，请在 Finder 中右键 App → **打开**；
  或执行：

  ```sh
  xattr -dr com.apple.quarantine "/Applications/Mouse Keeper.app"
  ```

- 本安装包没有做 Apple 公证（notarization），只使用本地 ad-hoc 签名。
- App 默认每天检查一次更新。菜单中的 **更新 → 检查更新…** 可以立即检查，
  **更新 → 自动检查更新** 可以开启或关闭定时检查；更新包会先验证签名再安装。
- 第一个带自动更新功能的版本仍需手动安装一次，之后的版本可以直接在 App 内更新。
- App 使用 ad-hoc 签名，覆盖安装后辅助功能授权可能失效。如果菜单显示未授权，
  点 **重置授权并重新申请…**，再在系统设置中重新打开开关即可。
- 不使用自动更新时，也可以先停止 daemon 并退出旧 App，再把新 App 拖入
  Applications 覆盖。
- 卸载：菜单里点“停止” → “退出 Mouse Keeper”，然后把 App 拖到废纸篓；
  需要的话再删除 `~/Library/Application Support/mouse-keeper`。
- `install.sh` 安装的 App 与 DMG 里的 App 使用同一个 bundle id，二者选一种即可。

选择哪种方式：

- 想同时使用终端命令 `mouse-keeper`：用 `./install.sh`。
- 只想要菜单栏 App、拖拽安装：用 DMG。

## 菜单栏 App

```sh
open "$HOME/Applications/Mouse Keeper.app"
```

- 启动后只出现菜单栏图标，不会打开窗口，也不会在 Dock 中显示。
- 左键或右键都可以打开菜单；菜单里会实时显示运行状态、空闲时间、上次 nudge
  次数和辅助功能权限。
- 图标会每隔 2 秒刷新一次；从终端执行 `mouse-keeper start/stop/config set`，
  App 也会在 2 秒内同步。
- **语言** 可在 **跟随系统**、**English**、**简体中文** 之间立即切换，选择会保存，
  下次启动继续使用。
- **更新** 菜单包含 **检查更新…** 和 **自动检查更新**。App 默认每天检查一次，
  安装前会验证 EdDSA 签名。
- 菜单栏 App 不是必装的；只用 CLI 也完全没问题。
- **退出菜单栏 App 只会关闭界面，不会自动停止 daemon**；要停止服务请在菜单里点
  “停止”，或执行 `mouse-keeper stop`。

App 查找 CLI 的顺序：

1. `MOUSE_KEEPER_BIN` 环境变量；
2. App 内保存的“选择 mouse-keeper 命令…”路径；
3. `Mouse Keeper.app/Contents/Resources/mouse-keeper`
   （`install.sh` 创建的是软链接；DMG 里是自包含的真实副本）；
4. `~/.local/bin/mouse-keeper`；
5. `/usr/local/bin/mouse-keeper`；
6. `/opt/homebrew/bin/mouse-keeper`。

如果都找不到，菜单会提示“选择 mouse-keeper 命令…”，手动指向 CLI 即可。

## CLI

```sh
mouse-keeper start                 # 默认：空闲 3 分钟，移动 1pt
mouse-keeper start --idle 5m       # 自定义空闲阈值：180 / 30s / 5m / 1h
mouse-keeper start --distance 2    # 自定义移动幅度（默认 1pt，最小 1pt）
mouse-keeper start --quiet 23:00-07:00  # 每天 23:00 到次日 07:00 不 nudge
mouse-keeper config                # 查看已保存设置
mouse-keeper config --json         # 机器可读设置
mouse-keeper config set --idle 5m  # 修改设置；运行中会立即重启生效
mouse-keeper config set --quiet 11:30-13:30
mouse-keeper config set --quiet off     # 关闭静默时段
mouse-keeper status                # 查看运行状态
mouse-keeper status --json         # 机器可读输出
mouse-keeper restart --idle 3m     # 以新配置重启
mouse-keeper stop                  # 停止 daemon
mouse-keeper uninstall             # 停止并卸载（交互确认）
mouse-keeper doctor                # 路径 / 权限 / 运行状态诊断
```

`--quiet` 接受 `23:00-07:00`、`23:00–07:00`、`2300-0700` 等写法；
开始时间晚于结束时间表示跨夜，开始和结束相同会被拒绝。
静默时段只影响 nudge，daemon 会继续运行并向菜单栏报告状态。

`start` 之后 daemon 会脱离终端运行，关闭终端或退出当前 shell 都不会影响它；
需要显式执行 `mouse-keeper stop`。它不会开机自启，每次登录后需要 start 一次
（也可以把 App 手动加入“登录项”，但项目本身不自动注册）。

`start` / `restart` / `config set` 传入的设置会写入 `config.json`，停止后也不会丢失；
下次 `start` 不带参数时自动沿用。

## App 与 CLI 的接口

`Sources/MouseKeeperBar` **不依赖** `MouseKeeperCore`，也不直接读写 daemon 文件。
它通过 CLI 控制 daemon、解码 `status --json`；权限和活动事件只使用系统 API：
检查/申请 App 自己的辅助功能权限，并在需要时发送一个零位移 `mouseMoved` 事件。

| 菜单动作 | 调用 |
| --- | --- |
| 显示当前状态 | `mouse-keeper status --json`（每 2 秒） |
| 启动 / 停止 | `mouse-keeper start` / `mouse-keeper stop` |
| 设置空闲时间 | `mouse-keeper config set --idle 5m` |
| 设置移动幅度 | `mouse-keeper config set --distance 1` |
| 设置静默时段 | `mouse-keeper config set --quiet 23:00-07:00` |
| 关闭静默时段 | `mouse-keeper config set --quiet off` |
| 申请辅助功能权限 | App 自身的 `AXIsProcessTrustedWithOptions` |
| 补发活动事件 | App 自身的 `CGEvent(.mouseMoved)`（daemon 未授权时） |
| 重置 App 授权 | `tccutil reset Accessibility <bundle-id>` |
| 打开辅助功能设置 | `x-apple.systempreferences:...Privacy_Accessibility` |

`status --json` 关键字段：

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

- `config` 永远存在，来自 `config.json`，即使 daemon 停止也可用于菜单勾选。
- `quietHours` / `config.quietHours` 为 `null` 或省略表示关闭；`quietActive`
  只在 daemon 运行时出现，`quietEndsAt` 只在静默窗口内出现。
- `running` 决定显示启动还是停止。
- `accessibilityTrusted` 是当前 `status` CLI 进程的实时检查结果；
  `daemonAccessibilityTrusted` 是运行中 daemon 自己记录的权限状态。
  App 还会用 `AXIsProcessTrusted()` 检查自身；App 已授权时会在每次 nudge
  后补发零位移事件，所以 daemon 的权限为 `false` 也不影响重置空闲计时器。
- `status` 在未运行时退出码为 `3`，请解析 JSON，不要把退出码 3 当成错误。
- `config set` 在 daemon 运行时会自动重启它以立即生效；命令返回后重新拉取一次
  `status --json` 即可。
- 所有变更命令成功返回 `0`，参数错误返回 `2`。
- 自动化测试可设置 `MOUSE_KEEPER_STATE_DIR=/tmp/...` 隔离状态，不会影响真实配置。
- 菜单栏 App 与 daemon 是两个可执行文件，TCC 按可执行文件分别记录。
  App 菜单里的“申请”给 **App** 授权；App 会在每次 nudge 后补发活动事件，
  所以不需要再单独给 daemon 授权（只用 CLI 时除外）。

## 权限

光标移动本身**不需要**任何权限，所以 `start` 之后立刻就能看到效果。

但如果你希望 macOS 或聊天/会议软件把这次移动识别为“用户活动”（例如保持在线状态、
重置系统空闲计时器），需要授予「辅助功能」权限。按使用方式选择一种即可：

- **只用 CLI**：给运行命令的终端 App 授权，或直接把
  `~/.local/bin/mouse-keeper` 加进辅助功能列表；然后执行
  `mouse-keeper restart` 让 daemon 重新检查权限。
- **用菜单栏 App**：在 App 菜单里点击“辅助功能：未授权，点击申请…”，
  给 **Mouse Keeper.app** 授权即可。App 获得授权后，会在每次 nudge 后自己
  补发一个零位移 `mouseMoved` 事件来重置系统空闲计时器；这不需要 daemon
  自己也有权限，也不需要重启 daemon。菜单会显示
  “辅助功能：已授权（App 代发活动事件）”。

`install.sh` 会自动执行 `mouse-keeper permission` 发起授权提示；如果没有弹出，到：

**系统设置 → 隐私与安全性 → 辅助功能**

打开运行安装脚本的终端 App（或直接把 `~/.local/bin/mouse-keeper` 加进去）。
之后可执行 `mouse-keeper restart` 让它立即生效。

如果菜单显示“辅助功能：未授权”：

1. 点击菜单里的“辅助功能：未授权，点击申请…”；
2. 如果系统没有弹窗，点击“打开辅助功能设置…”；
3. 在列表中找到 **Mouse Keeper**（App）或 **mouse-keeper**（CLI）
   并为它打开开关；
4. 重新打开 App 或点击“重新加载状态”。

未授权时工具仍会移动光标（通过 `CGWarpMouseCursorPosition`），只是系统 HID
空闲时间不一定会被重置。`status` 和 App 菜单都会显示当前权限状态。

> 本项目使用 ad-hoc 签名。重新编译或覆盖安装 App 后，macOS 可能把旧授权视为
> 失效；如果列表里已经勾选但菜单仍显示未授权，点菜单里的
> “重置授权并重新申请…”，再在系统设置里重新打开开关即可。

### 手动添加权限

如果 `install.sh` 没有弹出提示，或授权后仍显示 `not granted`，可以手动添加：

1. 打开 **系统设置 → 隐私与安全性 → 辅助功能**（如列表不可编辑，先点左下角锁图标解锁）。
2. 在列表中找到运行命令的终端 App（如 **iTerm**、**Terminal**），打开开关。
   如果不在列表中，点列表下方的 `+`，选择
   `/Applications/iTerm.app` 或 `/System/Applications/Utilities/Terminal.app`。
3. 也可以只给本工具授权：点 `+`，在文件选择框按 `Cmd+Shift+G`，输入
   `~/.local/bin/mouse-keeper` 并回车，然后打开；或在 Finder 中按
   `Cmd+Shift+.` 显示隐藏文件，进入 `~/.local/bin` 把 `mouse-keeper` 拖进列表。
4. 菜单栏 App 同理：在 `~/Applications`（`install.sh`）或 `/Applications`（DMG）
   中选择 `Mouse Keeper.app` 加入列表。App 授权后会在 nudge 后代发活动事件，
   daemon 自身不需要再单独授权。
5. 完全退出终端（`Cmd+Q`）再重新打开，让终端权限生效。
6. 如果只用 CLI，重启 daemon 并确认：

```sh
mouse-keeper restart
mouse-keeper status     # 关注 accessibility 是否为 granted
mouse-keeper doctor     # 当前命令进程的权限状态
```

说明：

- 从终端启动的 daemon 通常继承终端 App 的授权，**授权终端即可**，最省事。
- 通过菜单栏 App 启动时，建议给 `Mouse Keeper.app` 授权，最省事。
- 通过 launchd、SSH 等方式启动时，建议直接给 `mouse-keeper` 二进制授权。
- 菜单栏 App 与 daemon 权限是分开的：App 已授权时，`status` 里的
  `daemonAccessibilityTrusted` 仍可能是 `false`，但 App 会代发活动事件。
- 重新编译或覆盖安装后，针对二进制/App 本身的授权可能失效；在列表里删除条目后
  重新添加即可。
- macOS 有时会隔一段时间再次弹窗确认，点击 **允许** 即可。

## 工作原理

- daemon 每 0.1–0.5 秒读取一次全局光标位置；位置变化视为用户活动并重置计时器。
- 连续 `--idle` 秒没有移动时触发一次 nudge：
  - 用 warp 把光标移动 1pt，60ms 后 warp 回原位；
  - 如果已获得辅助功能权限，同时发送真实的 `mouseMoved` 事件，让系统空闲计时器也重置；
  - 到达屏幕边缘时会自动换方向；用户中途动鼠标则不会强行复位。
- 静默时段使用本地墙钟判断（`HH:mm`，半开区间 `[start, end)`）：
  - 窗口内每个轮询周期都重置空闲计时，不执行 nudge，state 里写入
    `note: "quiet hours"`；
  - 窗口结束时再重置一次，所以第一次 nudge 在窗口结束后一个完整阈值；
  - 跨夜窗口用 `start > end` 表示，例如 23:00–07:00。
- 屏幕锁定或主屏休眠时暂停 nudge 并持续重置计时器，避免合成事件唤醒屏幕；
  恢复后从一个完整阈值重新开始。
- 系统休眠时进程被挂起，不会 nudge；唤醒后通过墙钟与系统 uptime 的差值识别
  休眠间隔并重置计时器。若休眠期间静默时段结束，也按窗口结束处理。
- 使用 Orca 等“保持唤醒”工具时，只要系统没有真正休眠，daemon 就继续正常工作；
  如果这类工具只阻止系统睡眠而屏幕仍会休眠，mouse-keeper 会在屏幕休眠期间暂停，
  屏幕唤醒后重新计时。
- 用 `flock` 锁文件保证同一时间只有一个 daemon；pid 文件用于停止时精确定位进程。
- 收到 SIGTERM/SIGINT 时清理 pid/state 文件后退出。
- 菜单栏 App 使用 `NSStatusItem`、`.accessory` 激活策略和 `LSUIElement`，
  所以没有主窗口、没有 Dock 图标；全部功能都通过子进程调用 CLI。

## 文件位置

```
~/Library/Application Support/mouse-keeper/
├── config.json         # 持久化设置（idleThreshold / distance / quietHours）
├── daemon.json         # pid、可执行文件路径、启动参数
├── state.json          # 最近活动、nudge 次数、权限状态
├── daemon.lock         # flock 单实例锁
├── mouse-keeper.log    # daemon 日志
├── installed-binary    # install.sh 记录的 CLI 路径
└── installed-app       # install.sh 记录的菜单栏 App 路径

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

`install.sh` 安装的版本里 `Contents/Resources/mouse-keeper` 是指向已安装 CLI
的软链接；DMG 里的 App 则是真实 CLI 副本，因此可以脱离 `~/.local/bin` 独立运行。

`daemon.json` 和 `state.json` 由运行中的 daemon 维护；`config.json`、日志、锁文件、
`installed-binary` 和 `installed-app` 会保留到卸载为止。

## 卸载

通过 `install.sh` 安装后，以下几种方式等价：

```sh
mouse-keeper uninstall            # 交互确认
mouse-keeper uninstall --yes      # 非交互（脚本/CI）
./install.sh --uninstall
make uninstall
```

非交互环境（stdin 不是终端）必须加 `--yes`，否则会拒绝执行。

如果是通过 DMG 拖拽安装的 App，不经过 `install.sh` 的安装清单：先在菜单里点
“停止”，再点“退出 Mouse Keeper”，然后把 `/Applications/Mouse Keeper.app`
拖到废纸篓即可。需要彻底清理时再删除状态目录：

```sh
rm -rf ~/Library/Application\ Support/mouse-keeper
```

通过 `install.sh` 安装的版本，`uninstall` 会：

1. 停止正在运行的 daemon
2. 停止并删除 `install.sh` 安装的菜单栏 App
3. 删除 `install.sh` 安装的 CLI（开发构建 `.build/...` 不会被删除）
4. 删除 `~/Library/Application Support/mouse-keeper/`（配置、pid、状态、日志）

使用 `--keep-state` 可以在卸载时保留配置、日志和状态目录，只停止 daemon 并删除
CLI 与 App：

```sh
mouse-keeper uninstall --yes --keep-state
```

macOS 不会允许程序自动撤销「辅助功能」授权，需要手动到
**系统设置 → 隐私与安全性 → 辅助功能** 中移除 `mouse-keeper` / `Mouse Keeper.app`。

## 开发

```sh
make build     # swift build -c release（CLI + 菜单栏 App）
make test      # 完整本地测试，包含真实光标 nudge
make test-ci   # PR CI 使用的确定性测试
make app       # 生成 dist/Mouse Keeper.app（当前架构，开发用 CLI 软链接）
make run-app   # make app 后打开 dist/Mouse Keeper.app
make dmg       # 生成 Universal dist/mouse-keeper-<version>.dmg
```

完整本地测试会真实移动光标，需要在 GUI 会话中运行。`make test-ci` 只显式跳过
真实光标 nudge 这一段，仍会检查配置、daemon 生命周期、静默时段抑制、状态、
本地化、版本一致性和空闲调度。

图标是脚本绘制的，可随时重新生成：

```sh
./scripts/make-icon.sh
# 生成 build/AppIcon.icns 和 build/AppIcon-1024.png
```

smoke test 会采样光标位置；如果测试期间你移动了鼠标，nudge 检查会显示
`skipped`（daemon 正确地没有打扰活跃用户），而不是误报失败。
测试通过 `MOUSE_KEEPER_STATE_DIR` 使用临时状态目录，不会改动你的真实配置和 daemon。

项目结构：

```
Sources/MouseKeeperCore/    # 鼠标控制、空闲判断、进程/状态文件、daemon
Sources/MouseKeeperCLI/     # mouse-keeper 命令行入口
Sources/MouseKeeperBar/     # 纯菜单栏 App（只调用 CLI，不依赖 Core）
Resources/Info.plist        # App bundle 配置（LSUIElement 等）
Resources/en.lproj/         # 英文界面文案
Resources/zh-Hans.lproj/    # 简体中文界面文案
scripts/build-app.sh        # 组装、签名 .app
scripts/build-universal.sh  # 生成 arm64 + x86_64 二进制
scripts/build-dmg.sh        # 生成 Universal、自包含 DMG
scripts/make-appcast.sh     # 为 DMG 生成带签名的 Sparkle appcast
scripts/release.sh          # 准备发布分支/PR，再给合并后的 master 打 tag
scripts/make-icon.sh        # 由 make-icon.swift 生成 .icns
install.sh                  # 安装 / 申请权限 / 安装 App / 卸载
tests/                      # 确定性、本地化、Sparkle、smoke 测试
```

## 贡献

见 [CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md)。PR CI 必须通过；修改界面文案时
必须同时更新 `en` 和 `zh-Hans`。

## 发版

见 [docs/RELEASING.zh-CN.md](docs/RELEASING.zh-CN.md)。发版通过短命的
`release/X.Y.Z` 分支和 Pull Request 完成；合并后推送 `X.Y.Z` tag，GitHub
Actions 会构建 Universal DMG、生成带签名的 `appcast.xml`，并随 GitHub Release
一起发布。tag 必须指向 `master` 上的提交，且发版文档、tag、CLI 版本和
Info.plist 版本一致。固定更新源为
`https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`。

## 许可证

[MIT](LICENSE)
