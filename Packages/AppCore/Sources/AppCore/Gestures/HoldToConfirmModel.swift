import Foundation

/// Pure "hold the button to clean" logic: press, keep holding for `duration`, and it confirms once.
/// Releasing or leaving the button earlier cancels; a disabled button (busy, app running) ignores presses.
public struct HoldToConfirmModel: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case confirmed
        case cancelled
    }

    public let duration: TimeInterval
    public private(set) var pressedAt: TimeInterval?

    public init(duration: TimeInterval = GestureTuning.standard.holdDuration) {
        self.duration = duration
    }

    public var isHolding: Bool { pressedAt != nil }

    /// 0…1 while holding, 0 otherwise.
    public func progress(now: TimeInterval) -> Double {
        guard let pressedAt, duration > 0 else { return 0 }
        return min(1, max(0, (now - pressedAt) / duration))
    }

    /// Returns false when the press is ignored (disabled, or already holding).
    public mutating func press(now: TimeInterval, isEnabled: Bool) -> Bool {
        guard isEnabled, pressedAt == nil else { return false }
        pressedAt = now
        return true
    }

    /// Call on every frame while holding; confirms exactly once when the time is up.
    public mutating func update(now: TimeInterval, isEnabled: Bool = true) -> Outcome? {
        guard pressedAt != nil else { return nil }
        guard isEnabled else { return cancel() }
        guard progress(now: now) >= 1 else { return nil }
        pressedAt = nil
        return .confirmed
    }

    public mutating func release(now: TimeInterval) -> Outcome? {
        guard pressedAt != nil else { return nil }
        if progress(now: now) >= 1 {
            pressedAt = nil
            return .confirmed
        }
        return cancel()
    }

    /// Pointer left the button while holding.
    public mutating func pointerExited() -> Outcome? { cancel() }

    private mutating func cancel() -> Outcome? {
        guard pressedAt != nil else { return nil }
        pressedAt = nil
        return .cancelled
    }
}
