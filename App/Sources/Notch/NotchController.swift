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
    private let coordinator: CleaningCoordinator
    /// The editor whose cleaning stages the panel shows; follows `coordinator.activeModel` (during a clean,
    /// the editor being cleaned).
    private var model: CleaningViewModel
    private let settings: AppSettings
    private let haptics: any HapticsProviding
    let state = NotchState()
    private var gestures: NotchGestures
    /// One gesture state per editor, so a swipe or hint never carries over from one editor to another.
    private var gesturesByProvider: [String: NotchGestures] = [:]
    private var host: PanelHostingView<NotchRootView>?
    private var intent = HoverIntent()
    private var space = SpaceChangeCoordinator(debounceInterval: NotchMotion.spaceNudgeDebounce)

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

    init(coordinator: CleaningCoordinator, settings: AppSettings, haptics: any HapticsProviding) {
        self.coordinator = coordinator
        self.settings = settings
        self.haptics = haptics
        let model = coordinator.activeModel
        self.model = model
        let gestures = NotchGestures(model: model, coordinator: coordinator, haptics: haptics, defaults: Self.hintDefaults)
        self.gestures = gestures
        gesturesByProvider[model.provider.id] = gestures
        state.gestures = gestures
    }

    /// Debug stress and gesture runs keep the one-time hint flag apart, so they never use up the real one.
    private static var hintDefaults: UserDefaults {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["APP_DEBUG_STRESS_NOTCH"] != nil || env["APP_DEBUG_GESTURE_SIM"] != nil,
           let scratch = UserDefaults(suiteName: "debug-gesture-runs") {
            scratch.removeObject(forKey: NotchGestures.hintShownKey)
            return scratch
        }
        #endif
        return .standard
    }

    /// Open panel must stay while a confirmation, a clean (of any editor), an undo window or a gesture is in
    /// progress.
    private var isBusy: Bool {
        coordinator.isAnyBusy || coordinator.isCleaningAll || coordinator.isConfirmingClean || gestures.isInteracting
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
        observeActiveModel()
    }

    // MARK: - Active editor

    private func observeActiveModel() {
        withObservationTracking {
            _ = coordinator.activeModel
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.activeModelDidChange()
                self?.observeActiveModel()
            }
        }
    }

    /// Follows the editor the coordinator cleans next. Every editor is on screen (the rows), so only the
    /// cleaning stages and the undo swipe hand over; a drag on the previous editor's card is dropped.
    private func activeModelDidChange() {
        let next = coordinator.activeModel
        guard next !== model else { return }
        if state.isExpanded {
            gestures.cancelAll()
            model.gestureDragCancelled()
        }
        model = next
        if let known = gesturesByProvider[next.provider.id] {
            gestures = known
        } else {
            let created = NotchGestures(model: next, coordinator: coordinator, haptics: haptics, defaults: Self.hintDefaults)
            gesturesByProvider[next.provider.id] = created
            gestures = created
        }
        state.gestures = gestures
        host?.rootView = NotchRootView(state: state, model: next, coordinator: coordinator)
    }

    // MARK: - Enabling

    private func applySettings() {
        state.confirmWithTwoClicks = settings.confirmWithTwoClicks
        coordinator.confirmsGestureWithTwoClicks = settings.confirmWithTwoClicks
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
        let host = PanelHostingView(rootView: NotchRootView(state: state, model: model, coordinator: coordinator))
        self.host = host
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
        // A panel opened from the menu bar icon works even with the hover panel switched off.
        guard isEnabled || intent.isOpen else { return }
        if currentMenuBarVisibility() != menuBarVisible { refreshScreen() }
        let allowed = NotchPolicy.isAutoOpenAllowed(
            menuBarVisible: menuBarVisible, openOnHoverInFullScreen: settings.openOnHoverInFullScreen
        ) && isEnabled
        if let action = intent.update(pointerInside: pointerInside, autoOpenAllowed: allowed, isBusy: isBusy, now: now) {
            apply(action)
        }
        updateMouseCapture()
        updateTimer()
    }

    // MARK: - Space changes

    /// The window joins all Spaces and stays put while the desktops slide underneath it, so the panel keeps
    /// its state: open stays open (hover, confirmation, undo and progress untouched), closed ignores the switch.
    /// Task 6.3 closed and reopened it here, which looked clumsy. Now an open panel gets one soft nudge per
    /// series of switches, and the usual hover rules keep running (pointer gone → normal close delay).
    private func spaceDidChange() {
        guard isEnabled else { return }
        model.spaceDidChange()
        refreshScreen()
        if space.spaceDidChange(panelOpen: intent.isOpen, reduceMotion: reduceMotion, now: now) == .nudge {
            nudge()
        }
        tick()
    }

    /// Scale 0.98 → 1 on a short spring; nothing else changes.
    private func nudge() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { state.nudgeScale = NotchMotion.spaceNudgeScale }
        // Next run-loop turn, so the jump to 0.98 is committed before the spring back to 1 starts.
        DispatchQueue.main.async { [weak self] in
            withAnimation(NotchMotion.spaceNudge) { self?.state.nudgeScale = 1 }
        }
    }

    // MARK: - Menu bar icon

    /// Left click on the menu bar icon: opens the panel pinned (it stays until a click outside, Esc or the
    /// icon again), pins one the pointer opened, or closes a pinned one. Works with "Показывать панель у
    /// выреза" switched off: that setting only controls opening by hover and by the hotkey.
    func togglePinnedFromStatusItem() {
        if !isEnabled { preparePanelWithoutHover() }
        if let action = intent.togglePinned(now: now) { apply(action) }
        updatePinnedKeyState()
        updateMouseCapture()
        updateTimer()
    }

    /// A second launch or a re-open of the app asks for the panel: shown pinned, never toggled shut.
    func showPinned() {
        guard !(intent.isOpen && intent.isPinned) else { return }
        togglePinnedFromStatusItem()
    }

    /// Panel window, screen layout and click monitors for a panel that is opened only by a click.
    private func preparePanelWithoutHover() {
        makePanelIfNeeded()
        refreshScreen()
        panel?.orderFrontRegardless()
        installMonitors()
    }

    /// While pinned the panel may take the keyboard (without activating the app) so Esc closes it.
    private func updatePinnedKeyState() {
        guard let panel else { return }
        let pinned = intent.isOpen && intent.isPinned
        panel.allowsKey = pinned
        panel.onEscape = { [weak self] in self?.escapePressed() }
        if pinned {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    private func escapePressed() {
        guard intent.isOpen, let action = intent.clickOutside(isBusy: isBusy) else { return }
        apply(action)
        updateTimer()
    }

    /// Without the hover setting nothing else needs the window or the monitors once the panel has closed.
    private func tearDownIfIdleAndDisabled() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !self.isEnabled, !self.intent.isOpen else { return }
            self.removeMonitors()
            self.setTimer(interval: 0)
            self.panel?.orderOut(nil)
        }
    }

    private func toggleFromHotKey() {
        guard isEnabled else { return }
        apply(intent.toggle(pointerInside: pointerInside, now: now))
        updateMouseCapture()
        updateTimer()
    }

    private func clickedOutside() {
        guard intent.isOpen, !pointerInside else { return }
        if let action = intent.clickOutside(isBusy: isBusy) { apply(action) }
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
        switch action {
        case .open:
            withAnimation(NotchMotion.choose(NotchMotion.open, reduceMotion: reduceMotion)) { state.isExpanded = true }
            Task {
                // Every editor's row is on screen: each one refreshes its running state and scans once.
                for editor in coordinator.models { await editor.panelDidAppear() }
                gestures.showHintIfNeeded(panelOpen: intent.isOpen, reduceMotion: reduceMotion)
            }
        case .close:
            panel?.ignoresMouseEvents = true
            gestures.cancelAll()
            for editor in coordinator.models { editor.panelDidClose() }
            if coordinator.isConfirmingClean { coordinator.cancelCleanAll() }
            withAnimation(NotchMotion.choose(NotchMotion.close, reduceMotion: reduceMotion)) {
                state.isExpanded = false
            }
            updatePinnedKeyState()
            if !isEnabled { tearDownIfIdleAndDisabled() }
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
            expandedSize: AppEnvironment.panelSizeOverride ?? NotchGeometry.defaultExpandedSize,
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

    var debugGestures: NotchGestures { gestures }

    /// Same handler as `NSWorkspace.activeSpaceDidChangeNotification`.
    func debugSpaceChange() { spaceDidChange() }

    var debugIsSettledOpen: Bool { intent.isOpen }

    var debugStateDescription: String {
        "intentOpen=\(intent.isOpen) expanded=\(state.isExpanded) busy=\(isBusy) pointerInside=\(pointerInside)"
    }

    /// The visible state matches the logical one and no nudge is left half-way.
    var debugIsSettled: Bool { intent.isOpen == state.isExpanded && state.nudgeScale == 1 }

    var debugIsExpanded: Bool { state.isExpanded }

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

    /// True only while the panel is pinned open from the menu bar icon, so Esc reaches it.
    var allowsKey = false
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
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
