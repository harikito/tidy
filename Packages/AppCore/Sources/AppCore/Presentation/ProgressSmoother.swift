import Foundation

/// Turns a jumpy real progress value into a smooth displayed one without ever running ahead of reality.
///
/// The displayed value eases toward `min(real progress, elapsed / minimumDuration)`:
/// - it never exceeds the real value, so the bar cannot claim work that has not happened;
/// - the time cap keeps a very fast operation on screen for at least `minimumDuration` while still showing
///   its real (already complete) value catching up, instead of a pre-drawn animation;
/// - it never decreases.
public struct ProgressSmoother: Sendable {
    public let minimumDuration: TimeInterval
    /// Exponential catch-up rate per second.
    public let catchUpRate: Double
    public private(set) var displayed: Double = 0
    private var startedAt: TimeInterval?
    private var lastStep: TimeInterval?

    public init(minimumDuration: TimeInterval = 0.7, catchUpRate: Double = 14) {
        self.minimumDuration = max(0, minimumDuration)
        self.catchUpRate = catchUpRate
    }

    public var isComplete: Bool { displayed >= 1 }

    public mutating func step(target: Double, now: TimeInterval) -> Double {
        let real = target.isNaN ? 0 : min(1, max(0, target))
        let start = startedAt ?? now
        startedAt = start
        let dt = max(0, now - (lastStep ?? now))
        lastStep = now

        let timeCap = minimumDuration > 0 ? min(1, (now - start) / minimumDuration) : 1
        let goal = min(real, timeCap)
        guard goal > displayed else { return displayed }
        displayed += (goal - displayed) * (1 - exp(-catchUpRate * dt))
        if goal - displayed < 0.002 { displayed = goal }
        return displayed
    }
}
