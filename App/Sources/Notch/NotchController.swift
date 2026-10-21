import AppKit
import SwiftUI
import AppCore

/// Drives the notch panel from the pointer position.
///
/// There is no hit-zone window: hovering is detected from `NSEvent.mouseLocation`, fed by global/local
/// mouse-move monitors (mouse monitors need no permission; keyboard events are never observed) plus a
/// fallback timer that runs only while a decision is pending (30 Hz) or the panel is open (60 Hz).
/// While collapsed the single panel window ignores the mouse, so clicks at the top of the screen always
/// reach the menu bar, window buttons and other apps. The window is created once, never activates the
/// app and never becomes key; only its SwiftUI content animates.
@MainActor
final class NotchController {
    private let model: CleaningViewModel
    private let settings: AppSettings
    let state = NotchState()
    private var intent = HoverIntent()

    private var panel: NotchWindow?
    private var layout: NotchLayout?
    private var menuBarVisible = true
    private var lastMenuBarHeight: CGFloat = 24
    private var isEnabled = false

    private var eventMonitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var shrinkTask: Task<Void, Never>?

    private lazy var hotKey = GlobalHotKey(
        id: 1, keyCode: GlobalHotKey.optionCommandK.keyCode, modifiers: GlobalHotKey.optionCommandK.modifiers
    ) { [weak self] in self?.toggleFromHotKey() }

    init(model: CleaningViewModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
    }

    func start() {
        settings.onNotchSettingsChange = { [weak self] in self?.applySettings() }
        state.onExpandedHeightChange = { [weak self] height in self?.fitWindow(toExpandedHeight: height) }

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        applySettings()
    }

    // MARK: - Enabling

    private func applySettings() {
        let enabled = settings.showNotchPanel
        if enabled != isEnabled {
            isEnabled = enabled
            enabled ? enable() : disable()
        }
        if enabled { tick() }
    }

    private func enable() {
        makePanelIfNeeded()
        refreshScreen()
        panel?.orderFrontRegardless()
        installMonitors()
        hotKey.register()
    }

    private func disable() {
        if intent.isOpen { apply(intent.toggle(pointerInside: false, now: now)) }
        removeMonitors()
        setTimer(interval: 0)
        hotKey.unregister()
        panel?.orderOut(nil)
    }

    private func makePanelIfNeeded() {
        guard panel == nil else { return }
        let host = PanelHostingView(rootView: NotchRootView(state: state, model: model))
        let panel = NotchWindow(contentView: host)
        panel.ignoresMouseEvents = true
        self.panel = panel
    }

    // MARK: - Pointer

    private func installMonitors() {
        guard eventMonitors.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.tick() }
            return event
        }) { eventMonitors.append(monitor) }
        // Global click events only arrive for clicks outside this app's windows, i.e. outside the panel.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { eventMonitors.append(monitor) }
    }

    private func removeMonitors() {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors.removeAll()
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var pointerInside: Bool {
        guard let layout else { return false }
        return NotchGeometry.isPointerInside(
            NSEvent.mouseLocation, activationZone: layout.hitZone, openPanel: intent.isOpen ? panel?.frame : nil
        )
    }

    private func tick() {
        guard isEnabled else { return }
        if currentMenuBarVisibility() != menuBarVisible { refreshScreen() }
        let allowed = NotchPolicy.isAutoOpenAllowed(
            menuBarVisible: menuBarVisible, openOnHoverInFullScreen: settings.openOnHoverInFullScreen
        )
        if let action = intent.update(pointerInside: pointerInside, autoOpenAllowed: allowed, isBusy: model.isBusy, now: now) {
            apply(action)
        }
        updateTimer()
    }

    private func toggleFromHotKey() {
        guard isEnabled else { return }
        apply(intent.toggle(pointerInside: pointerInside, now: now))
        updateTimer()
    }

    private func clickedOutside() {
        guard intent.isOpen, !pointerInside else { return }
        if let action = intent.clickOutside(isBusy: model.isBusy) { apply(action) }
        updateTimer()
    }

    private func updateTimer() {
        setTimer(interval: intent.isOpen ? 1.0 / 60 : intent.isPending ? 1.0 / 30 : 0)
    }

    private func setTimer(interval: TimeInterval) {
        guard interval != timerInterval else { return }
        timer?.invalidate()
        timer = nil
        timerInterval = interval
        guard interval > 0 else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Open / close

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func apply(_ action: HoverIntent.Action) {
        guard let panel, let layout else { return }
        shrinkTask?.cancel()
        switch action {
        case .open:
            panel.setFrame(layout.windowFrame(height: state.expandedHeight), display: false)
            panel.ignoresMouseEvents = false
            withAnimation(NotchAnimation.open(reduceMotion: reduceMotion)) { state.isExpanded = true }
            Task { await model.panelDidAppear() }
        case .close:
            panel.ignoresMouseEvents = true
            if model.isConfirming { model.cancelClean() }
            withAnimation(NotchAnimation.close(reduceMotion: reduceMotion)) {
                state.isExpanded = false
                state.isDetailsExpanded = false
            }
            scheduleShrink(to: state.collapsedWindowHeight)
        }
    }

    /// Grows the window at once (content is top-anchored, so nothing moves); shrinks only after the
    /// shape animation has finished, so the animation is never clipped.
    private func fitWindow(toExpandedHeight height: CGFloat) {
        guard intent.isOpen, let panel, let layout else { return }
        if height > panel.frame.height {
            shrinkTask?.cancel()
            panel.setFrame(layout.windowFrame(height: height), display: true)
        } else {
            scheduleShrink(to: height)
        }
    }

    private func scheduleShrink(to height: CGFloat) {
        shrinkTask?.cancel()
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, let panel = self.panel, let layout = self.layout else { return }
            let target = self.intent.isOpen ? self.state.expandedHeight : self.state.collapsedWindowHeight
            if target < panel.frame.height { panel.setFrame(layout.windowFrame(height: target), display: true) }
        }
    }

    // MARK: - Screens

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshScreen()
                self?.tick()
            }
        }
        observers.append((center, token))
    }

    private func currentMenuBarVisibility() -> Bool {
        guard let screen = NSScreen.screens.first else { return true }
        return NotchPolicy.isMenuBarVisible(
            screenFrame: screen.frame, visibleFrame: screen.visibleFrame, systemReportsVisible: NSMenu.menuBarVisible()
        )
    }

    private func refreshScreen() {
        guard let screen = NSScreen.screens.first else { return }
        menuBarVisible = currentMenuBarVisibility()
        if menuBarVisible { lastMenuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY }
        let shownMenuBarHeight = max(lastMenuBarHeight, screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let layout = NotchGeometry.layout(
            for: ScreenDescriptor(screen),
            topInset: NotchPolicy.topInset(menuBarVisible: menuBarVisible, menuBarHeight: shownMenuBarHeight)
        )
        self.layout = layout
        state.apply(layout, menuBarVisible: menuBarVisible)
        let height = intent.isOpen ? state.expandedHeight : state.collapsedWindowHeight
        panel?.setFrame(layout.windowFrame(height: height), display: true)
    }
}

enum NotchAnimation {
    static func open(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.82)
    }

    static func close(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.9)
    }
}

/// Borderless, non-activating panel above the menu bar, on every Space and over full-screen apps.
final class NotchWindow: NSPanel {
    init(contentView: NSView) {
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
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that accepts the first click without activating the app and ignores safe areas, so the
/// content's top padding is exactly what the layout computed.
final class PanelHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        safeAreaRegions = []
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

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
