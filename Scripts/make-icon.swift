#!/usr/bin/env swift
// Generates the app icon (rounded square, gradient, "sparkles" cleaning glyph) and writes every macOS size
// plus Contents.json into App/Resources/Assets.xcassets/AppIcon.appiconset.
// Usage: swift Scripts/make-icon.swift   (run from anywhere; paths are relative to the repo root)
import AppKit

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let outputURL = repoRoot.appendingPathComponent("App/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

func render(pixels: Int) -> Data? {
    let size = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }

    // Apple's macOS icon grid: the body is 824/1024 of the canvas, corner radius about 22.5% of the body.
    let body = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * 100 / 1024, dy: size * 100 / 1024)
    let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = size * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.012)
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [
        NSColor(srgbRed: 0.10, green: 0.82, blue: 0.78, alpha: 1),
        NSColor(srgbRed: 0.18, green: 0.45, blue: 0.95, alpha: 1),
        NSColor(srgbRed: 0.42, green: 0.25, blue: 0.88, alpha: 1)
    ])?.draw(in: path, angle: -60)

    // Soft top highlight.
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])?
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    let configuration = NSImage.SymbolConfiguration(pointSize: body.width * 0.52, weight: .semibold)
    if let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) {
        let glyph = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            NSColor.white.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        let origin = NSPoint(x: body.midX - glyph.size.width / 2, y: body.midY - glyph.size.height / 2)
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        glow.shadowBlurRadius = size * 0.015
        glow.shadowOffset = NSSize(width: 0, height: -size * 0.008)
        glow.set()
        glyph.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }
    return rep.representation(using: .png, properties: [:])
}

struct Slot { let points: Int; let scale: Int }
let slots = [16, 32, 128, 256, 512].flatMap { [Slot(points: $0, scale: 1), Slot(points: $0, scale: 2)] }

try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
var images: [[String: String]] = []
for slot in slots {
    let pixels = slot.points * slot.scale
    let name = "icon_\(slot.points)x\(slot.points)@\(slot.scale)x.png"
    guard let data = render(pixels: pixels) else { fatalError("could not render \(name)") }
    try data.write(to: outputURL.appendingPathComponent(name))
    images.append([
        "idiom": "mac", "size": "\(slot.points)x\(slot.points)", "scale": "\(slot.scale)x", "filename": name
    ])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outputURL.appendingPathComponent("Contents.json"))

// The menu bar glyph must exist as an SF Symbol on the deployment target (macOS 14).
let menuBarSymbol = "internaldrive"
print(NSImage(systemSymbolName: menuBarSymbol, accessibilityDescription: nil) != nil
    ? "menu bar symbol '\(menuBarSymbol)': OK" : "menu bar symbol '\(menuBarSymbol)': MISSING")
print("Wrote \(slots.count) icons to \(outputURL.path)")
