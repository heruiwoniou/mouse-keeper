import AppKit
import ApplicationServices
import CoreGraphics

@MainActor
final class StatusController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let client = CLIClient()
    private let workQueue = DispatchQueue(
        label: "com.heruiwoniou.mouse-keeper-bar.cli",
        qos: .utility
    )

    private var pollTimer: Timer?
    private var cliURL: URL?
    private var snapshot: StatusSnapshot?
    private var lastError: String?
    private var refreshInFlight = false
    private var refreshAgain = false
    private var started = false
    private var lastObservedNudgeCount: Int?
    private var lastObservedNudgeAt: Date?

    override init() {
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength
        )
        super.init()

        menu.autoenablesItems = false
        if let button = statusItem.button {
            button.image = StatusIcon.image(running: false)
            button.imagePosition = .imageOnly
            button.appearsDisabled = false
            button.toolTip = "Mouse Keeper"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Mouse Keeper")
            button.setAccessibilityValue("未连接")
        }
    }

    func start() {
        guard !started else { return }
        started = true

        cliURL = CLIClient.locateCLI()
        if cliURL == nil {
            applyMissingCLI()
        }

        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.requestRefresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        requestRefresh()
    }

    // MARK: - Menu

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        requestRefresh()
        presentMenu()
    }

    /// Used by `--show-menu` for local visual checks.
    func showMenu() {
        requestRefresh()
        presentMenu()
    }

    /// Let NSStatusItem position the menu. Pop-up context menus place
    /// themselves at the mouse location, which overlaps the menu bar; a
    /// temporary status-item menu opens below it with the native alignment.
    private func presentMenu() {
        buildMenu()
        guard let button = statusItem.button else { return }
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() {
        menu.removeAllItems()

        guard cliURL != nil else {
            menu.addItem(infoItem("未找到 mouse-keeper 命令"))
            menu.addItem(infoItem("请重新安装 App，或选择 mouse-keeper 命令"))
            menu.addItem(.separator())
            menu.addItem(actionItem(
                "选择 mouse-keeper 命令…",
                #selector(chooseCLI)
            ))
            menu.addItem(.separator())
            menu.addItem(actionItem("退出 Mouse Keeper", #selector(quit)))
            return
        }

        if let current = snapshot {
            addStatusSection(current)
            if let lastError {
                menu.addItem(infoItem("状态刷新失败：\(shorten(lastError))"))
            }

            menu.addItem(.separator())
            menu.addItem(actionItem(
                current.running ? "停止" : "启动",
                current.running
                    ? #selector(stopDaemon)
                    : #selector(startDaemon)
            ))

            menu.addItem(.separator())
            menu.addItem(idleItem(current: current.config.idleThreshold))
            menu.addItem(distanceItem(current: current.config.distance))
            menu.addItem(quietItem(current: current))

            menu.addItem(.separator())
            addPermissionItems(current)

            menu.addItem(.separator())
            menu.addItem(moreItem(current))
        } else if let lastError {
            menu.addItem(infoItem("无法读取 Mouse Keeper 状态"))
            menu.addItem(infoItem(shorten(lastError)))
            menu.addItem(.separator())
            menu.addItem(actionItem("重新加载", #selector(refreshNow)))
            menu.addItem(actionItem(
                "选择 mouse-keeper 命令…",
                #selector(chooseCLI)
            ))
        } else {
            menu.addItem(infoItem("正在读取 Mouse Keeper 状态…"))
            menu.addItem(.separator())
            menu.addItem(actionItem("重新加载", #selector(refreshNow)))
            menu.addItem(actionItem(
                "选择 mouse-keeper 命令…",
                #selector(chooseCLI)
            ))
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("退出 Mouse Keeper", #selector(quit)))
    }

    private func addStatusSection(_ current: StatusSnapshot) {
        let quiet = current.running && current.quietActive == true
        let stateText = quiet ? "静默中" : (current.running ? "运行中" : "已停止")
        menu.addItem(infoItem("Mouse Keeper · \(stateText)"))

        if current.running {
            if quiet, let window = quietWindow(current) {
                menu.addItem(infoItem(
                    "静默中 · 已 nudge \(current.nudgeCount ?? 0) 次"
                ))
                menu.addItem(infoItem(
                    "时段 \(window.displayText) · \(window.end) 恢复"
                ))
            } else {
                let idle = current.idleSeconds.map(durationText) ?? "—"
                menu.addItem(infoItem(
                    "空闲 \(idle) · 已 nudge \(current.nudgeCount ?? 0) 次"
                ))
            }
            if let lastNudge = current.lastNudgeAt {
                menu.addItem(infoItem(
                    "上次 nudge：\(relativeText(lastNudge))"
                ))
            } else {
                menu.addItem(infoItem("上次 nudge：从未"))
            }
            if let note = current.note,
               let text = noteText(note),
               !(quiet && note == "quiet hours")
            {
                menu.addItem(infoItem("暂停：\(text)"))
            }
        } else {
            menu.addItem(infoItem(
                "空闲 \(durationText(current.config.idleThreshold)) · "
                    + "移动 \(numberText(current.config.distance)) pt"
            ))
        }
    }

    private func addPermissionItems(_ current: StatusSnapshot) {
        // Accessibility is granted per executable. The user usually grants the
        // menu bar app, while the detached daemon is a different executable and
        // may still report false. The app therefore checks its own permission
        // and, when it is trusted, posts an activity event after each nudge.
        let appTrusted = AXIsProcessTrusted()
        let cliTrusted = current.accessibilityTrusted ?? false
        let daemonTrusted = current.daemonAccessibilityTrusted ?? false
        let serviceTrusted = cliTrusted || daemonTrusted

        if appTrusted {
            if current.running, !serviceTrusted {
                menu.addItem(infoItem("辅助功能：已授权（App 代发活动事件）"))
            } else {
                menu.addItem(infoItem("辅助功能：已授权"))
            }
            return
        }

        if serviceTrusted {
            menu.addItem(infoItem("辅助功能：已授权（daemon）"))
            return
        }

        menu.addItem(actionItem(
            "辅助功能：未授权，点击申请…",
            #selector(requestPermission)
        ))
        menu.addItem(actionItem(
            "打开辅助功能设置…",
            #selector(openAccessibilitySettings)
        ))
        menu.addItem(actionItem(
            "重置授权并重新申请…",
            #selector(resetPermission)
        ))
        menu.addItem(infoItem("未授权时光标仍会移动，系统空闲可能不重置"))
        menu.addItem(infoItem("如果列表里已勾选但仍显示未授权，先重置"))
    }

    private func idleItem(current: Double) -> NSMenuItem {
        let presets: [(String, Double)] = [
            ("1 分钟", 60),
            ("3 分钟", 180),
            ("5 分钟", 300),
            ("10 分钟", 600),
            ("15 分钟", 900),
            ("30 分钟", 1800),
            ("1 小时", 3600),
        ]

        let item = NSMenuItem(
            title: "空闲时间：\(durationText(current))",
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if !presets.contains(where: { abs($0.1 - current) < 0.5 }) {
            submenu.addItem(infoItem("当前：\(durationText(current))"))
            submenu.addItem(.separator())
        }

        for (title, seconds) in presets {
            let preset = actionItem(
                title,
                #selector(setIdle(_:)),
                representedObject: seconds
            )
            if abs(seconds - current) < 0.5 {
                preset.state = .on
            }
            submenu.addItem(preset)
        }

        item.submenu = submenu
        return item
    }

    private func distanceItem(current: Double) -> NSMenuItem {
        let presets: [(String, Double)] = [
            ("1 pt", 1),
            ("2 pt", 2),
            ("3 pt", 3),
            ("5 pt", 5),
        ]

        let item = NSMenuItem(
            title: "移动幅度：\(numberText(current)) pt",
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if !presets.contains(where: { abs($0.1 - current) < 0.5 }) {
            submenu.addItem(infoItem("当前：\(numberText(current)) pt"))
            submenu.addItem(.separator())
        }

        for (title, distance) in presets {
            let preset = actionItem(
                title,
                #selector(setDistance(_:)),
                representedObject: distance
            )
            if abs(distance - current) < 0.5 {
                preset.state = .on
            }
            submenu.addItem(preset)
        }

        item.submenu = submenu
        return item
    }

    private func quietItem(current: StatusSnapshot) -> NSMenuItem {
        let window = quietWindow(current)
        let item = NSMenuItem(
            title: "静默时段：\(window?.displayText ?? "关闭")",
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let off = actionItem(
            "关闭",
            #selector(setQuietPreset(_:)),
            representedObject: "off"
        )
        if window == nil {
            off.state = .on
        }
        submenu.addItem(off)
        submenu.addItem(.separator())

        let presets: [(String, String)] = [
            ("23:00–07:00", "23:00-07:00"),
            ("22:00–08:00", "22:00-08:00"),
            ("11:30–13:30", "11:30-13:30"),
            ("12:00–14:00", "12:00-14:00"),
        ]
        for (label, raw) in presets {
            let preset = actionItem(
                label,
                #selector(setQuietPreset(_:)),
                representedObject: raw
            )
            if quietMatches(window, raw: raw) {
                preset.state = .on
            }
            submenu.addItem(preset)
        }

        if let window, !presets.contains(where: { quietMatches(window, raw: $0.1) }) {
            submenu.addItem(.separator())
            submenu.addItem(infoItem("当前：\(window.displayText)"))
        }

        submenu.addItem(.separator())
        submenu.addItem(actionItem(
            "自定义…",
            #selector(customQuietHours)
        ))

        item.submenu = submenu
        return item
    }

    private func quietWindow(_ current: StatusSnapshot) -> QuietWindow? {
        current.quietHours ?? current.config.quietHours
    }

    private func quietMatches(_ window: QuietWindow?, raw: String) -> Bool {
        guard let window else { return false }
        let parts = raw.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return false }
        return window.startTime?.text == String(parts[0])
            && window.endTime?.text == String(parts[1])
    }

    private func moreItem(_ current: StatusSnapshot) -> NSMenuItem {
        let item = NSMenuItem(
            title: "更多",
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let logItem = actionItem("打开日志", #selector(openLog))
        if let path = current.logFile,
           !FileManager.default.fileExists(atPath: path)
        {
            logItem.isEnabled = false
        }
        submenu.addItem(logItem)

        let folderItem = actionItem(
            "打开状态文件夹",
            #selector(openStateFolder)
        )
        if let path = current.stateDirectory,
           !FileManager.default.fileExists(atPath: path)
        {
            folderItem.isEnabled = false
        }
        submenu.addItem(folderItem)

        submenu.addItem(.separator())
        submenu.addItem(actionItem(
            "选择 mouse-keeper 命令…",
            #selector(chooseCLI)
        ))
        submenu.addItem(actionItem("重新加载状态", #selector(refreshNow)))

        item.submenu = submenu
        return item
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: nil,
            keyEquivalent: ""
        )
        item.isEnabled = false
        return item
    }

    private func actionItem(
        _ title: String,
        _ selector: Selector,
        representedObject: Any? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: selector,
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = representedObject
        return item
    }

    // MARK: - Actions

    @objc private func startDaemon() {
        runAction(["start"])
    }

    @objc private func stopDaemon() {
        runAction(["stop"])
    }

    @objc private func setIdle(_ sender: NSMenuItem) {
        guard let seconds = (sender.representedObject as? NSNumber)?
            .doubleValue
        else {
            return
        }
        runAction([
            "config", "set", "--idle", "\(numberText(seconds))s",
        ])
    }

    @objc private func setDistance(_ sender: NSMenuItem) {
        guard let distance = (sender.representedObject as? NSNumber)?
            .doubleValue
        else {
            return
        }
        runAction([
            "config", "set", "--distance", numberText(distance),
        ])
    }

    @objc private func setQuietPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        runAction(["config", "set", "--quiet", raw])
    }

    @objc private func customQuietHours() {
        guard let window = QuietHoursPrompt.run(
            current: snapshot?.quietHours ?? snapshot?.config.quietHours
        ) else {
            return
        }
        runAction([
            "config", "set", "--quiet", "\(window.start)-\(window.end)",
        ])
    }

    @objc private func requestPermission() {
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        requestRefresh(force: true)
    }

    /// Ad-hoc signatures change on every rebuild, so macOS can keep an old,
    /// checked TCC entry that no longer matches the app. Reset it and ask again.
    @objc private func resetPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "重置辅助功能授权？"
        alert.informativeText = "这会从系统设置中移除 Mouse Keeper 的旧授权，"
            + "然后重新发起申请。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "重置并申请")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = [
            "reset", "Accessibility",
            Bundle.main.bundleIdentifier ?? "com.heruiwoniou.mouse-keeper",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()

        requestPermission()
        openAccessibilitySettings()
    }

    @objc private func openAccessibilitySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:"
                + "com.apple.preference.security?Privacy_Accessibility"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func openLog() {
        guard let path = snapshot?.logFile else {
            showError(
                title: "日志路径未知",
                message: "还没有读取到 daemon 状态，请稍后再试。"
            )
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            showError(
                title: "日志尚未生成",
                message: "启动一次 daemon 后再试。"
            )
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func openStateFolder() {
        guard let path = snapshot?.stateDirectory else {
            showError(
                title: "状态目录未知",
                message: "还没有读取到 daemon 状态，请稍后再试。"
            )
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            showError(
                title: "状态目录不存在",
                message: "请先启动一次 Mouse Keeper。"
            )
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func refreshNow() {
        requestRefresh(force: true)
    }

    @objc private func chooseCLI() {
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.title = "选择 mouse-keeper 命令"
        panel.message = "选择 mouse-keeper 可执行文件"
        panel.prompt = "选择"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true

        if let cli = cliURL {
            panel.directoryURL = cli.deletingLastPathComponent()
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let local = home.appendingPathComponent(".local/bin")
            panel.directoryURL = FileManager.default.fileExists(
                atPath: local.path
            ) ? local : home
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            showError(
                title: "无法使用该文件",
                message: "请选择一个可执行的 mouse-keeper 命令。"
            )
            return
        }

        UserDefaults.standard.set(
            url.path,
            forKey: CLIClient.cliPathDefaultsKey
        )
        cliURL = url
        snapshot = nil
        lastError = nil
        requestRefresh(force: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - CLI calls

    private func runAction(_ arguments: [String]) {
        guard let cli = cliURL else {
            showMissingCLI()
            return
        }
        let client = self.client
        workQueue.async {
            let result = client.run(
                cli,
                arguments,
                captureStandardError: true
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                if result.status != 0 {
                    let text = result.output.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    self.showError(
                        title: "操作失败",
                        message: text.isEmpty
                            ? "mouse-keeper 返回 \(result.status)"
                            : text
                    )
                }
                self.requestRefresh(force: true)
            }
        }
    }

    private func requestRefresh(force: Bool = false) {
        if cliURL == nil {
            cliURL = CLIClient.locateCLI()
        }
        guard let cli = cliURL else {
            applyMissingCLI()
            return
        }
        if refreshInFlight {
            if force {
                refreshAgain = true
            }
            return
        }

        refreshInFlight = true
        let client = self.client
        workQueue.async {
            let outcome = client.fetchStatus(from: cli)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshInFlight = false
                self.apply(outcome)
                if self.refreshAgain {
                    self.refreshAgain = false
                    self.requestRefresh()
                }
            }
        }
    }

    private func apply(_ outcome: StatusFetch) {
        switch outcome {
        case .success(let value):
            maybePostActivityEvent(for: value)
            snapshot = value
            lastError = nil
        case .failure(let message):
            lastError = message
        case .missingCLI:
            snapshot = nil
            lastError = "未找到 mouse-keeper 命令"
        }
        updateStatusItem()
    }

    /// The daemon can only post a real mouse event when its own executable has
    /// Accessibility permission. When the user granted the menu bar app instead,
    /// the app supplies that event: a zero-delta `.mouseMoved` at the current
    /// position resets macOS' idle timer without moving the cursor.
    private func maybePostActivityEvent(for value: StatusSnapshot) {
        guard value.running else {
            lastObservedNudgeCount = nil
            lastObservedNudgeAt = nil
            return
        }

        let count = value.nudgeCount
        let nudgeAt = value.lastNudgeAt
        let isNewNudge: Bool
        if let count, let previous = lastObservedNudgeCount {
            isNewNudge = count > previous
        } else if let nudgeAt, let previous = lastObservedNudgeAt {
            isNewNudge = nudgeAt > previous
        } else {
            isNewNudge = false
        }
        lastObservedNudgeCount = count
        lastObservedNudgeAt = nudgeAt

        guard isNewNudge else { return }
        // If the daemon itself is trusted it already posted a real event.
        guard value.daemonAccessibilityTrusted != true else { return }
        guard AXIsProcessTrusted() else { return }
        postActivityEvent()
    }

    private func postActivityEvent() {
        guard let location = CGEvent(source: nil)?.location else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: location,
            mouseButton: .left
        ) else {
            return
        }
        event.setIntegerValueField(.mouseEventDeltaX, value: 0)
        event.setIntegerValueField(.mouseEventDeltaY, value: 0)
        event.post(tap: .cghidEventTap)
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }

        let running = snapshot?.running ?? false
        let quiet = running && snapshot?.quietActive == true
        button.image = StatusIcon.image(running: running, quiet: quiet)
        button.appearsDisabled = false
        button.setAccessibilityValue(
            quiet ? "静默中" : (running ? "运行中" : "已停止")
        )

        if let lastError {
            button.toolTip = "Mouse Keeper：\(shorten(lastError))"
        } else if let snapshot {
            if snapshot.running {
                if quiet,
                   let window = quietWindow(snapshot)
                {
                    button.toolTip = "Mouse Keeper 静默中 · \(window.end) 恢复"
                } else {
                    let idle = snapshot.idleSeconds.map(durationText) ?? "—"
                    button.toolTip = "Mouse Keeper 运行中 · 空闲 \(idle)"
                }
            } else {
                button.toolTip = "Mouse Keeper 已停止 · 空闲 "
                    + "\(durationText(snapshot.config.idleThreshold))"
            }
        } else {
            button.toolTip = "Mouse Keeper"
        }
    }

    private func applyMissingCLI() {
        snapshot = nil
        lastError = "未找到 mouse-keeper 命令"
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.image(running: false)
        button.appearsDisabled = false
        button.toolTip = "Mouse Keeper：未找到命令，请先运行 install.sh"
        button.setAccessibilityValue("未连接")
    }

    // MARK: - Presentation

    private func showMissingCLI() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "未找到 mouse-keeper 命令"
        alert.informativeText = "请重新安装 App，"
            + "或手动选择 mouse-keeper 可执行文件。"
        alert.addButton(withTitle: "选择命令…")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            chooseCLI()
        }
    }

    private func showError(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = shorten(message, limit: 2_000)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: - Formatting

    private func durationText(_ seconds: Double) -> String {
        let value = max(0, seconds)
        if value < 1 {
            return "<1s"
        }
        if value < 60 {
            return "\(Int(value.rounded()))s"
        }

        let total = Int(value.rounded())
        if total < 3600 {
            let minutes = total / 60
            let seconds = total % 60
            return seconds == 0
                ? "\(minutes) 分钟"
                : "\(minutes) 分 \(seconds) 秒"
        }

        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return minutes == 0
            ? "\(hours) 小时"
            : "\(hours) 小时 \(minutes) 分"
    }

    private func relativeText(_ date: Date) -> String {
        let delta = max(0, Date().timeIntervalSince(date))
        if delta < 5 {
            return "刚刚"
        }
        if delta < 60 {
            return "\(Int(delta))s 前"
        }
        return "\(durationText(delta))前"
    }

    private func numberText(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }

    private func noteText(_ note: String) -> String? {
        switch note {
        case "screen locked":
            return "屏幕已锁定"
        case "display asleep":
            return "屏幕已休眠"
        case "quiet hours":
            return "静默时段"
        case "mouse button held":
            return "鼠标按键按住中"
        default:
            return note.isEmpty ? nil : note
        }
    }

    private func shorten(_ text: String, limit: Int = 220) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}
