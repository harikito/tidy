import AppKit
import SwiftUI
import AppCore

/// Drives the notch panel from the pointer position.
///
/// There is no hit-zone window: hovering is detected from `NSEvent.mouseLocation`, fed by global/local
/// mouse-move monitors (mouse monitors need no permission; keyboard events are never observed) plus a
/// fallback timer that runs only while a decision is pending (30 Hz) or the panel is open (60 Hz).
/// The single panel window is created once at its maximum size and only re-framed when the screen geometry
/// changes, never while the content animates: an earlier version resized it with the content, and AppKit
/// and SwiftUI then re-ran constraint passes until AppKit aborted. Mouse events are accepted only while the
/// panel is open and the pointer is over the visible shape, so clicks anywhere else (menu bar, window
/// buttons, other apps) always reach the system. The window never activates the app or becomes key.
@MainActor
final class NotchController {
    private let model: CleaningViewModel
    private let settings: AppSettings
    let state = NotchState()
    private var intent = HoverIntent()
    private var space = SpaceChangeCoordinator(
        closeDuration: NotchMotion.spaceCloseDuration, settleDuration: NotchMotion.spaceSettle
    )

    private var panel: NotchWindow?
    private var layout: NotchLayout?
    private var menuBarVisible = true
    private var lastMenuBarHeight: CGFloat = 24
    private var isEnabled = false

    private var eventMonitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0

    private lazy var hotKey = GlobalHotKey(
        id: 1, keyCode: GlobalHotKey.optionCommandK.keyCode, modifiers: GlobalHotKey.optionCommandK.modifiers
    ) { [weak self] in self?.toggleFromHotKey() }

    init(model: CleaningViewModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
    }

