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

    /// The icon is the panel itself in miniature: a small solid pill, like the island it opens. A template
    /// image, so the system draws it dark or light with the menu bar.
    static func islandIcon(accessibilityDescription: String) -> NSImage {
        let canvas = NotchTheme.Size.menuBarIcon
        let pill = NotchTheme.Size.menuBarPill
        let image = NSImage(size: canvas, flipped: false) { rect in
            let frame = NSRect(
                x: rect.midX - pill.width / 2, y: rect.midY - pill.height / 2, width: pill.width, height: pill.height
            )
            NSColor.black.setFill()
            NSBezierPath(roundedRect: frame, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            return true
        }
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let total = coordinator.totalCleanableBytes
        let name = AppEnvironment.displayName
        let image = AppEnvironment.isSandbox
            ? NSImage(systemSymbolName: "testtube.2", accessibilityDescription: name)
            : Self.islandIcon(accessibilityDescription: name)
        image?.isTemplate = true
        button.image = image
        // Same digits as the panel: monospaced, so the icon does not shift as the size changes.
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        button.attributedTitle = NSAttributedString(
            string: Self.title(totalBytes: total, isSandbox: AppEnvironment.isSandbox), attributes: [.font: font]
        )
        let detail = total > 0 ? "можно освободить \(SizeFormatter.string(fromBytes: total))" : "кеш чист"
        button.toolTip = "\(name): \(detail)"
        button.setAccessibilityLabel("\(name), \(detail)")
    }

    /// Re-runs whenever any editor's scan result changes, which is what `totalCleanableBytes` is built from.
    private func observeTotal() {
        withObservationTracking {
            _ = coordinator.totalCleanableBytes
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
