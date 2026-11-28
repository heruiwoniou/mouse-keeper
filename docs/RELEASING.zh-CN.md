# mouse-keeper 发版流程

[English](RELEASING.md) | 简体中文

发版由 tag 驱动。推送 `X.Y.Z` tag 后，workflow 会构建 Universal DMG 并创建
GitHub Release；前提是对应版本的中英双语发版文档已经存在，且 tag、CLI 版本和
Info.plist 版本完全一致。

## 版本号和 tag 格式

- 使用 `X.Y.Z`，不加 `v`（例如 `0.3.0`）。
- tag 必须等于：
  - `Sources/MouseKeeperCLI/CLI.swift` 里的 `CLI.version`；
  - `Resources/Info.plist` 里的 `CFBundleShortVersionString`。
- `CFBundleVersion` 是独立的构建号，由发版脚本自动加一。
- 旧 tag `0.0.1`–`0.2.0` 不补发 Release，不要把旧 tag 推到 GitHub。

## 1. 准备发版文档

复制模板：

```sh
cp docs/releases/TEMPLATE.md docs/releases/0.3.0.md
```

填写英文和简体中文两部分。GitHub Release 正文就是这份文件，workflow 会自动
追加 SHA256 区块。

在打 tag 前提交：

```sh
git add docs/releases/0.3.0.md
git commit -m "docs: add 0.3.0 release notes"
```

## 2. 运行发版脚本

```sh
./scripts/release.sh 0.3.0
```

脚本会：

1. 要求工作区干净，且发版文档已存在；
2. 运行完整本地测试（`make test`，包含真实光标 nudge）；
3. 更新 `CLI.version`、`CFBundleShortVersionString`，并把 `CFBundleVersion` 加一；
4. 构建并验证 Universal DMG；
5. 提交 `Release 0.3.0`；
6. 创建 annotated tag `0.3.0`；
7. 打印准确的推送命令。

如果版本号更新后的步骤失败，脚本会恢复两个版本文件。除非传入 `--push`，
否则不会推送。

需要立即推送时：

```sh
./scripts/release.sh 0.3.0 --push
```

脚本只推送当前分支和新 tag：

```sh
git push origin master
git push origin 0.3.0
```

不会使用 `--follow-tags`，避免把旧 tag 一起推上去触发不必要的 release。

## 3. GitHub Actions

推送 tag 后，`.github/workflows/release.yml` 会在 `macos-15` 上：

1. 校验 tag 格式；
2. 运行 `tests/version.sh`，tag 与版本号不一致则失败；
3. 要求 `docs/releases/<version>.md` 存在；
4. 运行 `make test-ci`；
5. 运行 `make dmg`（Universal `arm64` + `x86_64`）；
6. 生成 `dist/SHA256SUMS`；
7. 创建或更新 GitHub Release，正文使用发版文档，并上传 DMG 和校验和。

只需要 `GITHUB_TOKEN` 的 `contents: write` 权限；不需要个人 token、签名证书或
公证密钥。

## 4. 验证 Release

检查：

- GitHub Release 已创建，tag 正确；
- 标题为 `Mouse Keeper X.Y.Z`；
- 正文包含中英两部分和 SHA256 区块；
- assets 包含 `mouse-keeper-X.Y.Z.dmg` 和 `SHA256SUMS`；
- 用 `lipo -info` 检查 DMG 内两个 App 二进制，均包含 `arm64` 和 `x86_64`；
- README 的版本 badge 会自动读取 GitHub Releases。

如果 workflow 在创建 Release 前失败，修复后从 Actions 页面重新运行。
如果 Release 已存在但 asset 有误，重新运行会更新正文并覆盖 assets。

## 分支保护

在 GitHub 上为 `master` 启用 branch protection 或 ruleset，要求合并前通过
`Tests` workflow。workflow 文件本身不能强制这个设置，需要一次性在仓库设置中完成。

## 签名与公证

App 和 DMG 使用 ad-hoc 签名（`codesign --sign -`），没有 Apple 公证。
用户首次打开可能需要右键 App 选择“打开”；README 和 DMG 安装说明都写了这一点。

加入 Developer ID 签名和公证是另一项独立改动，需要 Apple Developer 凭据和仓库
secrets；没有明确的安全审查，不要直接加进当前 workflow。

## 手动兜底流程

如果无法使用脚本：

1. 运行 `make test`；
2. 更新两个版本号和构建号；
3. 运行 `tests/version.sh`；
4. 运行 `make dmg`；
5. 提交 `Release X.Y.Z`；
6. 创建 annotated tag：`git tag -a X.Y.Z -m "Mouse Keeper X.Y.Z"`；
7. 推送分支，并只推送新 tag。

不要发布缺少发版文档或版本号不一致的 Release。
