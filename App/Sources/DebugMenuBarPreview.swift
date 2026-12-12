#if DEBUG
import AppKit
import AppCore

/// Debug-only check of the menu bar icon (the word "tidy"): draws every state on a light and a dark menu bar, at 1x and 2x,
/// enlarged without smoothing so single pixels are visible, writes one PNG and quits.
///
/// `APP_DEBUG_MENUBAR_PREVIEW=<file.png>` enables it. Nothing else is read or written.
@MainActor
enum DebugMenuBarPreview {
    static var outputURL: URL? {
        guard let path = ProcessInfo.processInfo.environment["APP_DEBUG_MENUBAR_PREVIEW"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    private struct Row {
        let label: String
        let scale: CGFloat
        let dark: Bool
    }

    private struct Sample {
        let image: NSImage?
        let title: String
    }

    /// Pixels per point on the sheet, so 1x and 2x end up the same size.
    private static let zoom: CGFloat = 4
    private static let barHeight: CGFloat = 24
    private static let cellWidth: CGFloat = 100
    private static let labelHeight: CGFloat = 22

    static func run(writingTo url: URL) {
        let bytes: Int64 = 7_028_080_640
        let samples = [
            Sample(image: icon(.cleanable), title: StatusItemController.title(totalBytes: bytes, isSandbox: false)),
            Sample(image: icon(.clean), title: StatusItemController.title(totalBytes: 0, isSandbox: false)),
            Sample(image: icon(.cleaning), title: StatusItemController.title(totalBytes: bytes, isSandbox: false)),
            Sample(
                image: NSImage(systemSymbolName: "testtube.2", accessibilityDescription: nil),
                title: StatusItemController.title(totalBytes: 0, isSandbox: true)
            )
        ]
        let rows = [
            Row(label: "светлая 1x", scale: 1, dark: false), Row(label: "светлая 2x", scale: 2, dark: false),
            Row(label: "тёмная 1x", scale: 1, dark: true), Row(label: "тёмная 2x", scale: 2, dark: true)
        ]
        let stripWidth = cellWidth * CGFloat(samples.count)
        let sheetSize = CGSize(
            width: stripWidth * zoom, height: CGFloat(rows.count) * (barHeight * zoom + labelHeight) + labelHeight
        )
        guard let sheet = bitmap(pixels: sheetSize), let context = NSGraphicsContext(bitmapImageRep: sheet) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(origin: .zero, size: sheetSize).fill()
        draw("есть что чистить · чисто · идёт очистка · песочница", at: NSPoint(x: 8, y: sheetSize.height - 18))
        for (index, row) in rows.enumerated() {
            let top = sheetSize.height - labelHeight - CGFloat(index) * (barHeight * zoom + labelHeight)
            draw(row.label, at: NSPoint(x: 8, y: top - 18))
            guard let strip = renderStrip(samples, scale: row.scale, dark: row.dark, width: stripWidth) else { continue }
            context.imageInterpolation = .none
            strip.draw(in: NSRect(x: 0, y: top - labelHeight - barHeight * zoom, width: stripWidth * zoom, height: barHeight * zoom))
        }
        NSGraphicsContext.restoreGraphicsState()
        try? sheet.representation(using: .png, properties: [:])?.write(to: url)
        print("menubar preview: \(url.path)")
        NSApplication.shared.terminate(nil)
    }

    private static func icon(_ state: StatusItemController.IconState) -> NSImage {
        StatusItemController.menuBarIcon(state, accessibilityDescription: "")
    }

    /// One menu bar strip at `scale` pixels per point, the way the status item lays it out: icon, then title.
    private static func renderStrip(_ samples: [Sample], scale: CGFloat, dark: Bool, width: CGFloat) -> NSBitmapImageRep? {
        guard let rep = bitmap(pixels: CGSize(width: width * scale, height: barHeight * scale)) else { return nil }
        // Points first, so the context draws `scale` pixels per point.
        rep.size = CGSize(width: width, height: barHeight)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let ink: NSColor = dark ? .white : .black
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
        NSRect(x: 0, y: 0, width: width, height: barHeight).fill()
        let font = StatusItemController.titleFont
        for (index, sample) in samples.enumerated() {
            var x = CGFloat(index) * cellWidth + 8
            if let image = sample.image {
                let size = image.size
                let rect = NSRect(x: x, y: ((barHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
                tinted(image, in: rect, color: ink, context: context.cgContext)
                x += size.width
            }
            let title = NSAttributedString(string: sample.title, attributes: [.font: font, .foregroundColor: ink])
            // As the status button lays it out: capitals centred, baseline on the pixel grid.
            let baseline = ((barHeight / 2 - font.capHeight / 2) * scale).rounded() / scale
            title.draw(at: NSPoint(x: x, y: baseline + font.descender))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Draws a template image the way the menu bar does: its alpha, filled with the bar's ink colour.
    private static func tinted(_ image: NSImage, in rect: NSRect, color: NSColor, context: CGContext) {
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(rect)
        context.endTransparencyLayer()
    }

    private static func draw(_ text: String, at point: NSPoint) {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
            .draw(at: point)
    }

    private static func bitmap(pixels: CGSize) -> NSBitmapImageRep? {
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
    }
}
#endif
