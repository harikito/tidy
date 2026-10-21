import Foundation

/// What the notch panel does when the user switches Spaces.
///
/// `idle → closing (close animation) → settling (desktop settles) → idle`, then either reopen with the normal
/// open animation or stay closed. A series of quick switches restarts the countdown without extra closes.
/// When a clean is being confirmed or the undo window is open, the panel always comes back (its state is
/// kept by the caller); otherwise it comes back only if the pointer is still over the notch area.
public struct SpaceChangeCoordinator: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Play the short close animation, but keep the panel logically open.
        case hide
        /// Play the open animation again.
        case reopen
        /// The pointer has gone: close the panel for real.
        case finishClosed
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case closing(since: TimeInterval)
        case settling(since: TimeInterval)
    }

    public let closeDuration: TimeInterval
    public let settleDuration: TimeInterval
    public private(set) var phase: Phase = .idle
    private var restoreOpen = false
    private var keepOpen = false

    public init(closeDuration: TimeInterval = 0.22, settleDuration: TimeInterval = 0.2) {
        self.closeDuration = closeDuration
        self.settleDuration = settleDuration
    }

    public var isTransitioning: Bool { phase != .idle }

    public mutating func spaceDidChange(panelOpen: Bool, isBusy: Bool, now: TimeInterval) -> Action? {
        let startsSeries = phase == .idle
        if startsSeries {
            restoreOpen = panelOpen
            keepOpen = panelOpen && isBusy
        } else {
            keepOpen = keepOpen || (restoreOpen && isBusy)
        }
        guard restoreOpen else {
            phase = .idle
            return nil
        }
        phase = .closing(since: now)
        return startsSeries ? .hide : nil
    }

    /// The user decided explicitly (hotkey, click outside) while a transition was running: drop it.
    public mutating func cancel() {
        phase = .idle
        restoreOpen = false
        keepOpen = false
    }

    public mutating func tick(pointerInside: Bool, now: TimeInterval) -> Action? {
        switch phase {
        case .idle:
            return nil
        case .closing(let since):
            if now - since >= closeDuration { phase = .settling(since: now) }
            return nil
        case .settling(let since):
            guard now - since >= settleDuration else { return nil }
            let reopen = keepOpen || pointerInside
            phase = .idle
            restoreOpen = false
            keepOpen = false
            return reopen ? .reopen : .finishClosed
        }
    }
}
