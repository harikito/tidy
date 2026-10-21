import AppKit
import SwiftUI
import AppCore

/// Owns the two notch windows: a small always-on hit zone and the big panel.
///
/// Both windows are created once and only re-framed when screens change. The panel never becomes key
/// (it cannot steal focus) and ignores the mouse while collapsed, so clicks fall through to the menu bar.
@MainActor
final class NotchController {
    private let model: CleaningViewModel
    private let settings: AppSettings
    private let state = NotchState()
    private let hover = HoverIntent(openDelay: .milliseconds(100), closeDelay: .milliseconds(300))
    private lazy var hotKey = GlobalHotKey(
        id: 1, keyCode: GlobalHotKey.optionCommandK.keyCode, modifiers: GlobalHotKey.optionCommandK.modifiers
    ) { [weak self] in self?.hover.toggle() }

    private var panel: NotchWindow?
    private var hitZone: NotchWindow?
    private var observers: [NSObjectProtocol] = []

    init(model: CleaningViewModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
    }

    func start() {
        hover.isPinned = { [weak model] in model?.isBusy ?? false }
        hover.onOpen = { [weak self] in self?.setExpanded(true) }
        hover.onClose = { [weak self] in self?.setExpanded(false) }
        settings.onShowNotchPanelChange = { [weak self] in self?.setEnabled($0) }

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.relayout() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.relayout() } })

        setEnabled(settings.showNotchPanel)
    }

    // MARK: - Private

    private func setEnabled(_ enabled: Bool) {
        if enabled {
            makeWindowsIfNeeded()
            relayout()
            panel?.orderFrontRegardless()
            hitZone?.orderFrontRegardless()
            hotKey.register()
        } else {
            hover.close()
            hotKey.unregister()
            panel?.orderOut(nil)
            hitZone?.orderOut(nil)
        }
    }

    private func makeWindowsIfNeeded() {
        guard panel == nil else { return }

        let panelHost = TrackingHostingView(rootView: NotchRootView(state: state, model: model))
        panelHost.onHoverChange = { [weak self] inside in
            guard let self, self.state.isExpanded || !inside else { return }
            inside ? self.hover.pointerEntered(.panel) : self.hover.pointerExited(.panel)
        }
        let panel = NotchWindow(contentView: panelHost, levelOffset: 2)
        panel.ignoresMouseEvents = true
        self.panel = panel

        let zoneView = TrackingHostingView(rootView: Color.clear)
        zoneView.onHoverChange = { [weak self] inside in
            inside ? self?.hover.pointerEntered(.hitZone) : self?.hover.pointerExited(.hitZone)
        }
        let hitZone = NotchWindow(contentView: zoneView, levelOffset: 1)
        hitZone.ignoresMouseEvents = false
        self.hitZone = hitZone
    }

    private func relayout() {
        guard let screen = NSScreen.screens.first else { return }
        let layout = NotchGeometry.layout(for: ScreenDescriptor(screen))
        state.apply(layout)
        panel?.setFrame(layout.panelFrame, display: true)
        hitZone?.setFrame(layout.hitZone, display: true)
    }

    private func setExpanded(_ expanded: Bool) {
        state.isExpanded = expanded
        panel?.ignoresMouseEvents = !expanded
        if expanded {
            Task { await model.panelDidAppear() }
        }
    }
}

/// Borderless, non-activating panel above the menu bar, on every Space and over full-screen apps.
final class NotchWindow: NSPanel {
    init(contentView: NSView, levelOffset: Int) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.contentView = contentView
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + levelOffset)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view with a single cheap tracking area over its bounds; accepts the first click without
/// activating the app, so buttons work while another app stays frontmost.
final class TrackingHostingView<Content: View>: NSHostingView<Content> {
    var onHoverChange: (Bool) -> Void = { _ in }
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange(true) }
    override func mouseExited(with event: NSEvent) { onHoverChange(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension ScreenDescriptor {
    init(_ screen: NSScreen) {
        self.init(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width
        )
    }
}
