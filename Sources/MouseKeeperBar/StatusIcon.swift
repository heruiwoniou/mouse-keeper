import AppKit

/// A hand-drawn menu bar template icon. The running variant pairs the same
/// pointer as the app icon with a small mint-like pulse arc; the stopped
/// variant replaces the arc with pause bars. Template rendering lets macOS
/// tint it correctly in light and dark menu bars.
@MainActor
enum StatusIcon {
    private static let runningImage = make(running: true)
    private static let stoppedImage = make(running: false)

    static func image(running: Bool) -> NSImage {
        running ? runningImage : stoppedImage
    }

    private static func make(running: Bool) -> NSImage {
        let image = NSImage(
            size: NSSize(width: 18, height: 18),
            flipped: true
        ) { _ in
            draw(running: running)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(running: Bool) {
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

        if running {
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
        } else {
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
    }

    static func dumpPreviews(to directory: String) {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true
        )
        for running in [true, false] {
            guard let data = previewPNG(running: running) else { continue }
            let name = running ? "status-running.png" : "status-stopped.png"
            try? data.write(to: url.appendingPathComponent(name))
        }
    }

    private static func previewPNG(
        running: Bool,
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
        image(running: running).draw(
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
