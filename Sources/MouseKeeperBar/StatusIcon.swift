import AppKit

/// A hand-drawn menu bar template icon. The pointer stays the same in all
/// states: a pulse arc means running, pause bars mean stopped, and a crescent
/// moon means quiet hours. Template rendering lets macOS tint it correctly in
/// light and dark menu bars.
@MainActor
enum StatusIcon {
    enum State: Sendable {
        case stopped
        case running
        case quiet
    }

    private static let stoppedImage = make(state: .stopped)
    private static let runningImage = make(state: .running)
    private static let quietImage = make(state: .quiet)

    static func image(running: Bool, quiet: Bool = false) -> NSImage {
        if quiet {
            return quietImage
        }
        return running ? runningImage : stoppedImage
    }

    private static func make(state: State) -> NSImage {
        let image = NSImage(
            size: NSSize(width: 18, height: 18),
            flipped: true
        ) { _ in
            draw(state: state)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(state: State) {
        let cursor = NSBezierPath()
        cursor.move(to: NSPoint(x: 2.8, y: 1.9))
        cursor.line(to: NSPoint(x: 2.8, y: 13.2))
        cursor.line(to: NSPoint(x: 5.7, y: 11.0))
        cursor.line(to: NSPoint(x: 6.9, y: 16.1))
        cursor.line(to: NSPoint(x: 9.1, y: 15.3))
        cursor.line(to: NSPoint(x: 7.8, y: 10.2))
        cursor.line(to: NSPoint(x: 11.9, y: 10.2))
        cursor.close()

        NSColor.black.setFill()
        cursor.fill()

        switch state {
        case .running:
            drawPulse()
        case .stopped:
            drawPauseBars()
        case .quiet:
            drawCrescent()
        }
    }

    private static func drawPulse() {
        let center = NSPoint(x: 13.8, y: 4.2)
        let radius: CGFloat = 2.75
        let start: CGFloat = 110
        let end: CGFloat = 350
        let steps = 48

        let arc = NSBezierPath()
        for step in 0...steps {
            let degrees = start
                + (end - start) * CGFloat(step) / CGFloat(steps)
            let angle = degrees * .pi / 180
            let point = NSPoint(
                x: center.x + radius * cos(angle),
                y: center.y + radius * sin(angle)
            )
            if step == 0 {
                arc.move(to: point)
            } else {
                arc.line(to: point)
            }
        }
        arc.lineWidth = 1.4
        arc.lineCapStyle = .round
        NSColor.black.setStroke()
        arc.stroke()

        let endAngle = end * .pi / 180
        let dot = NSPoint(
            x: center.x + radius * cos(endAngle),
            y: center.y + radius * sin(endAngle)
        )
        NSBezierPath(
            ovalIn: NSRect(
                x: dot.x - 0.68,
                y: dot.y - 0.68,
                width: 1.36,
                height: 1.36
            )
        ).fill()
    }

    private static func drawPauseBars() {
        let first = NSBezierPath(
            roundedRect: NSRect(x: 13.0, y: 2.1, width: 1.45, height: 5.1),
            xRadius: 0.72,
            yRadius: 0.72
        )
        let second = NSBezierPath(
            roundedRect: NSRect(x: 15.35, y: 2.1, width: 1.45, height: 5.1),
            xRadius: 0.72,
            yRadius: 0.72
        )
        first.fill()
        second.fill()
    }

    /// A crescent moon with a transparent bite. Clearing (rather than filling
    /// with a background colour) keeps it a proper template image.
    private static func drawCrescent() {
        NSColor.black.setFill()
        NSBezierPath(
            ovalIn: NSRect(x: 10.7, y: 1.5, width: 6.4, height: 6.4)
        ).fill()

        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.compositingOperation = .clear
        NSColor.clear.setFill()
        NSBezierPath(
            ovalIn: NSRect(x: 12.7, y: 2.8, width: 5.7, height: 5.7)
        ).fill()
        context.restoreGraphicsState()
    }

    static func dumpPreviews(to directory: String) {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true
        )
        let previews: [(State, String)] = [
            (.running, "status-running.png"),
            (.stopped, "status-stopped.png"),
            (.quiet, "status-quiet.png"),
        ]
        for (state, name) in previews {
            guard let data = previewPNG(state: state) else { continue }
            try? data.write(to: url.appendingPathComponent(name))
        }
    }

    private static func previewPNG(
        state: State,
        scale: CGFloat = 6
    ) -> Data? {
        let side = 18 * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(side),
            pixelsHigh: Int(side),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: side, height: side)

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.current = context

        NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        let image: NSImage
        switch state {
        case .running: image = runningImage
        case .stopped: image = stoppedImage
        case .quiet: image = quietImage
        }
        image.draw(
            in: NSRect(x: 0, y: 0, width: side, height: side),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .png, properties: [:])
    }
}