    func start() {
        settings.onNotchSettingsChange = { [weak self] in self?.applySettings() }

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        let workspace = NSWorkspace.shared.notificationCenter
        let spaceToken = workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.spaceDidChange() } }
        observers.append((workspace, spaceToken))
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        applySettings()
    }

    // MARK: - Enabling

    private func applySettings() {
        state.diskRingMode = settings.diskRingMode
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
        // The hosting view sits inside a plain container so SwiftUI never drives the window's size.
        let host = PanelHostingView(rootView: NotchRootView(state: state, model: model))
        host.autoresizingMask = [.width, .height]
        let container = NSView()
        container.autoresizesSubviews = true
        container.addSubview(host)
        let panel = NotchWindow(contentView: container)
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

    /// The visible black shape while open, in screen coordinates (the window itself is larger).
    private var openShapeFrame: CGRect? {
        guard intent.isOpen, let layout else { return nil }
        return layout.windowFrame(height: state.expandedHeight)
    }

    private var pointerInside: Bool {
        guard let layout else { return false }
        return NotchGeometry.isPointerInside(
            NSEvent.mouseLocation, activationZone: layout.hitZone, openPanel: openShapeFrame
        )
    }

    /// Accept clicks only over the open shape; everywhere else the window is transparent to the mouse.
    private func updateMouseCapture() {
        let capture = state.isExpanded && (openShapeFrame?.contains(NSEvent.mouseLocation) ?? false)
        if panel?.ignoresMouseEvents == capture { panel?.ignoresMouseEvents = !capture }
    }

    private func tick() {
        guard isEnabled else { return }
        updatePointerNearNotch()
        if space.isTransitioning {
            if let action = space.tick(pointerInside: pointerInside, now: now) { applySpace(action) }
            updateMouseCapture()
            updateTimer()
            return
        }
        if currentMenuBarVisibility() != menuBarVisible { refreshScreen() }
        let allowed = NotchPolicy.isAutoOpenAllowed(
            menuBarVisible: menuBarVisible, openOnHoverInFullScreen: settings.openOnHoverInFullScreen
        )
        if let action = intent.update(pointerInside: pointerInside, autoOpenAllowed: allowed, isBusy: model.isBusy, now: now) {
            apply(action)
        }
        updateMouseCapture()
        updateTimer()
    }

    private func updatePointerNearNotch() {
        guard let layout else { return }
        let near = NotchGeometry.isPointerInside(NSEvent.mouseLocation, activationZone: layout.hitZone, openPanel: nil)
        guard near != state.isPointerNearNotch else { return }
        withAnimation(NotchMotion.ringFade) { state.isPointerNearNotch = near }
    }

    // MARK: - Space changes

    /// Before: a Space switch only re-ran the layout. The window (on all Spaces) was hidden and re-shown by
    /// the window server with the panel already open, so it popped back without any transition. Now the
    /// panel plays a short close, waits for the desktop to settle, and reopens with the normal animation.
    private func spaceDidChange() {
        guard isEnabled else { return }
        refreshScreen()
        if let action = space.spaceDidChange(panelOpen: intent.isOpen, isBusy: model.isBusy, now: now) {
            applySpace(action)
        }
        updateMouseCapture()
        updateTimer()
    }

    private func applySpace(_ action: SpaceChangeCoordinator.Action) {
        switch action {
        case .hide:
            panel?.ignoresMouseEvents = true
            withAnimation(NotchMotion.choose(NotchMotion.spaceClose, reduceMotion: reduceMotion)) { state.isExpanded = false }
        case .reopen:
            // Next run-loop turn, after the window is back on screen: the change animates instead of snapping.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.intent.isOpen, !self.state.isExpanded else { return }
                withAnimation(NotchMotion.choose(NotchMotion.open, reduceMotion: self.reduceMotion)) { self.state.isExpanded = true }
            }
        case .finishClosed:
            if let close = intent.clickOutside(isBusy: false) { apply(close) }
        }
    }

    private func toggleFromHotKey() {
        guard isEnabled else { return }
        space.cancel()
        apply(intent.toggle(pointerInside: pointerInside, now: now))
        updateMouseCapture()
        updateTimer()
    }

    private func clickedOutside() {
        guard intent.isOpen, !pointerInside else { return }
        if let action = intent.clickOutside(isBusy: model.isBusy) {
            space.cancel()
            apply(action)
        }
        updateTimer()
    }

    private func updateTimer() {
        // A Space transition must keep ticking until it settles, even with the panel closed.
        setTimer(interval: intent.isOpen || space.isTransitioning ? 1.0 / 60 : intent.isPending ? 1.0 / 30 : 0)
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
        switch action {
        case .open:
            withAnimation(NotchMotion.choose(NotchMotion.open, reduceMotion: reduceMotion)) { state.isExpanded = true }
            Task { await model.panelDidAppear() }
        case .close:
            panel?.ignoresMouseEvents = true
            if model.isConfirming { model.cancelClean() }
            withAnimation(NotchMotion.choose(NotchMotion.close, reduceMotion: reduceMotion)) {
                state.isExpanded = false
                state.isDetailsExpanded = false
            }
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
        applyLayout(NotchGeometry.layout(
            for: ScreenDescriptor(screen),
            topInset: NotchPolicy.topInset(menuBarVisible: menuBarVisible, menuBarHeight: shownMenuBarHeight)
        ))
    }

    /// The only place the window frame changes: once per geometry change, deferred out of any layout pass.
    private func applyLayout(_ layout: NotchLayout) {
        guard layout != self.layout else { return }
        self.layout = layout
        state.apply(layout, menuBarVisible: menuBarVisible)
        let frame = layout.panelFrame
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel, panel.frame != frame else { return }
            panel.setFrame(frame, display: false)
        }
    }
}

#if DEBUG
extension NotchController {
    func debugToggle() { toggleFromHotKey() }

    var debugPanelView: NSView? { panel?.contentView }

    /// Same handler as `NSWorkspace.activeSpaceDidChangeNotification`.
    func debugSpaceChange() { spaceDidChange() }

    var debugIsSettledOpen: Bool { intent.isOpen }

    var debugStateDescription: String {
        "space=\(space.phase) intentOpen=\(intent.isOpen) expanded=\(state.isExpanded) busy=\(model.isBusy) pointerInside=\(pointerInside)"
    }

    /// Not mid-transition, and the visible state matches the logical one.
    var debugIsSettled: Bool { !space.isTransitioning && intent.isOpen == state.isExpanded }

    /// Same animation the "Что удалится" button uses.
    func debugToggleDetails() {
        withAnimation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion)) { state.isDetailsExpanded.toggle() }
    }

    /// Simulates a screen / Space change without touching real displays.
    func debugRelayout(screen: ScreenDescriptor, menuBarVisible visible: Bool) {
        menuBarVisible = visible
        applyLayout(NotchGeometry.layout(
            for: screen, topInset: NotchPolicy.topInset(menuBarVisible: visible, menuBarHeight: 33)
        ))
    }
}
#endif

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
