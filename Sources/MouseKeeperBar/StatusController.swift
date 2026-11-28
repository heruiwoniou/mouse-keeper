import AppKit
import ApplicationServices
import CoreGraphics
import Sparkle

@MainActor
final class StatusController: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let client = CLIClient()
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: self,
        userDriverDelegate: nil
    )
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
            button.setAccessibilityValue(
                L10n.string("status.accessibility.offline")
            )
        }
    }

    func start() {
        guard !started else { return }
        started = true

        // The controller is lazy because its delegate is self. Touch it here so
        // scheduled update checks start at launch, not on the first menu open.
        _ = updaterController

        cliURL = CLIClient.locateCLI()
        if cliURL == nil {
            applyMissingCLI()
        }

        // Sparkle replaces the app bundle; the detached daemon would otherwise
        // keep running the old binary. It was stopped before the relaunch.
        if UpdateDaemonHandoff.consume() {
            runAction(["start"])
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
            menu.addItem(infoItem(L10n.string("cli.missing")))
            menu.addItem(infoItem(L10n.string("cli.missing.help")))
            menu.addItem(.separator())
            menu.addItem(actionItem(
                L10n.string("cli.choose"),
                #selector(chooseCLI)
            ))
            menu.addItem(.separator())
            menu.addItem(updateItem())
            menu.addItem(languageItem())
            menu.addItem(.separator())
            menu.addItem(actionItem(
                L10n.string("app.quit"),
                #selector(quit)
            ))
            return
        }

        if let current = snapshot {
            addStatusSection(current)
            if let lastError {
                menu.addItem(infoItem(
                    L10n.format("status.refresh.failed", shorten(lastError))
                ))
            }

            menu.addItem(.separator())
            menu.addItem(actionItem(
                current.running
                    ? L10n.string("menu.stop")
                    : L10n.string("menu.start"),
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
            menu.addItem(infoItem(L10n.string("status.unavailable")))
            menu.addItem(infoItem(shorten(lastError)))
            menu.addItem(.separator())
            menu.addItem(actionItem(
                L10n.string("menu.reload"),
                #selector(refreshNow)
            ))
            menu.addItem(actionItem(
                L10n.string("cli.choose"),
                #selector(chooseCLI)
            ))
        } else {
            menu.addItem(infoItem(L10n.string("status.loading")))
            menu.addItem(.separator())
            menu.addItem(actionItem(
                L10n.string("menu.reload"),
                #selector(refreshNow)
            ))
            menu.addItem(actionItem(
                L10n.string("cli.choose"),
                #selector(chooseCLI)
            ))
        }

        menu.addItem(.separator())
        menu.addItem(updateItem())
        menu.addItem(languageItem())
        menu.addItem(.separator())
        menu.addItem(actionItem(
            L10n.string("app.quit"),
            #selector(quit)
        ))
    }

    private func addStatusSection(_ current: StatusSnapshot) {
        let quiet = current.running && current.quietActive == true
        let stateText = quiet
            ? L10n.string("status.state.quiet")
            : (current.running
                ? L10n.string("status.state.running")
                : L10n.string("status.state.stopped"))
        menu.addItem(infoItem(L10n.format("status.header", stateText)))

        if current.running {
            if quiet, let window = quietWindow(current) {
                menu.addItem(infoItem(L10n.format(
                    "status.quiet.nudges",
                    current.nudgeCount ?? 0
                )))
                menu.addItem(infoItem(L10n.format(
                    "status.quiet.window",
                    window.displayText,
                    window.end
                )))
            } else {
                let idle = current.idleSeconds.map(durationText) ?? "—"
                menu.addItem(infoItem(L10n.format(
                    "status.idle.nudges",
                    idle,
                    current.nudgeCount ?? 0
                )))
            }
            if let lastNudge = current.lastNudgeAt {
                menu.addItem(infoItem(L10n.format(
                    "status.lastNudge",
                    relativeText(lastNudge)
                )))
            } else {
                menu.addItem(infoItem(
                    L10n.string("status.lastNudge.never")
                ))
            }
            if let note = current.note,
               let text = noteText(note),
               !(quiet && note == "quiet hours")
            {
                menu.addItem(infoItem(L10n.format("status.pause", text)))
            }
        } else {
            menu.addItem(infoItem(L10n.format(
                "status.idle.distance",
                durationText(current.config.idleThreshold),
                numberText(current.config.distance)
            )))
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
                menu.addItem(infoItem(
                    L10n.string("permission.granted.appEvents")
                ))
            } else {
                menu.addItem(infoItem(L10n.string("permission.granted")))
            }
            return
        }

        if serviceTrusted {
            menu.addItem(infoItem(
                L10n.string("permission.granted.daemon")
            ))
            return
        }

        menu.addItem(actionItem(
            L10n.string("permission.request"),
            #selector(requestPermission)
        ))
        menu.addItem(actionItem(
            L10n.string("permission.openSettings"),
            #selector(openAccessibilitySettings)
        ))
        menu.addItem(actionItem(
            L10n.string("permission.reset"),
            #selector(resetPermission)
        ))
        menu.addItem(infoItem(
            L10n.string("permission.note.cursorMoves")
        ))
        menu.addItem(infoItem(
            L10n.string("permission.note.reset")
        ))
    }

    private func idleItem(current: Double) -> NSMenuItem {
        let presets: [(String, Double)] = [
            (L10n.format("idle.preset.minutes", 1), 60),
            (L10n.format("idle.preset.minutes", 3), 180),
            (L10n.format("idle.preset.minutes", 5), 300),
            (L10n.format("idle.preset.minutes", 10), 600),
            (L10n.format("idle.preset.minutes", 15), 900),
            (L10n.format("idle.preset.minutes", 30), 1800),
            (L10n.format("idle.preset.hours", 1), 3600),
        ]

        let item = NSMenuItem(
            title: L10n.format("idle.menu", durationText(current)),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if !presets.contains(where: { abs($0.1 - current) < 0.5 }) {
            submenu.addItem(infoItem(
                L10n.format("common.current", durationText(current))
            ))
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
            title: L10n.format(
                "distance.menu",
                numberText(current)
            ),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if !presets.contains(where: { abs($0.1 - current) < 0.5 }) {
            submenu.addItem(infoItem(
                L10n.format("distance.current", numberText(current))
            ))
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
            title: L10n.format(
                "quiet.menu",
                window?.displayText ?? L10n.string("quiet.off")
            ),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let off = actionItem(
            L10n.string("quiet.off"),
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
            submenu.addItem(infoItem(
                L10n.format("common.current", window.displayText)
            ))
        }

        submenu.addItem(.separator())
        submenu.addItem(actionItem(
            L10n.string("quiet.custom"),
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

    private func updateItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: L10n.string("update.menu"),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        submenu.addItem(actionItem(
            L10n.string("update.check"),
            #selector(checkForUpdates)
        ))

        let automatic = actionItem(
            L10n.string("update.auto"),
            #selector(toggleAutomaticUpdates(_:))
        )
        automatic.state = updaterController.updater
            .automaticallyChecksForUpdates ? .on : .off
        submenu.addItem(automatic)

        item.submenu = submenu
        return item
    }

    private func languageItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: L10n.string("language.menu"),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let options: [(String, AppLanguage)] = [
            (L10n.string("language.system"), .system),
            (L10n.string("language.english"), .english),
            (L10n.string("language.chinese"), .simplifiedChinese),
        ]
        for (title, language) in options {
            let option = actionItem(
                title,
                #selector(setLanguage(_:)),
                representedObject: language.rawValue
            )
            if AppLanguage.current == language {
                option.state = .on
            }
            submenu.addItem(option)
        }

        item.submenu = submenu
        return item
    }

    private func moreItem(_ current: StatusSnapshot) -> NSMenuItem {
        let item = NSMenuItem(
            title: L10n.string("menu.more"),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let logItem = actionItem(
            L10n.string("menu.openLog"),
            #selector(openLog)
        )
        if let path = current.logFile,
           !FileManager.default.fileExists(atPath: path)
        {
            logItem.isEnabled = false
        }
        submenu.addItem(logItem)

        let folderItem = actionItem(
            L10n.string("menu.openStateFolder"),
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
            L10n.string("cli.choose"),
            #selector(chooseCLI)
        ))
        submenu.addItem(actionItem(
            L10n.string("menu.reloadStatus"),
            #selector(refreshNow)
        ))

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

    @objc private func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        let updater = updaterController.updater
        updater.automaticallyChecksForUpdates.toggle()
        sender.state = updater.automaticallyChecksForUpdates ? .on : .off
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let language = AppLanguage(rawValue: raw)
        else {
            return
        }
        AppLanguage.set(language)
        updateStatusItem()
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
        alert.messageText = L10n.string("permission.reset.title")
        alert.informativeText = L10n.string("permission.reset.message")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string("permission.reset.confirm"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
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
                title: L10n.string("error.log.unknown.title"),
                message: L10n.string("error.log.unknown.message")
            )
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            showError(
                title: L10n.string("error.log.missing.title"),
                message: L10n.string("error.log.missing.message")
            )
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func openStateFolder() {
        guard let path = snapshot?.stateDirectory else {
            showError(
                title: L10n.string("error.state.unknown.title"),
                message: L10n.string("error.state.unknown.message")
            )
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            showError(
                title: L10n.string("error.state.missing.title"),
                message: L10n.string("error.state.missing.message")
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
        panel.title = L10n.string("cli.choose.title")
        panel.message = L10n.string("cli.choose.message")
        panel.prompt = L10n.string("common.choose")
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
                title: L10n.string("error.file.unusable.title"),
                message: L10n.string("error.file.unusable.message")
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
                        title: L10n.string("error.action.failed.title"),
                        message: text.isEmpty
                            ? L10n.format(
                                "error.cli.exit",
                                Int32(result.status)
                            )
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
            lastError = L10n.string("cli.missing")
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
            quiet
                ? L10n.string("status.state.quiet")
                : (running
                    ? L10n.string("status.state.running")
                    : L10n.string("status.state.stopped"))
        )

        if let lastError {
            button.toolTip = L10n.format("tooltip.error", shorten(lastError))
        } else if let snapshot {
            if snapshot.running {
                if quiet,
                   let window = quietWindow(snapshot)
                {
                    button.toolTip = L10n.format(
                        "tooltip.quiet",
                        window.end
                    )
                } else {
                    let idle = snapshot.idleSeconds.map(durationText) ?? "—"
                    button.toolTip = L10n.format("tooltip.running", idle)
                }
            } else {
                button.toolTip = L10n.format(
                    "tooltip.stopped",
                    durationText(snapshot.config.idleThreshold)
                )
            }
        } else {
            button.toolTip = "Mouse Keeper"
        }
    }

    private func applyMissingCLI() {
        snapshot = nil
        lastError = L10n.string("cli.missing")
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.image(running: false)
        button.appearsDisabled = false
        button.toolTip = L10n.string("tooltip.missingCLI")
        button.setAccessibilityValue(
            L10n.string("status.accessibility.offline")
        )
    }

    // MARK: - Presentation

    private func showMissingCLI() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.string("cli.missing")
        alert.informativeText = L10n.string("error.missingCLI.message")
        alert.addButton(withTitle: L10n.string("cli.choose.button"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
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
        alert.addButton(withTitle: L10n.string("common.ok"))
        alert.runModal()
    }

    // MARK: - Formatting

    private func durationText(_ seconds: Double) -> String {
        let value = max(0, seconds)
        if value < 1 {
            return L10n.string("duration.lessThanSecond")
        }
        if value < 60 {
            return L10n.format("duration.seconds", Int(value.rounded()))
        }

        let total = Int(value.rounded())
        if total < 3600 {
            let minutes = total / 60
            let seconds = total % 60
            return seconds == 0
                ? L10n.format("duration.minutes", minutes)
                : L10n.format(
                    "duration.minutesSeconds",
                    minutes,
                    seconds
                )
        }

        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return minutes == 0
            ? L10n.format("duration.hours", hours)
            : L10n.format("duration.hoursMinutes", hours, minutes)
    }

    private func relativeText(_ date: Date) -> String {
        let delta = max(0, Date().timeIntervalSince(date))
        if delta < 5 {
            return L10n.string("relative.justNow")
        }
        if delta < 60 {
            return L10n.format("relative.secondsAgo", Int(delta))
        }
        return L10n.format("relative.ago", durationText(delta))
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
            return L10n.string("note.screenLocked")
        case "display asleep":
            return L10n.string("note.displayAsleep")
        case "quiet hours":
            return L10n.string("note.quietHours")
        case "mouse button held":
            return L10n.string("note.mouseButtonHeld")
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

extension StatusController: SPUUpdaterDelegate {
    /// Called after an update is installed and before Sparkle relaunches the
    /// app. Stop the daemon now so the relaunched app can start the new
    /// binary instead of leaving the old one running indefinitely.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        guard snapshot?.running == true, let cli = cliURL else { return }
        UpdateDaemonHandoff.markNeeded()
        _ = client.run(cli, ["stop"], captureStandardError: false)
    }
}
