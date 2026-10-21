import Foundation

/// Every threshold, resistance and timing of the clean gestures in one place. Distances are in points,
/// durations in seconds, speeds in points per second. Tune here; the models and views read only this.
public struct GestureTuning: Sendable, Equatable {
    // MARK: Swipe-to-clean

    /// Release past this share of the card width (finger travel to the left) to clean.
    public var thresholdFraction: Double = 0.55
    /// A quick flick also cleans when the leftward speed at release is above this…
    public var flingVelocity: Double = 900
    /// …and the finger has travelled at least this share of the width (a tap-like flick does nothing).
    public var minimumFlingFraction: Double = 0.2
    /// Speed is measured over the samples of this last stretch before release.
    public var velocityWindow: TimeInterval = 0.1
    /// Travel before the gesture decides between horizontal (ours) and vertical (passed on to scrolling).
    public var directionLockDistance: Double = 6
    /// Horizontal wins only if |dx| ≥ ratio × |dy|; diagonal and vertical scrolls are left alone.
    public var horizontalLockRatio: Double = 1.3

    /// Up to the threshold the card follows the fingers at this rate (light resistance)…
    public var followRate: Double = 0.85
    /// …past it, the extra travel is rubber-banded: limit × (1 − 1 / (x × c / limit + 1)).
    public var rubberBandCoefficient: Double = 0.55
    /// Furthest the card goes past the threshold point, as a share of the width.
    public var overshootLimitFraction: Double = 0.2
    /// Furthest the card goes to the right (the wrong direction).
    public var wrongDirectionLimit: Double = 24

    /// Spring back when released before the threshold, and the slide-out when it fires.
    public var springBackDuration: TimeInterval = 0.35
    public var flyOutDuration: TimeInterval = 0.2

    // MARK: Swipe right to undo (on the banner)

    /// Release past this share of the banner width (finger travel to the right) to undo.
    public var undoThresholdFraction: Double = 0.4
    public var undoFlingVelocity: Double = 700

    // MARK: Undo banner

    /// The countdown colour warms up for the last stretch of the undo window.
    public var undoWarningWindow: TimeInterval = 1.5
    /// "Вернул N МБ" stays this long after an undo.
    public var restoredNoticeDuration: TimeInterval = 1.5
    /// The countdown strip rewinds this fast when undo is pressed.
    public var undoRewindDuration: TimeInterval = 0.25

    // MARK: Hold-to-confirm

    /// Hold "Очистить" this long to clean.
    public var holdDuration: TimeInterval = 0.8
    /// Ring rolls back this fast when released early.
    public var holdRollbackDuration: TimeInterval = 0.25

    // MARK: Haptics and hint

    /// At most one haptic per this interval.
    public var hapticMinimumInterval: TimeInterval = 0.08
    /// First-use hint "Смахни влево, чтобы очистить" stays this long.
    public var hintDuration: TimeInterval = 3

    public init() {}

    public static let standard = GestureTuning()
}
