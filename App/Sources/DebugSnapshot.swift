#if DEBUG
import AppKit
import SwiftUI
import AppCore

/// Debug-only visual check: renders the real `MenuBarPanel` off screen and writes PNGs, then quits.
///
/// `APP_DEBUG_SNAPSHOT_DIR=<dir>` enables it. Cleaning steps (preview → confirm → clean → undo) run only when
/// `APP_CAPCUT_USER_DATA` points at a test copy; against the real data folder only the scan is rendered.
@MainActor
enum DebugSnapshot {
    static var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["APP_DEBUG_SNAPSHOT_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func run(in directory: URL) async {
        let override = AppEnvironment.capCutUserDataOverride
        let model = CleaningViewModel.capCut(userDataURL: override)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 700), styleMask: [.borderless], backing: .buffered, defer: false
        )
        let host = NSHostingView(rootView: MenuBarPanel(model: model).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        await model.panelDidAppear()
        model.isUntouchedExpanded = true
        await capture(host, to: directory, name: "1-scan")

        guard override != nil else {
            print("snapshot: real data, scan only")
            NSApplication.shared.terminate(nil)
            return
        }
        model.isUntouchedExpanded = false
        await model.showPreview()
        await capture(host, to: directory, name: "2-preview")
        model.hidePreview()
        model.requestClean()
        await capture(host, to: directory, name: "3-confirm")
        await model.confirmClean()
        print("snapshot: cleaned, banner=\(model.undoBanner?.text ?? "none")")
        await capture(host, to: directory, name: "4-undo-banner")
        await model.undo()
        print("snapshot: undo message=\(model.message ?? "none")")
        await capture(host, to: directory, name: "5-after-undo")
        NSApplication.shared.terminate(nil)
    }

    private static func capture(_ view: NSView, to directory: URL, name: String) async {
        try? await Task.sleep(for: .milliseconds(300))
        let size = view.fittingSize
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
    }
}
#endif
