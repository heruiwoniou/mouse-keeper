# 为 mouse-keeper 做贡献

[English](CONTRIBUTING.md) | 简体中文

感谢你帮助改进 mouse-keeper。本文说明开发流程、测试、本地化规则和发版文档要求。

## 报告 Bug

请提供：

- macOS 版本和 Mac 架构（Apple Silicon 或 Intel）；
- 安装方式（install.sh 或 DMG）；
- 具体命令或菜单操作；
- `mouse-keeper status --json` 和相关日志
  （`~/Library/Application Support/mouse-keeper/mouse-keeper.log`）；
- 辅助功能授权给了 App、daemon 还是终端。

发布日志前请删除个人路径和其他敏感信息。

## 功能建议

先说明要解决的问题，再说明期望行为。请保持范围聚焦，并遵守项目的两层设计：
CLI 负责实际功能，菜单栏 App 只调用 CLI。

## 开发环境

要求：

- macOS 13+
- Swift 6 工具链（Xcode Command Line Tools 即可）

构建和测试：

```sh
make build     # release 构建 CLI 和菜单栏 App
make test      # 完整本地测试，包含真实光标 nudge
make test-ci   # CI 使用的确定性测试
make app       # 在 dist/ 生成开发用 App
make dmg       # 在 dist/ 生成 Universal DMG
```

`make test` 会真实移动光标，需要 GUI 会话。`make test-ci` 只对真实光标 nudge
这一段打印显式跳过；配置、daemon 生命周期、静默时段抑制、状态、空闲调度、
本地化和版本一致性仍会检查。不要扩大 CI 的跳过范围。

smoke test 使用临时 `MOUSE_KEEPER_STATE_DIR`，不会改动真实设置。

## Pull Request

1. Fork 仓库并创建聚焦的分支。
2. 每个提交只做一件逻辑上的事，提交标题使用英文祈使句。
3. 行为变化必须补测试。
4. 用户文档变化时，同时更新两个 README 或两个贡献/发版文档。
5. 推送前本地运行 `make test` 和 `make test-ci`。
6. 创建 PR，说明问题、改动和已运行的测试。
7. `Tests` workflow 必须通过；分支保护会要求它通过后才能合并。

保持改动小。新增第三方运行时依赖前请先讨论。菜单栏 target 不能链接
`MouseKeeperCore`，只能通过文档化的 CLI 和 JSON 控制 daemon。

## 本地化

菜单栏 App 只提供两种本地化：

- `Resources/en.lproj/Localizable.strings`
- `Resources/zh-Hans.lproj/Localizable.strings`

规则：

- 两个文件必须添加相同的 key。
- 格式占位符（`%@`、`%ld`、`%d`、`%.0f`）的种类和顺序必须一致。
- 使用 `L10n.string` 或 `L10n.format`，不要拼接翻译片段。
- `Sources/MouseKeeperBar` 中不能残留中文字符串字面量。
- CLI 输出和 JSON 字段保持英文。CLI 是稳定的脚本接口，不做本地化 UI。

运行：

```sh
swiftc -O -parse-as-library tests/localization.swift -o /tmp/localization-test
/tmp/localization-test "$PWD"
rg -n '"[^"]*[\p{Han}][^"]*"' Sources/MouseKeeperBar
```

最后一条命令必须没有输出。

## 发版文档

每个发布 tag 都必须先有 `docs/releases/<version>.md`，中英双语。把它加在
`release/<version>` 分支上，通过发版 PR 合并；不要直接提交到 `master`。
从 `docs/releases/TEMPLATE.md` 开始写。tag 会在合并后的 `master` 提交上创建；
文件缺失，或 tag、CLI 版本、Info.plist 版本不一致时，release workflow 会失败。

完整流程见 [docs/RELEASING.zh-CN.md](docs/RELEASING.zh-CN.md)。

## 代码风格

- Swift 6、SwiftPM、AppKit；不新增运行时依赖。
- 优先小而聚焦的类型和明确的命名。
- 空闲计时使用单调时钟（`ProcessInfo.systemUptime`）；墙钟只用于静默时段和
  休眠检测。
- 保持 `status --json` 向后兼容；新增字段，不重命名已有字段。
- 保持 App 只通过 CLI 交互的低耦合设计。

## 安全

不要提交凭据、token、签名证书、公证密钥或个人数据。安全问题请私下联系维护者，
不要在公开 issue 中贴出利用细节。

## 许可证

提交贡献即表示你同意按 [LICENSE](LICENSE) 中的 MIT 许可证授权你的贡献。
