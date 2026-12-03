#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - CLI Arguments

let arguments = CommandLine.arguments
var previewPath: String?
var outputIcnsPath: String?

var index = 1
while index < arguments.count {
    let arg = arguments[index]
    if arg == "--preview", index + 1 < arguments.count {
        previewPath = arguments[index + 1]
        index += 2
    } else if arg == "--output", index + 1 < arguments.count {
        outputIcnsPath = arguments[index + 1]
        index += 2
    } else {
        index += 1
    }
}

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let projectRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let icnsURL = outputIcnsPath.map { URL(fileURLWithPath: $0) }
    ?? projectRoot.appendingPathComponent("Resources/AppIcon.icns")

// MARK: - Geometry & Path Helpers

func makeSquirclePath(in rect: CGRect) -> CGPath {
    // Apple macOS continuous rounded rect (~22.37% corner radius with smooth G2-like Bezier)
    NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.2237, yRadius: rect.height * 0.2237).cgPath
}

func makeRoundedRectPath(in rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func makeNoteCardPath(in rect: CGRect, radius: CGFloat, foldSize: CGFloat) -> CGPath {
    // Rounded rectangle with subtle top-right folded corner
    let path = CGMutablePath()
    let minX = rect.minX
    let maxX = rect.maxX
    let minY = rect.minY
    let maxY = rect.maxY

    // Start on top edge after top-left corner
    path.move(to: CGPoint(x: minX + radius, y: maxY))
    // Top edge to fold start
    path.addLine(to: CGPoint(x: maxX - foldSize, y: maxY))
    // Diagonal fold edge
    path.addLine(to: CGPoint(x: maxX, y: maxY - foldSize))
    // Right edge down to bottom-right corner
    path.addLine(to: CGPoint(x: maxX, y: minY + radius))
    path.addArc(
        center: CGPoint(x: maxX - radius, y: minY + radius),
        radius: radius,
        startAngle: 0,
        endAngle: -.pi / 2,
        clockwise: true
    )
    // Bottom edge to bottom-left corner
    path.addLine(to: CGPoint(x: minX + radius, y: minY))
    path.addArc(
        center: CGPoint(x: minX + radius, y: minY + radius),
        radius: radius,
        startAngle: -.pi / 2,
        endAngle: -.pi,
        clockwise: true
    )
    // Left edge up to top-left corner
    path.addLine(to: CGPoint(x: minX, y: maxY - radius))
    path.addArc(
        center: CGPoint(x: minX + radius, y: maxY - radius),
        radius: radius,
        startAngle: .pi,
        endAngle: .pi / 2,
        clockwise: true
    )
    path.closeSubpath()
    return path
}

func makeRoundedPolygonPath(points: [CGPoint], cornerRadii: [CGFloat]) -> CGPath {
    let path = CGMutablePath()
    let count = points.count
    guard count >= 3, cornerRadii.count == count else { return path }

    for i in 0..<count {
        let prev = points[(i - 1 + count) % count]
        let curr = points[i]
        let next = points[(i + 1) % count]
        let radius = cornerRadii[i]

        let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let len1 = hypot(v1.x, v1.y)
        let len2 = hypot(v2.x, v2.y)
        let u1 = CGPoint(x: v1.x / len1, y: v1.y / len1)
        let u2 = CGPoint(x: v2.x / len2, y: v2.y / len2)

        let maxOffset = min(len1, len2) * 0.42
        let offset = min(radius, maxOffset)

        let pStart = CGPoint(x: curr.x + u1.x * offset, y: curr.y + u1.y * offset)
        let pEnd = CGPoint(x: curr.x + u2.x * offset, y: curr.y + u2.y * offset)

        if i == 0 {
            path.move(to: pStart)
        } else {
            path.addLine(to: pStart)
        }
        path.addQuadCurve(to: pEnd, control: curr)
    }
    path.closeSubpath()
    return path
}

// MARK: - Color Helpers

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return rgba(r, g, b, alpha)
}

// MARK: - Core Icon Renderer (draws in 1024x1024 logical coordinates)

