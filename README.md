# mouse-keeper

macOS 上的“鼠标保活”小工具。启动后运行一个后台 daemon：当鼠标连续 3 分钟没有移动时，
把光标移动 **1 个点** 并立刻复位，幅度尽可能小。

- `mouse-keeper start`：注册并启动后台 daemon（重复执行不会启动多份）
- `mouse-keeper stop`：停止 daemon 并清理运行状态
- `mouse-keeper uninstall`：停止 daemon，删除安装的二进制和状态，形成完整闭环
- 空闲阈值、移动幅度可配置
- 屏幕锁定或按住鼠标键（拖拽中）时自动跳过，不打断操作
- 如果用户恰好在 nudge 期间移动了鼠标，工具不会把光标拉回去

## 要求

- macOS 13 或更高版本
- Swift 6 工具链（Xcode Command Line Tools 即可）

## 安装

```sh
./install.sh
```

安装脚本会依次完成：

1. `swift build -c release`
2. 安装到 `~/.local/bin/mouse-keeper`
3. 记录安装路径（供 `uninstall` 使用）
4. **自动发起 macOS 辅助功能权限申请**（`--no-permission` 可跳过）
5. 打印下一步命令

可用选项：

```sh
PREFIX=/usr/local ./install.sh   # 安装到 /usr/local/bin
./install.sh --start             # 安装后立即启动 daemon
./install.sh --no-permission     # CI/无 GUI 环境：跳过权限申请
./install.sh --uninstall         # 卸载（见下文）
```

如果安装时 daemon 正在运行，脚本会先停止旧实例，安装完成后自动恢复运行，
并保留原来的 `--idle` / `--distance` 配置。
也兼容 `make install`（内部同样调用 `install.sh`）。

## 使用

```sh
mouse-keeper start                 # 默认：空闲 3 分钟，移动 1pt
mouse-keeper start --idle 5m       # 自定义空闲阈值：180 / 30s / 5m / 1h
mouse-keeper start --distance 2    # 自定义移动幅度（默认 1pt，最小 1pt）
mouse-keeper status                # 查看运行状态
mouse-keeper status --json         # 机器可读输出
mouse-keeper restart --idle 3m     # 以新配置重启
mouse-keeper stop                  # 停止 daemon
mouse-keeper uninstall             # 停止并卸载（交互确认）
mouse-keeper doctor                # 路径 / 权限 / 运行状态诊断
```

`start` 之后 daemon 会脱离终端运行，关闭终端或退出当前 shell 都不会影响它；
需要显式执行 `mouse-keeper stop`。它不会开机自启，每次登录后需要 start 一次。

## 权限（安装时自动申请）

光标移动本身**不需要**任何权限，所以 `start` 之后立刻就能看到效果。

但如果你希望 macOS 或聊天/会议软件把这次移动识别为“用户活动”（例如保持在线状态、
重置系统空闲计时器），需要授予「辅助功能」权限。`install.sh` 会自动执行
`mouse-keeper permission` 发起系统授权提示；如果没有弹出提示，到：

**系统设置 → 隐私与安全性 → 辅助功能**

打开运行安装脚本的终端 App（或直接把 `~/.local/bin/mouse-keeper` 加进去）。
之后可执行 `mouse-keeper restart` 让它立即生效。

未授权时工具仍会移动光标（通过 `CGWarpMouseCursorPosition`），只是系统 HID
空闲时间不一定会被重置。`status` 会显示当前权限状态。

### 手动添加权限

如果 `install.sh` 没有弹出提示，或授权后仍显示 `not granted`，可以手动添加：

1. 打开 **系统设置 → 隐私与安全性 → 辅助功能**（如列表不可编辑，先点左下角锁图标解锁）。
2. 在列表中找到运行命令的终端 App（如 **iTerm**、**Terminal**），打开开关。
   如果不在列表中，点列表下方的 `+`，选择
   `/Applications/iTerm.app` 或 `/System/Applications/Utilities/Terminal.app`。
