# mouse-keeper 发版流程

[English](RELEASING.md) | 简体中文

发版由 tag 驱动。推送 `X.Y.Z` tag 后，workflow 会构建 Universal DMG 并创建
GitHub Release；前提是对应版本的中英双语发版文档已经在 `master` 上，tag 指向
`master` 上的提交，且 tag、CLI 版本和 Info.plist 版本完全一致。

每次发版都通过短命的 `release/X.Y.Z` 分支和 Pull Request 完成，不会直接 push
`master`。

## 版本号和 tag 格式

- 使用 `X.Y.Z`，不加 `v`（例如 `0.3.0`）。
- tag 必须等于：
  - `Sources/MouseKeeperCLI/CLI.swift` 里的 `CLI.version`；
  - `Resources/Info.plist` 里的 `CFBundleShortVersionString`。
- `CFBundleVersion` 是独立的构建号，由发版脚本自动加一。
- 旧 tag `0.0.1`–`0.2.0` 不补发 Release，不要把旧 tag 推到 GitHub。

## 1. 写发版文档

复制模板：

```sh
cp docs/releases/TEMPLATE.md docs/releases/0.3.0.md
```

填写英文和简体中文两部分。GitHub Release 正文就是这份文件，workflow 会自动
追加 SHA256 区块。

不需要先在 `master` 上提交这份文档。发版脚本会把它和版本号一起提交到发布分支。

## 2. 准备发布分支

```sh
./scripts/release.sh 0.3.0
```

脚本会：

1. 要求当前在 `master`，且工作区干净（只允许
   `docs/releases/0.3.0.md` 有改动）；
2. 检查 `origin/master` 的版本低于 `0.3.0`，并确认分支和 tag 都不存在；
3. 从 `origin/master` 创建 `release/0.3.0`；
4. 更新 `CLI.version`、`CFBundleShortVersionString`，并把
   `CFBundleVersion` 加一；
5. 运行 `tests/version.sh`、`make test` 和 `make dmg`；
6. 提交 `Release 0.3.0`，包含发版文档和版本文件。

如果提交前的步骤失败，脚本会恢复版本文件、切回 `master`，并删除空的发布分支；
发版文档会保留。

需要同时推送分支并创建 PR：

```sh
./scripts/release.sh 0.3.0 --push
```

这需要已登录的 `gh` CLI。PR 目标分支是 `master`，标题为 `Release 0.3.0`，
正文使用发版文档。

不传 `--push` 时，脚本会打印：

```sh
git push -u origin release/0.3.0
gh pr create --base master --head release/0.3.0 \
  --title "Release 0.3.0" --body-file docs/releases/0.3.0.md
```

## 3. 合并发布 PR

等待 required check `test` 通过。用 **squash** 或 **rebase** 合并
（`master` ruleset 只允许这两种方式，不允许 merge commit），然后删除发布分支。

此时不要打 tag。tag 必须指向 `master` 上的合并提交，而不是发布分支。

## 4. 给合并后的提交打 tag

```sh
./scripts/release.sh 0.3.0 --tag --push
```

tag 阶段会：

1. 要求工作区干净；
2. 拉取 `origin/master`，并 fast-forward 本地 `master`；如果本地 `master`
   已分叉或领先，则拒绝打 tag；
3. 确认两个版本号都等于 `0.3.0`，且发版文档已经在 `master` 上；
4. 在合并提交上创建 annotated tag `0.3.0`；
5. 只推送这个 tag。

不传 `--push` 时，脚本只在本地创建 tag，并打印：

```sh
git push origin 0.3.0
```

不要在 PR 合并前打 tag。`master` 上仍是旧版本或缺少发版文档时，脚本会拒绝执行。

## 5. GitHub Actions

推送 tag 后，`.github/workflows/release.yml` 会在 `macos-15` 上：

1. 以完整历史 checkout tag；
2. 校验 tag 指向的提交是 `origin/master` 的祖先；未合并分支上的 tag 会失败；
3. 校验 tag 格式；
4. 运行 `tests/version.sh`，tag 与版本号不一致则失败；
5. 要求 `docs/releases/<version>.md` 存在；
6. 运行 `make test-ci`；
7. 运行 `make dmg`（Universal `arm64` + `x86_64`）；
8. 下载固定版本的 Sparkle 2.10.1 工具并校验 SHA256，运行
   `scripts/make-appcast.sh` 生成带签名的 `dist/appcast.xml`；
9. 生成 `dist/SHA256SUMS`；
10. 创建或更新 GitHub Release，正文使用发版文档，并上传 DMG、校验和与
    appcast。

发布本身只需要 `GITHUB_TOKEN` 的 `contents: write` 权限。额外的仓库 secret
只有用于签名 appcast 的 `SPARKLE_PRIVATE_KEY`；不需要个人 token、签名证书或
公证密钥。

## Sparkle 更新密钥