func drawIcon(in ctx: CGContext, pixelSize: Int) {
    let s = CGFloat(pixelSize)
    let scale = s / 1024.0
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // 1. Base squircle container (824x824 centered in 1024x1024)
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squirclePath = makeSquirclePath(in: squircleRect)

    // Soft outer drop shadow on macOS desktop / Finder
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -22),
        blur: 42,
        color: rgba(0.03, 0.08, 0.24, 0.34)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(hexColor(0x2563EB))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for background gradients and highlights
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Main brand gradient: top-left #5A96FF -> mid #2563EB -> bottom-right #1943C4
    let bgColors = [hexColor(0x5B98FF), hexColor(0x2563EB), hexColor(0x1942C2)] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 180, y: 900),
        end: CGPoint(x: 840, y: 110),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Subtle radial top glow for macOS Big Sur+ depth
    let glowColors = [rgba(1, 1, 1, 0.24), rgba(1, 1, 1, 0.0)] as CFArray
    let glowGradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: 380, y: 860),
        startRadius: 0,
        endCenter: CGPoint(x: 420, y: 760),
        endRadius: 560,
        options: []
    )

    // Bottom subtle deep shadow vignette
    let bottomShadeColors = [rgba(0.03, 0.09, 0.35, 0.22), rgba(0.03, 0.09, 0.35, 0.0)] as CFArray
    let bottomShade = CGGradient(colorsSpace: colorSpace, colors: bottomShadeColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bottomShade,
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 360),
        options: []
    )

    // Inner top rim highlight (subtle glass edge)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.32))
    ctx.setLineWidth(4.0)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    // 2. Floating pure-white minimal note card
    // Centered visually with slight upward optical balance
    let cardRect = CGRect(x: 256, y: 238, width: 512, height: 548)
    let cardRadius: CGFloat = 80
    let foldSize: CGFloat = 96
    let cardPath = makeNoteCardPath(in: cardRect, radius: cardRadius, foldSize: foldSize)

    // Card deep blue drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -20),
        blur: 40,
        color: rgba(0.05, 0.14, 0.45, 0.40)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(hexColor(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Card paper gradient fill
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let cardColors = [hexColor(0xFFFFFF), hexColor(0xF5F8FE)] as CFArray
    let cardGradient = CGGradient(colorsSpace: colorSpace, colors: cardColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        cardGradient,
        start: CGPoint(x: 512, y: cardRect.maxY),
        end: CGPoint(x: 512, y: cardRect.minY),
        options: []
    )

    // Subtle folded corner flap on top-right
    let flapPath = CGMutablePath()
    let flapCornerX = cardRect.maxX - foldSize
    let flapCornerY = cardRect.maxY - foldSize
    let flapRadius: CGFloat = 20

    flapPath.move(to: CGPoint(x: flapCornerX, y: cardRect.maxY))
    flapPath.addLine(to: CGPoint(x: cardRect.maxX, y: flapCornerY))
    flapPath.addLine(to: CGPoint(x: flapCornerX + flapRadius, y: flapCornerY))
    flapPath.addArc(
        center: CGPoint(x: flapCornerX + flapRadius, y: flapCornerY + flapRadius),
        radius: flapRadius,
        startAngle: -.pi / 2,
        endAngle: -.pi,
        clockwise: true
    )
    flapPath.closeSubpath()

    // Soft shadow cast by folded flap onto paper
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: -4, height: -6),
        blur: 14,
        color: rgba(0.10, 0.25, 0.58, 0.16)
    )
    ctx.addPath(flapPath)
    ctx.setFillColor(hexColor(0xE6EEFC))
    ctx.fillPath()
    ctx.restoreGState()

    // Flap tint gradient
    ctx.saveGState()
    ctx.addPath(flapPath)
    ctx.clip()
    let flapColors = [hexColor(0xEEF4FF), hexColor(0xD8E5FC)] as CFArray
    let flapGradient = CGGradient(colorsSpace: colorSpace, colors: flapColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        flapGradient,
        start: CGPoint(x: flapCornerX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: flapCornerY),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState() // end card clip

    // Crisp outer hairline on white card
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(rgba(1, 1, 1, 0.90))
    ctx.setLineWidth(2.0)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Brand Lightning Bolt (in upper-middle of card, AppKit Y-up coordinates)
    let boltPoints: [CGPoint] = [
        CGPoint(x: 548, y: 716), // top tip
        CGPoint(x: 410, y: 556), // middle-left outer
        CGPoint(x: 498, y: 556), // middle-left inner waist
        CGPoint(x: 468, y: 420), // bottom tip
        CGPoint(x: 616, y: 582), // middle-right outer
        CGPoint(x: 526, y: 582), // middle-right inner waist
    ]
    let boltRadii: [CGFloat] = [14, 14, 7, 14, 14, 7]
    let boltPath = makeRoundedPolygonPath(points: boltPoints, cornerRadii: boltRadii)

    // Soft blue glow/shadow under bolt
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -8),
        blur: 18,
        color: rgba(0.145, 0.388, 0.922, 0.28)
    )
    ctx.addPath(boltPath)
    ctx.setFillColor(hexColor(0x2563EB))
    ctx.fillPath()
    ctx.restoreGState()

    // Bolt gradient fill
    ctx.saveGState()
    ctx.addPath(boltPath)
    ctx.clip()
    let boltColors = [hexColor(0x4E8EFF), hexColor(0x2563EB), hexColor(0x1D4ED8)] as CFArray
    let boltGradient = CGGradient(colorsSpace: colorSpace, colors: boltColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawLinearGradient(
        boltGradient,
        start: CGPoint(x: 460, y: 702),
        end: CGPoint(x: 570, y: 428),
        options: []
    )
    ctx.restoreGState()

    // 4. Two minimalist note lines below bolt (clean, bold enough for 32px)
    let line1Rect = CGRect(x: 338, y: 348, width: 348, height: 28)
    let line2Rect = CGRect(x: 338, y: 294, width: 232, height: 28)

    ctx.saveGState()
    ctx.addPath(makeRoundedRectPath(in: line1Rect, radius: 14))
    ctx.setFillColor(hexColor(0xCBD5E1))
    ctx.fillPath()

    ctx.addPath(makeRoundedRectPath(in: line2Rect, radius: 14))
    ctx.setFillColor(hexColor(0xDCE4F0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState() // end scale
}

// MARK: - PNG & Preview Generation

func renderIconPNG(pixelSize: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create bitmap rep"])
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create NSGraphicsContext"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    let ctx = graphicsContext.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    drawIcon(in: ctx, pixelSize: pixelSize)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

func renderPreviewSheet(to url: URL) throws {
    let width = 1320
    let height = 760
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return
    }
    rep.size = NSSize(width: width, height: height)

    guard let gc = NSGraphicsContext(bitmapImageRep: rep) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gc
    let ctx = gc.cgContext

    // Left half: light Finder-like background (#F5F7FA)
    ctx.setFillColor(hexColor(0xF5F7FA))
    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))

    // Right half: dark Launchpad/Desktop background (#161B26)
    ctx.setFillColor(hexColor(0x161B26))
    ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))

    func drawSample(size: CGFloat, x: CGFloat, y: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        let s = size / 1024.0
        ctx.scaleBy(x: s, y: s)
        drawIcon(in: ctx, pixelSize: 1024)
        ctx.restoreGState()
    }

    // Light side: 420px main + 128, 64, 32 below
    drawSample(size: 420, x: 120, y: 270)
    drawSample(size: 128, x: 120, y: 80)
    drawSample(size: 64, x: 290, y: 112)
    drawSample(size: 32, x: 396, y: 128)

    // Dark side: 420px main + 128, 64, 32 below
    drawSample(size: 420, x: 780, y: 270)
    drawSample(size: 128, x: 780, y: 80)
    drawSample(size: 64, x: 950, y: 112)
    drawSample(size: 32, x: 1056, y: 128)

    NSGraphicsContext.restoreGraphicsState()

    if let data = rep.representation(using: .png, properties: [:]) {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}

// MARK: - Main Execution

let iconSpecs: [(String, Int)] = [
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

let tempDir = fileManager.temporaryDirectory.appendingPathComponent("flashnote-icon-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")

do {
    try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    for (filename, px) in iconSpecs {
        try renderIconPNG(pixelSize: px, to: iconsetDir.appendingPathComponent(filename))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
    try process.run()
    process.waitUntilExit()

    if process.terminationStatus != 0 {
        fputs("iconutil failed with exit code \(process.terminationStatus)\n", stderr)
        exit(1)
    }

    if let previewPath {
        try renderPreviewSheet(to: URL(fileURLWithPath: previewPath))
        print("Preview written to: \(previewPath)")
    }

    try? fileManager.removeItem(at: tempDir)
    print("Generated: \(icnsURL.path)")
} catch {
    try? fileManager.removeItem(at: tempDir)
    fputs("Error: \(error)\n", stderr)
    exit(1)
}
