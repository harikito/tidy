#!/usr/bin/env swift
// Renders the DMG window background (soft gradient + drag arrow) as a 1x and 2x PNG pair.
// Usage: swift Scripts/make-dmg-background.swift <output-dir>   -> background.png, background@2x.png
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-dmg-background.swift <output-dir>\n".utf8))
    exit(2)
}
let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

// Window content size in points; make-dmg.sh places the icons at y = 190 (arrow runs between them).
let width = 540
let height = 380

func render(scale: Int) -> Data? {
    let pixelsWide = width * scale
    let pixelsHigh = height * scale
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    let canvas = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(
        starting: NSColor(calibratedWhite: 0.97, alpha: 1),
        ending: NSColor(calibratedWhite: 0.88, alpha: 1)
    )?.draw(in: canvas, angle: -90)

    // AppKit's origin is bottom-left; icons sit at y = 190 from the top.
    let midY = CGFloat(height - 190)
    let arrowColor = NSColor(calibratedWhite: 0.45, alpha: 0.85)
    arrowColor.setStroke()
    arrowColor.setFill()

    let shaft = NSBezierPath()
    shaft.lineWidth = 6
    shaft.lineCapStyle = .round
    shaft.move(to: NSPoint(x: 215, y: midY))
    shaft.line(to: NSPoint(x: 315, y: midY))
    shaft.stroke()

    let head = NSBezierPath()
    head.move(to: NSPoint(x: 300, y: midY + 16))
    head.line(to: NSPoint(x: 328, y: midY))
    head.line(to: NSPoint(x: 300, y: midY - 16))
    head.lineWidth = 6
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()

    return rep.representation(using: .png, properties: [:])
}

for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] {
    guard let data = render(scale: scale) else {
        FileHandle.standardError.write(Data("error: failed to render \(name)\n".utf8))
        exit(1)
    }
    try data.write(to: outputDir.appendingPathComponent(name))
}
