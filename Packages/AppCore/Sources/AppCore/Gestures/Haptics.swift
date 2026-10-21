import Foundation

/// The three trackpad feedbacks the clean gestures use (`NSHapticFeedbackManager.FeedbackPattern`).
public enum HapticFeedback: Sendable, Equatable {
    /// Crossing the swipe threshold either way.
    case alignment
    /// The clean starts (swipe released past the threshold, hold completed).
    case levelChange
    /// Soft "nothing happened" (swipe or hold cancelled).
    case generic
}

/// Plays a haptic. The app wraps `NSHapticFeedbackManager`; tests use a recorder.
@MainActor
public protocol HapticsProviding: AnyObject {
    func perform(_ feedback: HapticFeedback)
}

/// Applies the user's on/off setting and drops haptics closer together than `minimumInterval`.
@MainActor
public final class ThrottledHaptics: HapticsProviding {
    private let performer: any HapticsProviding
    private let minimumInterval: TimeInterval
    private let isEnabled: () -> Bool
    private let now: () -> TimeInterval
    private var lastPerformed: TimeInterval?

    public init(
        performer: any HapticsProviding,
        minimumInterval: TimeInterval = GestureTuning.standard.hapticMinimumInterval,
        isEnabled: @escaping () -> Bool = { true },
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.performer = performer
        self.minimumInterval = minimumInterval
        self.isEnabled = isEnabled
        self.now = now
    }

    public func perform(_ feedback: HapticFeedback) {
        guard isEnabled() else { return }
        let time = now()
        if let lastPerformed, time - lastPerformed < minimumInterval { return }
        lastPerformed = time
        performer.perform(feedback)
    }
}

/// When the one-time "Смахни влево, чтобы очистить" hint appears.
public enum FirstUseHint {
    public static func shouldShow(alreadyShown: Bool, panelOpen: Bool, canClean: Bool) -> Bool {
        !alreadyShown && panelOpen && canClean
    }
}