3. 也可以只给本工具授权：点 `+`，在文件选择框按 `Cmd+Shift+G`，输入
   `~/.local/bin/mouse-keeper` 并回车，然后打开；或在 Finder 中按
   `Cmd+Shift+.` 显示隐藏文件，进入 `~/.local/bin` 把 `mouse-keeper` 拖进列表。
4. 完全退出终端（`Cmd+Q`）再重新打开，让权限生效。
5. 重启 daemon 并确认：

```sh
mouse-keeper restart
mouse-keeper status     # 关注 accessibility 是否为 granted
mouse-keeper doctor     # 当前命令进程的权限状态
```

说明：

- 从终端启动的 daemon 通常继承终端 App 的授权，**授权终端即可**，最省事。
- 通过 launchd、SSH 等方式启动时，建议直接给 `mouse-keeper` 二进制授权。
- 重新编译或覆盖安装后，针对二进制本身的授权可能失效；在列表里删除条目后重新添加即可。
- 如果开关是打开的但仍不生效，删除对应条目重新添加，或只重置该 App 的授权：

```sh
tccutil reset Accessibility com.googlecode.iterm2   # iTerm2
tccutil reset Accessibility com.apple.Terminal      # Terminal
```

  不带 bundle id 的 `mouse-keeper` 二进制没有可用的 `tccutil` 标识，只能在系统设置里手动删除。
- macOS 有时会隔一段时间再次弹窗确认，点击 **允许** 即可。

## 工作原理

- daemon 每 0.1–0.5 秒读取一次全局光标位置；位置变化视为用户活动并重置计时器。
- 连续 `--idle` 秒没有移动时触发一次 nudge：
  - 用 warp 把光标移动 1pt，60ms 后 warp 回原位；
  - 如果已获得辅助功能权限，同时发送真实的 `mouseMoved` 事件，让系统空闲计时器也重置。
  - 到达屏幕边缘时会自动换方向；用户中途动鼠标则不会强行复位。
- 用 `flock` 锁文件保证同一时间只有一个 daemon；pid 文件用于停止时精确定位进程。
- 收到 SIGTERM/SIGINT 时清理 pid/state 文件后退出。

## 文件位置

```
~/Library/Application Support/mouse-keeper/
├── daemon.json         # pid、可执行文件路径、启动参数
├── state.json          # 最近活动、nudge 次数、权限状态
├── daemon.lock         # flock 单实例锁
├── mouse-keeper.log    # daemon 日志
└── installed-binary    # install.sh 记录的安装路径
```

`daemon.json` 和 `state.json` 由运行中的 daemon 维护；日志、锁文件和
`installed-binary` 会保留到卸载为止。

## 卸载

以下几种方式等价：

```sh
mouse-keeper uninstall            # 交互确认
mouse-keeper uninstall --yes      # 非交互（脚本/CI）
./install.sh --uninstall
make uninstall
```

非交互环境（stdin 不是终端）必须加 `--yes`，否则会拒绝执行。

`uninstall` 会：

1. 停止正在运行的 daemon
2. 删除 `install.sh` 安装的二进制（开发构建 `.build/...` 不会被删除）
3. 删除 `~/Library/Application Support/mouse-keeper/`（pid、状态、日志）

使用 `--keep-state` 可以在卸载时保留日志和状态目录，只停止 daemon 并删除安装的二进制：

```sh
mouse-keeper uninstall --yes --keep-state
```

macOS 不会允许程序自动撤销「辅助功能」授权，需要手动到
**系统设置 → 隐私与安全性 → 辅助功能** 中移除 `mouse-keeper`。

## 开发

```sh
make build   # swift build -c release
make test    # 构建并运行端到端 smoke test（会短暂启动真实 daemon）
```

smoke test 会采样光标位置；如果测试期间你移动了鼠标，nudge 检查会显示
`skipped`（daemon 正确地没有打扰活跃用户），而不是误报失败。

项目结构：

```
Sources/MouseKeeperCore/   # 鼠标控制、空闲判断、进程/状态文件、daemon
Sources/MouseKeeperCLI/    # mouse-keeper 命令行入口
install.sh                 # 安装 / 申请权限 / 卸载
tests/smoke.sh             # start → nudge → stop 的端到端测试
tests/cursor-position.swift # smoke test 用的光标位置采样器
```
