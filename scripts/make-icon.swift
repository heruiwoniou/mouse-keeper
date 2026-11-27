import CoreGraphics
import Foundation
import ImageIO

private let designSize: CGFloat = 1024
private let colorSpace = CGColorSpaceCreateDeviceRGB()

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    let green = CGFloat((hex >> 8) & 0xFF) / 255
    let blue = CGFloat(hex & 0xFF) / 255
    return CGColor(
        colorSpace: colorSpace,
        components: [red, green, blue, alpha]
    )!
}

private func makeContext(pixels: Int) -> CGContext? {
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    return CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: info
    )
}

/// A deliberately simple, legible pointer. The app icon and the menu bar
/// template icon share this language: a cursor with a small motion/pulse arc.
private func cursorPath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 292, y: 214))
    path.addLine(to: CGPoint(x: 292, y: 702))
    path.addLine(to: CGPoint(x: 438, y: 570))
    path.addLine(to: CGPoint(x: 520, y: 806))
    path.addLine(to: CGPoint(x: 636, y: 758))
    path.addLine(to: CGPoint(x: 556, y: 528))
    path.addLine(to: CGPoint(x: 744, y: 528))
    path.closeSubpath()
    return path
}

private func arcPath(
    center: CGPoint,
    radius: CGFloat,
    start: CGFloat,
    end: CGFloat,
    steps: Int = 140
) -> CGPath {
    let path = CGMutablePath()
    for step in 0...steps {
        let degrees = start + (end - start) * CGFloat(step) / CGFloat(steps)
        let angle = degrees * .pi / 180
        let point = CGPoint(
            x: center.x + radius * cos(angle),
            y: center.y + radius * sin(angle)
        )
        if step == 0 {
            path.move(to: point)
        } else {
            path.addLine(to: point)
        }
    }
    return path
}

private func drawIcon(in context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / designSize
    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: 0, y: designSize)
    context.scaleBy(x: 1, y: -1)
    context.setShouldAntialias(true)
    context.setAllowsAntialiasing(true)
    context.interpolationQuality = .high

    let backgroundRect = CGRect(x: 96, y: 96, width: 832, height: 832)
    let background = CGPath(
        roundedRect: backgroundRect,
        cornerWidth: 188,
        cornerHeight: 188,
        transform: nil
    )

    // Soft drop shadow behind the rounded square.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: 16),
        blur: 34,
        color: color(0x000000, alpha: 0.48)
    )
    context.addPath(background)
    context.setFillColor(color(0x09161B))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(background)
    context.clip()

    if let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0x16443F), color(0x0B232B), color(0x050F15)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 140, y: 110),
            end: CGPoint(x: 900, y: 950),
            options: []
        )
    }

    if let sheen = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0xFFFFFF, alpha: 0.14), color(0xFFFFFF, alpha: 0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        context.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: 300, y: 170),
            startRadius: 0,
            endCenter: CGPoint(x: 300, y: 170),
            endRadius: 650,
            options: []
        )
    }

    if let mintGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0x4DE0AE, alpha: 0.22), color(0x4DE0AE, alpha: 0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        context.drawRadialGradient(
            mintGlow,
            startCenter: CGPoint(x: 730, y: 320),
            startRadius: 0,
            endCenter: CGPoint(x: 730, y: 320),
            endRadius: 320,
            options: []
        )
    }
    context.restoreGState()

    // Inner rim.
    context.saveGState()
    context.addPath(background)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.14))
    context.setLineWidth(3)
    context.strokePath()
    context.restoreGState()

    let cursor = cursorPath()

    // Shadow pass, then a soft mint-white gradient.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: 18),
        blur: 34,
        color: color(0x000000, alpha: 0.5)
    )
    context.addPath(cursor)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(cursor)
    context.clip()
    if let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0xFFFFFF), color(0xF2FFFA), color(0xD6F9EC)] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 300, y: 210),
            end: CGPoint(x: 700, y: 810),
            options: []
        )
    }
    context.restoreGState()

    // A hairline of the same fill rounds the pointer's sharp outer corners.
    context.saveGState()
    context.addPath(cursor)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.96))
    context.setLineWidth(10)
    context.setLineJoin(.round)
    context.strokePath()
    context.restoreGState()

    // Pulse arc: open at the lower-left, wrapping the cursor's upper-right.
    let arcCenter = CGPoint(x: 735, y: 310)
    let arcRadius: CGFloat = 135
    let arcStart: CGFloat = 110
    let arcEnd: CGFloat = 350
    let arc = arcPath(
        center: arcCenter,
        radius: arcRadius,
        start: arcStart,
        end: arcEnd
    )

    context.saveGState()
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.addPath(arc)
    context.setStrokeColor(color(0x4DE0AE, alpha: 0.17))
    context.setLineWidth(80)
    context.strokePath()
    context.addPath(arc)
    context.setStrokeColor(color(0x4DE0AE, alpha: 1.0))
    context.setLineWidth(34)
    context.strokePath()
    context.restoreGState()

    let endAngle = arcEnd * .pi / 180
    let dot = CGPoint(
        x: arcCenter.x + arcRadius * cos(endAngle),
        y: arcCenter.y + arcRadius * sin(endAngle)
    )
    context.saveGState()
    context.setShadow(
        offset: .zero,
        blur: 24,
        color: color(0x4DE0AE, alpha: 0.85)
    )
    context.setFillColor(color(0x93FFDC))
    context.fillEllipse(
        in: CGRect(x: dot.x - 25, y: dot.y - 25, width: 50, height: 50)
    )
    context.restoreGState()

    context.restoreGState()
}

private func writePNG(context: CGContext, to url: URL) {
    guard let image = context.makeImage() else {
        fputs("failed to create image for \(url.path)\n", stderr)
        exit(1)
    }
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        "public.png" as CFString,
        1,
        nil
    ) else {
        fputs("failed to create PNG destination for \(url.path)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        fputs("failed to write \(url.path)\n", stderr)
        exit(1)
    }
}

private let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    fputs("usage: make-icon <AppIcon.iconset> [preview.png]\n", stderr)
    exit(2)
}

let iconset = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(
    at: iconset,
    withIntermediateDirectories: true
)

let files: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for file in files {
    guard let context = makeContext(pixels: file.pixels) else {
        fputs("failed to create \(file.pixels)px context\n", stderr)
        exit(1)
    }
    drawIcon(in: context, pixels: file.pixels)
    writePNG(context: context, to: iconset.appendingPathComponent(file.name))
}

if arguments.count >= 3 {
    let preview = URL(fileURLWithPath: arguments[2])
    guard let context = makeContext(pixels: 1024) else {
        fputs("failed to create preview context\n", stderr)
        exit(1)
    }
    drawIcon(in: context, pixels: 1024)
    writePNG(context: context, to: preview)
}

print(iconset.path)
