#!/usr/bin/env bash
# Build a drag-to-Applications DMG containing a self-contained .app.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$ROOT/Resources/Info.plist")"
OUT="$ROOT/dist/mouse-keeper-$VERSION.dmg"
STAGING=""

usage() {
    cat <<EOF
usage: build-dmg.sh [--output <file>]

Builds a self-contained Mouse Keeper.app (with the CLI embedded in
Contents/Resources) and packages it into a compressed DMG together with an
Applications shortcut. Open the DMG and drag the app onto Applications.

Options:
  --output <file>   Output DMG path (default: dist/mouse-keeper-$VERSION.dmg)
  -h, --help        Show this help
EOF
}

cleanup() {
    if [ -n "$STAGING" ]; then
        rm -rf "$STAGING"
    fi
}
trap cleanup EXIT

while [ $# -gt 0 ]; do
    case "$1" in
        --output)
            [ $# -ge 2 ] || {
                echo "error: --output requires a file path" >&2
                exit 2
            }
            OUT="$2"
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "error: mouse-keeper only supports macOS" >&2
    exit 1
fi
command -v hdiutil >/dev/null 2>&1 || {
    echo "error: hdiutil not found" >&2
    exit 1
}

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/mouse-keeper-dmg.XXXXXX")"

echo "==> building universal app"
"$ROOT/scripts/build-app.sh" --universal --embed-cli --output "$STAGING" >/dev/null

APP="$STAGING/Mouse Keeper.app"
[ -x "$APP/Contents/Resources/mouse-keeper" ] || {
    echo "error: embedded CLI missing from $APP" >&2
    exit 1
}
if [ -L "$APP/Contents/Resources/mouse-keeper" ]; then
    echo "error: embedded CLI is a symlink; DMG must be self-contained" >&2
    exit 1
fi

echo "==> verifying universal slices"
SPARKLE_BINARY="$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"
[ -x "$SPARKLE_BINARY" ] || {
    echo "error: embedded Sparkle.framework is missing from $APP" >&2
    exit 1
}
for binary in \
    "$APP/Contents/MacOS/mouse-keeper-bar" \
    "$APP/Contents/Resources/mouse-keeper" \
    "$SPARKLE_BINARY"
do
    info="$(lipo -info "$binary")"
    case "$info" in
        *arm64*) ;;
        *)
            echo "error: $binary is missing arm64: $info" >&2
            exit 1
            ;;
    esac
    case "$info" in
        *x86_64*) ;;
        *)
            echo "error: $binary is missing x86_64: $info" >&2
            exit 1
            ;;
    esac
    echo "$info"
done

echo "==> verifying app signature"
codesign --verify --deep --strict "$APP"

# The Applications symlink is the drag target inside the mounted DMG.
ln -s /Applications "$STAGING/Applications"

cat >"$STAGING/INSTALL.txt" <<EOF
mouse-keeper $VERSION

Install
  1. Drag Mouse Keeper.app to the Applications folder.
  2. Open Mouse Keeper.app from Applications.
  3. If macOS blocks the first launch, right-click the app and choose Open.

Usage
  - The app lives only in the menu bar; it has no main window or Dock icon.
  - Click the menu bar icon to start/stop the daemon, change the idle
    threshold, change the nudge distance, and set quiet hours.
  - Quiet hours support one HH:mm window per day, for example 23:00-07:00.
    The daemon does not nudge inside the window, and the icon changes to a
    crescent moon.
  - To reset the system idle timer, grant Accessibility to Mouse Keeper.app
    from the menu ("Accessibility: not granted, click to request..."). The
    app then posts an activity event after each nudge.
  - If Accessibility is checked in System Settings but the menu still says
    it is not granted, use "Reset permission and request again...".
  - The app checks for updates daily. Use Updates > Check for Updates... to
    check immediately, or Updates > Automatically Check for Updates to turn
    scheduled checks on or off.
  - Because the app is ad-hoc signed, an update can invalidate Accessibility.
    If the menu reports not granted after an update, reset the permission and
    enable the app again.

Uninstall
  1. Click Stop in the menu bar menu.
  2. Click Quit Mouse Keeper.
  3. Drag Mouse Keeper.app from Applications to the Trash.
  4. Optional: delete ~/Library/Application Support/mouse-keeper to remove
     configuration, state, and logs.

This app embeds the mouse-keeper command line tool; you do not need to run
install.sh separately.
EOF

cat >"$STAGING/安装说明.txt" <<EOF
mouse-keeper $VERSION

安装
  1. 将 Mouse Keeper.app 拖到 Applications（应用程序）文件夹。
  2. 从 Applications 中打开 Mouse Keeper.app。
  3. 首次打开如果被 macOS 拦截，右键点击 App，选择“打开”。

使用
  - App 只显示在菜单栏，没有主窗口，也没有 Dock 图标。
  - 点击菜单栏图标可启动/停止 daemon、调整空闲时间、移动幅度和静默时段。
  - 静默时段支持每天一个 HH:mm 时间窗口，例如 23:00–07:00；
    窗口内 daemon 不 nudge，菜单栏图标会变成月牙。
  - 如需重置系统空闲计时器，请在菜单里点击
    “辅助功能：未授权，点击申请…”，给 Mouse Keeper.app 授权即可；
    App 会在每次 nudge 后代发活动事件。
  - 如果列表里已勾选但仍显示未授权，点“重置授权并重新申请…”。
  - App 默认每天检查一次更新。菜单中的“更新 → 检查更新…”可以立即检查，
    “更新 → 自动检查更新”可以开启或关闭定时检查。
  - App 使用 ad-hoc 签名，更新后辅助功能授权可能失效。如果菜单显示未授权，
    请重置授权并重新申请。
  - 退出 App 不会自动停止 daemon；请先在菜单里点“停止”。

卸载
  1. 在菜单栏菜单里点“停止”。
  2. 点“退出 Mouse Keeper”。
  3. 将 Applications 中的 Mouse Keeper.app 拖到废纸篓。
  4. 可选：删除 ~/Library/Application Support/mouse-keeper
     以清除配置、状态和日志。

本 App 已内嵌 mouse-keeper 命令行工具，无需另外运行 install.sh。
EOF

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"

echo "==> creating DMG"
hdiutil create \
    -volname "Mouse Keeper $VERSION" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "$OUT" >/dev/null

echo "==> verifying DMG"
hdiutil verify "$OUT" >/dev/null

echo ""
echo "$OUT"
