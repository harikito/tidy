import Foundation

/// Pure state machine deciding when the notch panel opens and closes.
///
/// The caller feeds it the pointer position as a single "inside" flag (inside the union of the activation
/// zone and the open panel), the current time and the app state, on every pointer move and timer tick.
/// No timers live here, which keeps it deterministic and testable.
public struct HoverIntent: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case open
        case close
    }

    public struct Configuration: Sendable, Equatable {
        public var openDelay: TimeInterval = 0.1
        public var closeDelay: TimeInterval = 0.3
        /// After opening, the panel stays at least this long even if the pointer leaves.
        public var minimumOpenDuration: TimeInterval = 0.4

        public init() {}
    }

    public let configuration: Configuration
    public private(set) var isOpen = false
    public private(set) var openedManually = false
    /// Opened by a click on the menu bar icon: it stays until a click outside, Esc or the icon again, and the
    /// pointer leaving does not close it.
    public private(set) var isPinned = false
    private var enteredAt: TimeInterval?
    private var leftAt: TimeInterval?
    private var openedAt: TimeInterval = 0
    private var pointerVisitedSinceOpen = false

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// True while a decision is pending (debouncing an open or counting down a close); callers poll faster then.
    public var isPending: Bool { enteredAt != nil || leftAt != nil }

    public mutating func update(
        pointerInside: Bool, autoOpenAllowed: Bool, isBusy: Bool, now: TimeInterval
    ) -> Action? {
        guard isOpen else {
            guard pointerInside, autoOpenAllowed else {
                enteredAt = nil
                return nil
            }
            let start = enteredAt ?? now
            enteredAt = start
            return now - start >= configuration.openDelay ? openNow(at: now, manually: false, pointerInside: true) : nil
        }

        if pointerInside {
            leftAt = nil
            pointerVisitedSinceOpen = true
            return nil
        }
        guard !isPinned else { return nil }
        // Opened by hotkey with the pointer elsewhere: only leaving after a visit closes it.
        guard pointerVisitedSinceOpen else { return nil }
        let left = leftAt ?? now
        leftAt = left
        guard !isBusy,
              now - left >= configuration.closeDelay,
              now - openedAt >= configuration.minimumOpenDuration
        else { return nil }
        return closeNow()
    }

    /// Hotkey: opens (manually) or closes immediately.
    public mutating func toggle(pointerInside: Bool, now: TimeInterval) -> Action {
        isOpen ? closeNow() : openNow(at: now, manually: true, pointerInside: pointerInside)
    }

    /// Click on the menu bar icon: opens the panel pinned, pins one that hover opened, or closes a pinned one.
    /// `nil` when it only became pinned (already open).
    public mutating func togglePinned(now: TimeInterval) -> Action? {
        if isOpen && isPinned { return closeNow() }
        let wasOpen = isOpen
        let action = wasOpen ? nil : openNow(at: now, manually: true, pointerInside: true)
        isPinned = true
        leftAt = nil
        return action
    }

    /// A click anywhere outside the panel closes it, unless a clean or undo window is in progress.
    public mutating func clickOutside(isBusy: Bool) -> Action? {
        guard isOpen, !isBusy else { return nil }
        return closeNow()
    }

    private mutating func openNow(at now: TimeInterval, manually: Bool, pointerInside: Bool) -> Action {
        isOpen = true
        openedManually = manually
        openedAt = now
        enteredAt = nil
        leftAt = nil
        pointerVisitedSinceOpen = pointerInside
        return .open
    }

    private mutating func closeNow() -> Action {
        isOpen = false
        openedManually = false
        isPinned = false
        enteredAt = nil
        leftAt = nil
        pointerVisitedSinceOpen = false
        return .close
    }
}

/// When the panel may open by itself.
public enum NotchPolicy {
    /// With a hidden menu bar (full-screen app, auto-hide) macOS reveals its own menu bar and window buttons at
    /// the top edge, so hovering opens the panel there only if the user opted in.
    public static func isAutoOpenAllowed(menuBarVisible: Bool, openOnHoverInFullScreen: Bool) -> Bool {
        menuBarVisible || openOnHoverInFullScreen
    }

    /// The menu bar counts as visible only if the system says so and it actually takes space on the screen.
    public static func isMenuBarVisible(screenFrame: CGRect, visibleFrame: CGRect, systemReportsVisible: Bool) -> Bool {
        systemReportsVisible && screenFrame.maxY - visibleFrame.maxY > 0.5
    }

    /// Gap between the screen top and the panel: none when attached to the notch, the system menu bar's
    /// height when the menu bar is hidden (it slides in there on hover).
    public static func topInset(menuBarVisible: Bool, menuBarHeight: CGFloat) -> CGFloat {
        menuBarVisible ? 0 : max(0, menuBarHeight)
    }
}
