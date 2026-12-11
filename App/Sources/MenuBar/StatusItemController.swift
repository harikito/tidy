import AppKit
import SwiftUI
import Observation
import AppCore

/// The menu bar icon. Left click opens the notch panel pinned (see `NotchController`), right click opens a
/// small menu. Replaces `MenuBarExtra` and the later `NSPopover`.
@MainActor
final class StatusItemController: NSObject {
    private let coordinator: CleaningCoordinator
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let onLeftClick: () -> Void
    private let windows: WindowPresenter
    /// Reads the current editor when a diagnostics action runs.
    private let diagnostics: () -> DiagnosticsActions

    init(
        coordinator: CleaningCoordinator, windows: WindowPresenter, diagnostics: @escaping () -> DiagnosticsActions,
        onLeftClick: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.windows = windows
        self.diagnostics = diagnostics
        self.onLeftClick = onLeftClick
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        updateButton()
        observeTotal()
    }

    // MARK: - Icon

    /// Text next to the icon: the sandbox marker, the size that can be freed, or nothing.
    static func title(totalBytes: Int64, isSandbox: Bool) -> String {
        if isSandbox { return " SANDBOX" }
        let size = SizeFormatter.menuBarString(fromBytes: totalBytes)
        return size.isEmpty ? "" : " " + size
    }

    /// What the icon shows: cache inside the island, an empty island, or cache being cleared.
    enum IconState: CaseIterable {
        case cleanable, clean, cleaning
    }

    /// The outline of the notch island with the cache inside it; when there is nothing to clear the island is
    /// empty. A template image, so the system draws it dark or light with the menu bar and when highlighted.
    static func menuBarIcon(_ state: IconState, accessibilityDescription: String) -> NSImage {
        typealias Metrics = NotchTheme.MenuBarIcon
        let image = NSImage(size: Metrics.canvas, flipped: false) { rect in
            let island = Metrics.island
            let inset = Metrics.line / 2
            let outline = NSRect(
                x: rect.midX - island.width / 2 + inset, y: rect.midY - island.height / 2 + inset,
                width: island.width - Metrics.line, height: island.height - Metrics.line
            )
            NSColor.black.setStroke()
            let path = islandPath(
                in: outline, top: Metrics.islandTopRadius - inset, bottom: Metrics.islandBottomRadius - inset
            )
            path.lineWidth = Metrics.line
            path.stroke()

            guard state != .clean else { return true }
            let cache = Metrics.cache
            let bar = NSRect(
                x: rect.midX - cache.width / 2, y: rect.midY - cache.height / 2, width: cache.width, height: cache.height
            )
            let alpha = state == .cleaning ? Metrics.cleaningOpacity : 1
            NSColor.black.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: bar, xRadius: cache.height / 2, yRadius: cache.height / 2).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    /// A rounded rectangle whose top corners (`top`) and bottom corners (`bottom`) have different radii.
    private static func islandPath(in rect: NSRect, top: CGFloat, bottom: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + bottom, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - bottom, y: rect.minY))
        path.appendArc(
            withCenter: NSPoint(x: rect.maxX - bottom, y: rect.minY + bottom), radius: bottom, startAngle: 270, endAngle: 360
        )
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - top))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - top, y: rect.maxY - top), radius: top, startAngle: 0, endAngle: 90)
        path.line(to: NSPoint(x: rect.minX + top, y: rect.maxY))
        path.appendArc(withCenter: NSPoint(x: rect.minX + top, y: rect.maxY - top), radius: top, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + bottom))
        path.appendArc(
            withCenter: NSPoint(x: rect.minX + bottom, y: rect.minY + bottom), radius: bottom, startAngle: 180, endAngle: 270
        )
        path.close()
        return path
    }

    /// Cleaning wins over the size: the bar dims while any editor is clearing, then the size decides.
    static func iconState(totalBytes: Int64, isCleaning: Bool) -> IconState {
        if isCleaning { return .cleaning }
        return totalBytes > 0 ? .cleanable : .clean
    }

    private var isCleaning: Bool {
        coordinator.isCleaningAll || coordinator.models.contains { $0.isWorking || $0.cleaningProgress != nil }
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let total = coordinator.totalCleanableBytes
        let name = AppEnvironment.displayName
        let state = Self.iconState(totalBytes: total, isCleaning: isCleaning)
        let image = AppEnvironment.isSandbox
            ? NSImage(systemSymbolName: "testtube.2", accessibilityDescription: name)
            : Self.menuBarIcon(state, accessibilityDescription: name)
        image?.isTemplate = true
        button.image = image
        // Same digits as the panel: monospaced, so the icon does not shift as the size changes.
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        button.attributedTitle = NSAttributedString(
            string: Self.title(totalBytes: total, isSandbox: AppEnvironment.isSandbox), attributes: [.font: font]
        )
        let detail = total > 0
            ? String(localized: "statusItem.cleanable \(SizeFormatter.string(fromBytes: total))")
            : String(localized: "statusItem.clean")
        button.toolTip = "\(name): \(detail)"
        button.setAccessibilityLabel("\(name), \(detail)")
    }

    /// Re-runs whenever any editor's scan result changes (what `totalCleanableBytes` is built from) or a clean
    /// starts or ends.
    private func observeTotal() {
        withObservationTracking {
            _ = coordinator.totalCleanableBytes
            _ = isCleaning
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateButton()
                self?.observeTotal()
            }
        }
    }

    // MARK: - Clicks

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            onLeftClick()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        add(PanelText.menuSettings, #selector(openSettings), key: ",")
        add(PanelText.menuShowWelcome, #selector(showWelcome))
        add(PanelText.menuAbout, #selector(showAbout))
        menu.addItem(.separator())
        add(PanelText.menuReportBug, #selector(reportBug))
        add(PanelText.menuSaveDiagnostics, #selector(saveDiagnostics))
        add(PanelText.menuRefresh, #selector(refreshAll))
        menu.addItem(.separator())
        add(PanelText.menuQuit, #selector(quit), key: "q")
        // Assigning the menu only for this click keeps left clicks going to `statusItemClicked`.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openSettings() { windows.showSettings() }
    @objc private func showWelcome() { windows.showWelcome() }
    @objc private func showAbout() { windows.showAbout() }
    @objc private func reportBug() { showResult(diagnostics().reportBug()) }
    @objc private func saveDiagnostics() { showResult(diagnostics().saveToDesktop()) }

    @objc private func refreshAll() {
        Task { for editor in coordinator.models { await editor.rescan() } }
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }

    /// "Скопировано" / "Сохранено": the menu has no place for a note, so a small alert says what happened.
    private func showResult(_ text: String) {
        let alert = NSAlert()
        alert.messageText = PanelText.diagnosticsAlertTitle
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
