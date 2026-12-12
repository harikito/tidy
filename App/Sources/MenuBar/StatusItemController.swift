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

    /// What the icon shows: the word with the size next to it, the word alone, or a dimmed word while cleaning.
    enum IconState: CaseIterable {
        case cleanable, clean, cleaning
    }

    /// Font of the size next to the icon. Same digits as the panel: monospaced, so the icon does not shift as
    /// the size changes.
    static var titleFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    }

    /// The hand-drawn word "tidy" of the app logo (`MenuBarWord`, made by `Scripts/make-menubar-word.swift`).
    /// Dimmed while a clean runs. A template image, so the system draws it dark or light with the menu bar and
    /// when highlighted.
    ///
    /// The status button centres the image and the title separately, so the canvas is made tall enough to put
    /// the word's baseline on the title's baseline with the tail of the "y" inside it.
    static func menuBarIcon(_ state: IconState, accessibilityDescription: String) -> NSImage {
        typealias Metrics = NotchTheme.MenuBarIcon
        guard let word = NSImage(named: Metrics.wordAsset) else {
            assertionFailure("missing \(Metrics.wordAsset) in the asset catalog")
            return NSImage(size: .zero)
        }
        // The button centres the title's capitals, so its baseline sits half a cap height below the middle
        // (measured on a real status button; centring the whole line box put the word 0.5 pt too low).
        let lift = titleFont.capHeight / 2
        let below = Metrics.wordBaseline
        let above = word.size.height - below
        let height = (2 * max(above - lift, below + lift)).rounded(.up)
        let alpha = state == .cleaning ? Metrics.cleaningOpacity : 1
        let image = NSImage(size: NSSize(width: word.size.width.rounded(.up), height: height), flipped: false) { _ in
            // On the pixel grid of the screen it is drawn for (1x or 2x), like the text next to it.
            let scale = max(1, NSGraphicsContext.current?.cgContext.userSpaceToDeviceSpaceTransform.d.magnitude ?? 1)
            let origin = NSPoint(x: 0, y: ((height / 2 - lift - below) * scale).rounded() / scale)
            word.draw(in: NSRect(origin: origin, size: word.size), from: .zero, operation: .sourceOver, fraction: alpha)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    /// Cleaning wins over the size: the word dims while any editor is clearing, then the size decides.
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
        button.attributedTitle = NSAttributedString(
            string: Self.title(totalBytes: total, isSandbox: AppEnvironment.isSandbox), attributes: [.font: Self.titleFont]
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
