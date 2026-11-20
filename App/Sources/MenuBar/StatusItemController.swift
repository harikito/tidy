import AppKit
import SwiftUI
import Observation
import AppCore

/// The menu bar icon and its popover. Replaces `MenuBarExtra`: the icon shows how much can be freed across
/// all editors ("7 ГБ"), left click opens the panel, right click opens a small menu.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let coordinator: CleaningCoordinator
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()

    init<Content: View>(coordinator: CleaningCoordinator, content: Content) {
        self.coordinator = coordinator
        super.init()

        let host = NSHostingController(rootView: content)
        // The popover follows the SwiftUI content's size (editor list on/off, confirmations, status screens).
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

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
            togglePopover(relativeTo: sender)
        }
    }

    /// Shows the popover (a second launch or a re-open asks for it); does nothing when it is already open.
    func showPopover() {
        guard !popover.isShown, let button = statusItem.button else { return }
        togglePopover(relativeTo: button)
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // An accessory app must be active for the popover's checkboxes and buttons to take the first click.
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showMenu() {
        let menu = NSMenu()
        let refresh = NSMenuItem(title: "Обновить размеры", action: #selector(refreshAll), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Выйти", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        // Assigning the menu only for this click keeps left clicks going to `statusItemClicked`.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func refreshAll() {
        Task { await coordinator.refreshAll(reason: .manual) }
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        Task {
            for editor in coordinator.models { await editor.panelDidAppear() }
            await coordinator.refreshAll(reason: .manual)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        for editor in coordinator.models { editor.panelDidClose() }
        if coordinator.isConfirmingClean { coordinator.cancelCleanAll() }
    }
}
