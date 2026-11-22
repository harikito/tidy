import Foundation

/// Turns a jumpy real progress value into a smooth displayed one without ever running ahead of reality.
///
/// The displayed value eases toward `min(real progress, ease(elapsed / minimumDuration))`, where `ease` is an
/// ease-in-out curve (slow start and end, quick middle):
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

    /// Cleanings smaller than this keep the short minimum, so a tiny clean does not drag on.
    public static let smallCleaningBytes: Int64 = 20_000_000
    public static let smallCleaningMinimumDuration: TimeInterval = 0.7

    /// The minimum on-screen time for a cleaning of `totalBytes`: the configured one, but not above
    /// `smallCleaningMinimumDuration` for a small cleaning.
    public static func minimumDuration(base: TimeInterval, totalBytes: Int64) -> TimeInterval {
        totalBytes < smallCleaningBytes ? min(base, smallCleaningMinimumDuration) : base
    }

    /// Smoothstep: 0 → 0, 1 → 1, slow at both ends.
    static func ease(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    public init(minimumDuration: TimeInterval = 1.4, catchUpRate: Double = 14) {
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

        let timeCap = minimumDuration > 0 ? Self.ease((now - start) / minimumDuration) : 1
        let goal = min(real, timeCap)
        guard goal > displayed else { return displayed }
        displayed += (goal - displayed) * (1 - exp(-catchUpRate * dt))
        if goal - displayed < 0.002 { displayed = goal }
        return displayed
    }
}
