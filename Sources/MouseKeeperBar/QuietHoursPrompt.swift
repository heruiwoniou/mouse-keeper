import AppKit

/// A small modal editor for the daily quiet window. The two fields behave like
/// a fixed `HH:mm` mask: only digits are accepted, the colon is inserted
/// automatically, each segment is range-checked while typing, and Save stays
/// disabled until both times are complete and different.
@MainActor
enum QuietHoursPrompt {
    static func run(current: QuietWindow?) -> QuietWindow? {
        let form = QuietHoursForm(current: current)

        let alert = NSAlert()
        alert.messageText = "自定义静默时段"
        alert.informativeText = "24 小时制。只填数字，冒号会自动补上；"
            + "结束时间早于开始时间表示跨夜。"
        alert.alertStyle = .informational
        alert.accessoryView = form.view
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = "\u{1b}"

        form.attach(alert: alert)
        alert.layout()
        alert.window.initialFirstResponder = form.startField

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }
        return form.result
    }
}

@MainActor
private final class QuietHoursForm: NSObject, NSTextFieldDelegate {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 104))
    let startField = NSTextField()
    let endField = NSTextField()
    private let previewLabel = NSTextField(labelWithString: "预览：—")
    private let errorLabel = NSTextField(labelWithString: "")
    private weak var alert: NSAlert?
    private var isFormatting = false

    init(current: QuietWindow?) {
        super.init()
        configureField(startField, placeholder: "HH:mm")
        configureField(endField, placeholder: "HH:mm")
        startField.delegate = self
        endField.delegate = self
        startField.nextKeyView = endField
        endField.nextKeyView = startField

        if let current {
            startField.stringValue = current.startTime?.text ?? current.start
            endField.stringValue = current.endTime?.text ?? current.end
        }

        let startCaption = captionLabel("从")
        let endCaption = captionLabel("到")
        startCaption.frame = NSRect(x: 0, y: 71, width: 24, height: 20)
        startField.frame = NSRect(x: 28, y: 67, width: 100, height: 24)
        endCaption.frame = NSRect(x: 148, y: 71, width: 24, height: 20)
        endField.frame = NSRect(x: 176, y: 67, width: 100, height: 24)

        let hint = NSTextField(labelWithString: "HH:mm")
        hint.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 28, y: 50, width: 100, height: 16)

        let hint2 = NSTextField(labelWithString: "HH:mm")
        hint2.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        hint2.textColor = .secondaryLabelColor
        hint2.frame = NSRect(x: 176, y: 50, width: 100, height: 16)

        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.frame = NSRect(x: 0, y: 28, width: 360, height: 16)

        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.lineBreakMode = .byTruncatingTail
        errorLabel.frame = NSRect(x: 0, y: 6, width: 360, height: 16)

        view.addSubview(startCaption)
        view.addSubview(endCaption)
        view.addSubview(startField)
        view.addSubview(endField)
        view.addSubview(hint)
        view.addSubview(hint2)
        view.addSubview(previewLabel)
        view.addSubview(errorLabel)

        refresh()
    }

    func attach(alert: NSAlert) {
        self.alert = alert
        refresh()
    }

    var result: QuietWindow? {
        guard let start = completeTime(in: startField),
              let end = completeTime(in: endField),
              start != end
        else {
            return nil
        }
        return QuietWindow(start: start.text, end: end.text)
    }

    // MARK: - Delegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        field.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !isFormatting, let field = obj.object as? NSTextField else { return }
        isFormatting = true
        normalize(field)
        isFormatting = false
        refresh()
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        shouldChangeTextIn range: NSRange,
        replacementString string: String?
    ) -> Bool {
        guard let field = control as? NSTextField, let string else {
            return true
        }

        if string.isEmpty {
            return handleDeletion(field: field, range: range)
        }

        // Paste of a complete or partial time: parse it and replace the whole
        // field. This makes "2300", "23:00", and "7:00" all work.
        if string.contains(":") || string.count > 1 {
            if let time = QuietTime(string), string.count > 1 {
                set(field, text: time.text)
                return false
            }
            if string.allSatisfy({ $0 == ":" }) {
                return false
            }
            if !string.allSatisfy({ $0.isNumber }) {
                return reject("请输入有效的 HH:mm")
            }
        }

        guard string.allSatisfy({ $0.isNumber }) else {
            return reject("只能输入数字")
        }

        let current = field.stringValue as NSString
        let proposed = current.replacingCharacters(in: range, with: string)
        let digits = proposed.filter { $0.isNumber }
        guard QuietTimeInput.accepts(digits: digits) else {
            return reject("小时 00–23，分钟 00–59")
        }
        return true
    }

    // MARK: - Formatting

    private func configureField(_ field: NSTextField, placeholder: String) {
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.focusRingType = .default
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.placeholderString = placeholder
        field.maximumNumberOfLines = 1
    }

    private func captionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        return label
    }

    private func completeTime(in field: NSTextField) -> QuietTime? {
        let text = field.stringValue
        guard text.count == 5 else { return nil }
        return QuietTime(text)
    }

    private func normalize(_ field: NSTextField) {
        field.stringValue = QuietTimeInput.normalize(field.stringValue)
        moveCursorToEnd(field)
    }

    private func reject(_ message: String) -> Bool {
        errorLabel.stringValue = message
        return false
    }

    private func handleDeletion(field: NSTextField, range: NSRange) -> Bool {        let current = field.stringValue as NSString
        // Backspace on the auto-inserted colon of a bare "HH:" should remove
        // the last hour digit rather than immediately re-insert the colon.
        if range.length == 1,
           range.location == 2,
           current.length == 3,
           current.character(at: 2) == 58
        {
            isFormatting = true
            field.stringValue = current.substring(to: 1)
            isFormatting = false
            moveCursorToEnd(field)
            refresh()
            return false
        }
        return true
    }

    private func set(_ field: NSTextField, text: String) {
        isFormatting = true
        field.stringValue = text
        isFormatting = false
        moveCursorToEnd(field)
        refresh()
    }

    private func moveCursorToEnd(_ field: NSTextField) {
        guard let editor = field.currentEditor() else { return }
        editor.selectedRange = NSRange(
            location: (field.stringValue as NSString).length,
            length: 0
        )
    }

    private func refresh() {
        let start = completeTime(in: startField)
        let end = completeTime(in: endField)
        let valid = start != nil && end != nil && start != end

        if let start, let end, start != end {
            let window = QuietWindow(start: start.text, end: end.text)
            previewLabel.stringValue = "预览：\(window.summary)"
            errorLabel.stringValue = ""
        } else {
            previewLabel.stringValue = "预览：—"
            if start == nil || end == nil {
                errorLabel.stringValue = "请输入完整时间（HH:mm）"
            } else {
                errorLabel.stringValue = "开始和结束时间不能相同"
            }
        }

        alert?.buttons.first?.isEnabled = valid
    }
}
