import Foundation

/// One trackpad scroll event, reduced to what the swipe needs (built from `NSEvent` in the app).
public struct ScrollGestureEvent: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case none, mayBegin, began, changed, stationary, ended, cancelled
    }

    public var phase: Phase
    /// Inertia after the fingers left the trackpad; never drives the swipe.
    public var isMomentum: Bool
    /// `scrollingDeltaX` / `scrollingDeltaY` as reported.
    public var deltaX: Double
    public var deltaY: Double
    /// Trackpads report precise deltas; classic mouse wheels do not and are ignored.
    public var hasPreciseDeltas: Bool
    /// "Natural" scrolling: deltas follow the fingers.
    public var isDirectionInverted: Bool
    public var timestamp: TimeInterval

    public init(
        phase: Phase, isMomentum: Bool = false, deltaX: Double = 0, deltaY: Double = 0,
        hasPreciseDeltas: Bool = true, isDirectionInverted: Bool = true, timestamp: TimeInterval
    ) {
        self.phase = phase
        self.isMomentum = isMomentum
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.hasPreciseDeltas = hasPreciseDeltas
        self.isDirectionInverted = isDirectionInverted
        self.timestamp = timestamp
    }

    /// Finger movement along x, negative = to the left, whatever the scrolling direction setting.
    var fingerDeltaX: Double { isDirectionInverted ? deltaX : -deltaX }
    var fingerDeltaY: Double { isDirectionInverted ? deltaY : -deltaY }
}

/// Pure two-finger "swipe left to clean" logic for one card or row.
///
/// A gesture starts only with a `began` phase on the target, locks to horizontal or gives up (vertical
/// scrolls pass through), and fires only on release past the threshold or with a fast leftward flick.
/// Returning below the threshold before release cancels it. Momentum events never drive it. When the
/// target is disabled (busy, app running, nothing selected) the gesture is ignored from its start, and a
/// gesture in progress is cancelled. It never deletes anything itself: `fired` only asks the caller to
/// start the normal clean (plan → stage → undo window → commit).
public struct SwipeGestureModel: Sendable, Equatable {
    /// Which way the fingers must travel: left cleans, right undoes.
    public enum Direction: Sendable, Equatable {
        case left, right

        var sign: Double { self == .left ? -1 : 1 }
    }

    public enum Feedback: Sendable, Equatable {
        case crossedThreshold
        case returnedBelowThreshold
        case fired
        case cancelled
    }

    public struct Update: Sendable, Equatable {
        /// The event belongs to this swipe and must not reach scroll views or apps underneath.
        public var consumed: Bool
        public var feedback: Feedback?
    }

    private enum Stage: Sendable, Equatable {
        case idle
        case deciding
        case tracking
        case ignoring
    }

    public let tuning: GestureTuning
    public let direction: Direction
    /// Width of the card or row; thresholds scale with it.
    public var width: Double
    /// Finger travel of the current gesture, negative = left (whatever `direction` is).
    public private(set) var travel: Double = 0
    public private(set) var isBeyondThreshold = false
    private var stage: Stage = .idle
    private var absX: Double = 0
    private var absY: Double = 0
    private var samples: [Sample] = []
    /// The last gesture was ours: swallow its momentum too.
    private var ownsMomentum = false

    private struct Sample: Sendable, Equatable {
        let time: TimeInterval
        let travel: Double
    }

    public init(width: Double, direction: Direction = .left, tuning: GestureTuning = .standard) {
        self.width = width
        self.direction = direction
        self.tuning = tuning
    }

    /// Travel in the wanted direction; negative while the fingers go the wrong way.
    private var distance: Double { travel * direction.sign }

    private var thresholdFraction: Double {
        direction == .left ? tuning.thresholdFraction : tuning.undoThresholdFraction
    }

    private var flingVelocity: Double {
        direction == .left ? tuning.flingVelocity : tuning.undoFlingVelocity
    }

    public var isTracking: Bool { stage == .tracking }

    public var thresholdDistance: Double { thresholdFraction * max(width, 1) }

