import Foundation

/// Numbers behind the undo banner's strip and ring, computed from the *remaining* time of the real undo
/// window (the view model's deadline) so the visuals can never drift from it.
public struct UndoCountdown: Sendable, Equatable {
    public let total: TimeInterval
    public let warningWindow: TimeInterval

    public init(total: TimeInterval, warningWindow: TimeInterval = GestureTuning.standard.undoWarningWindow) {
        self.total = max(total, 0.001)
        self.warningWindow = warningWindow
    }

    /// 1 at the start of the window, 0 at its end.
    public func fraction(remaining: TimeInterval) -> Double {
        min(1, max(0, remaining / total))
    }

    /// Whole seconds left, rounded up: "5" for the first second, "1" for the last, never below 1 while open.
    public func seconds(remaining: TimeInterval) -> Int {
        remaining <= 0 ? 0 : max(1, Int(remaining.rounded(.up)))
    }

    /// Last `warningWindow` seconds: colour warms from calm to warm.
    public func warmth(remaining: TimeInterval) -> Double {
        guard warningWindow > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / warningWindow))
    }
}
