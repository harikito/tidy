import Foundation

/// What the notch panel does when the user switches Spaces: nothing to its state.
///
/// The panel window joins all Spaces, so it stays on screen while the desktops slide underneath, like the
/// Dynamic Island. An open panel stays open (hover, confirmation, undo and progress are untouched) and only
/// gets one soft "nudge"; a closed panel ignores the switch. A series of quick switches gives a single nudge:
/// a switch within `debounceInterval` of the previous one is part of the same series.
public struct SpaceChangeCoordinator: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Play the short scale response; the panel's state does not change.
        case nudge
    }

    public let debounceInterval: TimeInterval
    private var lastChange: TimeInterval?

    public init(debounceInterval: TimeInterval = 0.3) {
        self.debounceInterval = debounceInterval
    }

    public mutating func spaceDidChange(panelOpen: Bool, reduceMotion: Bool, now: TimeInterval) -> Action? {
        let continuesSeries = lastChange.map { now - $0 < debounceInterval } ?? false
        lastChange = now
        guard panelOpen, !reduceMotion, !continuesSeries else { return nil }
        return .nudge
    }
}
