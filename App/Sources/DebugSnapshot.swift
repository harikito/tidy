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

    static func run(in directory: URL, settings: AppSettings) async {
        let override = AppEnvironment.capCutUserDataOverride
        let model = CleaningViewModel.capCut(userDataURL: override)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 700), styleMask: [.borderless], backing: .buffered, defer: false
        )
        let host = NSHostingView(
            rootView: MenuBarPanel(model: model, settings: settings).background(Color(nsColor: .windowBackgroundColor))
        )
        window.contentView = host

        let notchState = NotchState()
        let notchWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false
        )
        // Grey backdrop stands in for the desktop so the black notch shape is visible in the PNG.
        let notchHost = NSHostingView(rootView: NotchRootView(state: notchState, model: model).background(Color(white: 0.55)))
        notchWindow.contentView = notchHost

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        await model.panelDidAppear()
        model.isUntouchedExpanded = true
        await capture(host, to: directory, name: "1-scan")
        model.isUntouchedExpanded = false

        let macBook = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
            safeAreaTop: 32, auxiliaryLeftWidth: 650, auxiliaryRightWidth: 650
        )
        let external = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415),
            safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        notchState.apply(NotchGeometry.layout(for: macBook))
        await capture(notchHost, to: directory, name: "n1-collapsed-notch")
        notchState.isExpanded = true
        await capture(notchHost, to: directory, name: "n2-expanded-notch")
        notchState.isExpanded = false
        notchState.apply(NotchGeometry.layout(for: external))
        await capture(notchHost, to: directory, name: "n3-collapsed-virtual-pill")
        notchState.isExpanded = true
        await capture(notchHost, to: directory, name: "n4-expanded-virtual-pill")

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
        await capture(notchHost, to: directory, name: "n5-notch-undo-banner")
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