App 每天检查一次
`https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`，
并用 `Resources/Info.plist` 里的 EdDSA 公钥（`SUPublicEDKey`）验证更新包。
对应的私钥只保存在仓库 secret `SPARKLE_PRIVATE_KEY` 中；不要提交私钥，也不要
通过命令行参数传递。

用 Sparkle 工具生成一次密钥对：

```sh
generate_keys                 # 私钥保存到登录钥匙串
generate_keys -p              # 打印公钥，填入 Info.plist
generate_keys -x /path/to/private-key   # 导出给 CI secret
```

导出路径必须是尚不存在的文件：如果文件已存在，Sparkle 会静默写入空内容。然后
保存私钥：

```sh
gh secret set SPARKLE_PRIVATE_KEY < /path/to/private-key
rm /path/to/private-key
```

需要更换密钥时，生成新密钥对、更新 `SUPublicEDKey`，并在同一次发版中更新
secret。已安装的版本只信任它发布时携带的公钥，所以轮换密钥后需要手动安装一次。

可以用同一套工具在本地测试 appcast 生成：

```sh
SPARKLE_BIN=/path/to/sparkle/bin \
SPARKLE_PRIVATE_KEY_FILE=/path/to/private-key \
    ./scripts/make-appcast.sh 0.4.0
```

脚本要求 `dist/mouse-keeper-<version>.dmg` 已存在，会检查 enclosure 是否已签名，
并在有 `xmllint` 时校验 XML。

## 6. 验证 Release

检查：

- GitHub Release 已创建，tag 正确；
- 标题为 `Mouse Keeper X.Y.Z`；
- 正文包含中英两部分和 SHA256 区块；
- assets 包含 `mouse-keeper-X.Y.Z.dmg`、`SHA256SUMS` 和 `appcast.xml`；
- appcast 包含 `X.Y.Z` 的 `sparkle:shortVersionString`、对应的
  `sparkle:version` 构建号、`sparkle:edSignature`，以及
  `releases/download/X.Y.Z/` 下的 DMG URL；
- 用 `lipo -info` 检查 DMG 内两个 App 二进制，均包含 `arm64` 和 `x86_64`；
- `https://github.com/heruiwoniou/mouse-keeper/releases/latest/download/appcast.xml`
  返回新的 appcast；
- README 的版本 badge 会自动读取 GitHub Releases。

如果 workflow 在创建 Release 前失败，修复后从 Actions 页面重新运行。
如果 Release 已存在但 asset 有误，重新运行会更新正文并覆盖 assets。

第一个包含更新器的版本，仍需要旧版本用户手动安装一次。从该版本开始，
**更新 → 检查更新…** 和每日自动检查都可以直接安装后续版本。Sparkle 重启
App 前，App 会停止 daemon；新版本启动后会重新启动 daemon，避免它继续运行
旧二进制。

## 分支保护

`master` 的 repository ruleset 要求 Pull Request 和 `test` status check。
`X.Y.Z` release tag 由 tag ruleset 保护，禁止删除和强推。

分支保护和 tag 规则是 GitHub 仓库设置，不是 workflow 文件的一部分，只需在
GitHub 上配置一次。

## 签名与公证

App 和 DMG 使用 ad-hoc 签名（`codesign --sign -`），没有 Apple 公证。
用户首次打开可能需要右键 App 选择“打开”；README 和 DMG 安装说明都写了这一点。

由于 App 使用 ad-hoc 签名，更新后辅助功能授权可能失效。更新后可能需要点
**重置授权并重新申请…**，再在系统设置里重新打开开关；包含更新的发版文档应
明确说明。Developer ID 签名和公证可以让更新过程无缝，但这是另一项独立改动，
需要 Apple Developer 凭据和仓库 secrets；没有明确的安全审查，不要直接加进
当前 workflow。

## 手动兜底流程

如果无法使用脚本：

1. `git switch master && git pull --ff-only`；
2. `git switch -c release/X.Y.Z`；
3. 添加 `docs/releases/X.Y.Z.md`，更新两个版本号和构建号；
4. 运行 `make test`、`tests/version.sh` 和 `make dmg`；
5. 提交 `Release X.Y.Z`，推送分支，并向 `master` 创建 Pull Request；
6. PR 合并后，`git switch master && git pull --ff-only`，创建 annotated tag
   `git tag -a X.Y.Z -m "Mouse Keeper X.Y.Z"`，并只推送 tag：
   `git push origin X.Y.Z`。

tag workflow 会自动生成并上传 appcast。如果需要手动发布 Release，用
`scripts/make-appcast.sh` 生成 appcast，把 `dist/appcast.xml` 和 DMG 一起上传，
不要手工修改已有 appcast。不要发布缺少发版文档、版本号不一致、tag 不在
`master` 上，或 appcast 未签名 / 指向错误 DMG 的 Release。