    /// Where the card is drawn, negative = left: follows the fingers with light resistance, rubber-bands
    /// past the threshold, and barely moves the wrong way.
    public var displayOffset: Double {
        guard stage == .tracking else { return 0 }
        let sign = direction.sign
        if distance <= 0 {
            return -sign * Self.rubberBand(-distance, limit: tuning.wrongDirectionLimit, coefficient: tuning.rubberBandCoefficient)
        }
        let followed = min(distance, thresholdDistance) * tuning.followRate
        let excess = max(0, distance - thresholdDistance)
        let limit = tuning.overshootLimitFraction * max(width, 1)
        return sign * (followed + Self.rubberBand(excess, limit: limit, coefficient: tuning.rubberBandCoefficient))
    }

    /// 0 at rest, 1 at the threshold; drives the reveal of the zone under the card.
    public var progress: Double {
        guard stage == .tracking, distance > 0 else { return 0 }
        return min(1, distance / thresholdDistance)
    }

    public static func rubberBand(_ x: Double, limit: Double, coefficient: Double) -> Double {
        guard x > 0, limit > 0 else { return 0 }
        return limit * (1 - 1 / (x * coefficient / limit + 1))
    }

    public mutating func handle(_ event: ScrollGestureEvent, isEnabled: Bool) -> Update {
        if event.isMomentum { return Update(consumed: ownsMomentum, feedback: nil) }
        guard event.hasPreciseDeltas else { return Update(consumed: false, feedback: nil) }

        switch event.phase {
        case .began:
            reset()
            ownsMomentum = false
            guard isEnabled else {
                stage = .ignoring
                return Update(consumed: false, feedback: nil)
            }
            stage = .deciding
            return decide(with: event)
        case .changed:
            switch stage {
            case .deciding:
                return decide(with: event)
            case .tracking:
                guard isEnabled else { return finish(fire: false) }
                return track(event)
            case .idle, .ignoring:
                return Update(consumed: false, feedback: nil)
            }
        case .ended:
            guard stage == .tracking else { return endUntracked() }
            guard isEnabled else { return finish(fire: false) }
            return finish(fire: shouldFire(at: event.timestamp))
        case .cancelled:
            guard stage == .tracking else { return endUntracked() }
            return finish(fire: false)
        case .none, .mayBegin, .stationary:
            return Update(consumed: stage == .tracking, feedback: nil)
        }
    }

    /// Drops any gesture in progress without feedback (e.g. the panel closed).
    public mutating func reset() {
        stage = .idle
        travel = 0
        absX = 0
        absY = 0
        samples = []
        isBeyondThreshold = false
    }

    private mutating func decide(with event: ScrollGestureEvent) -> Update {
        travel += event.fingerDeltaX
        absX += abs(event.fingerDeltaX)
        absY += abs(event.fingerDeltaY)
        record(event.timestamp)
        guard (absX * absX + absY * absY).squareRoot() >= tuning.directionLockDistance else {
            return Update(consumed: false, feedback: nil)
        }
        guard absX >= tuning.horizontalLockRatio * absY else {
            stage = .ignoring
            travel = 0
            return Update(consumed: false, feedback: nil)
        }
        stage = .tracking
        ownsMomentum = true
        return Update(consumed: true, feedback: thresholdFeedback())
    }

    private mutating func track(_ event: ScrollGestureEvent) -> Update {
        travel += event.fingerDeltaX
        record(event.timestamp)
        return Update(consumed: true, feedback: thresholdFeedback())
    }

    private mutating func thresholdFeedback() -> Feedback? {
        let beyond = distance >= thresholdDistance
        guard beyond != isBeyondThreshold else { return nil }
        isBeyondThreshold = beyond
        return beyond ? .crossedThreshold : .returnedBelowThreshold
    }

    private mutating func record(_ time: TimeInterval) {
        samples.append(Sample(time: time, travel: travel))
        samples.removeAll { $0.time < time - tuning.velocityWindow * 3 }
    }

    /// Signed finger speed (negative = left).
    func velocity(at time: TimeInterval) -> Double {
        let recent = samples.filter { $0.time >= time - tuning.velocityWindow }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.008 else { return 0 }
        return (last.travel - first.travel) / (last.time - first.time)
    }

    private func shouldFire(at time: TimeInterval) -> Bool {
        if distance >= thresholdDistance { return true }
        let flung = velocity(at: time) * direction.sign >= flingVelocity
        return flung && distance >= tuning.minimumFlingFraction * max(width, 1)
    }

    private mutating func finish(fire: Bool) -> Update {
        reset()
        return Update(consumed: true, feedback: fire ? .fired : .cancelled)
    }

    private mutating func endUntracked() -> Update {
        reset()
        return Update(consumed: false, feedback: nil)
    }
}
