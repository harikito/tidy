import AppKit
import SwiftUI
import AppCore

/// Trackpad haptics through the public `NSHapticFeedbackManager`. On a Mac without a Force Touch trackpad
/// the system performer simply does nothing.
@MainActor
final class SystemHaptics: HapticsProviding {
    func perform(_ feedback: HapticFeedback) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = switch feedback {
        case .alignment: .alignment
        case .levelChange: .levelChange
        case .generic: .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// Gesture state of the notch panel: the card's and each row's swipe, the hold button and the hint.
/// Owned by `NotchController`; views read it through `NotchState`.
@MainActor
@Observable
final class NotchGestures {
    @ObservationIgnored let haptics: any HapticsProviding
    @ObservationIgnored private let model: CleaningViewModel
    @ObservationIgnored let tuning: GestureTuning

    let card: SwipeCleaner
    /// Swipe right on the undo banner.
    let undo: SwipeCleaner
    private(set) var rows: [URL: SwipeCleaner] = [:]
    /// Hold-to-confirm in progress on the clean button.
    var isHolding = false {
        didSet { if isHolding { dismissHint() } }
    }
    /// One-time "Смахни влево, чтобы очистить" under the card.
    private(set) var isHintVisible = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var hintTask: Task<Void, Never>?
    static let hintShownKey = "gestureHintShown"

    init(
        model: CleaningViewModel, haptics: any HapticsProviding, tuning: GestureTuning = .standard,
        defaults: UserDefaults = .standard
    ) {
        self.model = model
        self.haptics = haptics
        self.tuning = tuning
        self.defaults = defaults
        card = SwipeCleaner(tuning: tuning, haptics: haptics, isEnabled: { model.canCleanByGesture }) {
            await model.cleanFromGesture()
        }
        undo = SwipeCleaner(direction: .right, tuning: tuning, haptics: haptics, isEnabled: { model.canUndo }) {
            await model.undo()
        }
        card.onInteraction = { [weak self] in self?.dismissHint() }
        card.attachStage(to: model)
    }

    // MARK: First-use hint

    /// Call once the open panel has its scan: shows the hint the very first time there is something to clean.
    func showHintIfNeeded(panelOpen: Bool, reduceMotion: Bool) {
        let alreadyShown = defaults.bool(forKey: Self.hintShownKey)
        guard FirstUseHint.shouldShow(alreadyShown: alreadyShown, panelOpen: panelOpen, canClean: model.canCleanByGesture) else { return }
        defaults.set(true, forKey: Self.hintShownKey)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { isHintVisible = true }
        let duration = tuning.hintDuration
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            self?.dismissHint(reduceMotion: reduceMotion)
        }
    }

    /// Any interaction (swipe, hold, list, closing) hides it for good.
    func dismissHint(reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        hintTask?.cancel()
        hintTask = nil
        guard isHintVisible else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { isHintVisible = false }
    }

    #if DEBUG
    func debugShowHint(_ visible: Bool) { isHintVisible = visible }
    #endif

    /// One swipe per row of "Что удалится"; it cleans only that category.
    func row(for category: CacheCategory) -> SwipeCleaner {
        if let existing = rows[category.url] { return existing }
        let model = self.model
        let cleaner = SwipeCleaner(tuning: tuning, haptics: haptics, isEnabled: {
            model.canCleanByGesture && category.safety == .safeToClear && model.isSelected(category)
        }) {
            await model.cleanFromGesture(only: category)
        }
        cleaner.onInteraction = { [weak self] in self?.dismissHint() }
        cleaner.attachStage(to: model)
        rows[category.url] = cleaner
        return cleaner
    }

    /// A swipe or hold is in progress: the panel must not close under the fingers.
    var isInteracting: Bool { isHolding || card.isActive || undo.isActive || rows.values.contains(where: \.isActive) }

    /// Panel closed: drop gestures in progress without firing.
    func cancelAll() {
        dismissHint()
        card.cancel()
        undo.cancel()
        rows.values.forEach { $0.cancel() }
    }
}

/// One swipe-to-clean target (the card or a row): feeds scroll events to `SwipeGestureModel`, moves the
/// view, plays haptics and, when the model fires, starts the normal clean through the view model.
@MainActor
@Observable
final class SwipeCleaner {
    /// Horizontal offset of the card, negative = left.
    var offset: CGFloat = 0
    /// 0…1 toward the threshold; reveals the zone underneath.
    var progress: Double = 0
    var isBeyondThreshold = false
    /// Sliding out after firing, until the clean has started.
    private(set) var isFlyingOut = false
    /// The user started a swipe here (hides the first-use hint).
    @ObservationIgnored var onInteraction: () -> Void = {}

    @ObservationIgnored private var gesture: SwipeGestureModel
    let direction: SwipeGestureModel.Direction
    /// The swipe started following the fingers / was given up (before firing): reported as the drag stage.
    @ObservationIgnored var onDragBegan: () -> Void = {}
    @ObservationIgnored var onDragEnded: () -> Void = {}
    @ObservationIgnored private let haptics: any HapticsProviding
    @ObservationIgnored private let isEnabled: () -> Bool
    @ObservationIgnored private let fire: () async -> Void
    @ObservationIgnored let tuning: GestureTuning

    init(
        direction: SwipeGestureModel.Direction = .left, tuning: GestureTuning, haptics: any HapticsProviding,
        isEnabled: @escaping () -> Bool, fire: @escaping () async -> Void
    ) {
        self.direction = direction
        self.tuning = tuning
        self.haptics = haptics
        self.isEnabled = isEnabled
        self.fire = fire
        gesture = SwipeGestureModel(width: 300, direction: direction, tuning: tuning)
    }

    /// The card and rows report their drags to the cleaning stage; the undo banner does not.
    func attachStage(to model: CleaningViewModel) {
        onDragBegan = { [weak model] in model?.gestureDragBegan() }
        onDragEnded = { [weak model] in model?.gestureDragCancelled() }
    }

    var isActive: Bool { gesture.isTracking || isFlyingOut }

    var width: CGFloat {
        get { CGFloat(gesture.width) }
        set { if abs(CGFloat(gesture.width) - newValue) > 0.5 { gesture.width = Double(newValue) } }
    }

    /// Returns true when the event belongs to the swipe and must not scroll anything else.
    @discardableResult
    func handle(_ event: ScrollGestureEvent) -> Bool {
        let wasTracking = gesture.isTracking
        let update = gesture.handle(event, isEnabled: !isFlyingOut && isEnabled())
        if update.consumed { onInteraction() }
        if gesture.isTracking, !wasTracking { onDragBegan() }
        if gesture.isTracking {
            offset = CGFloat(gesture.displayOffset)
            progress = gesture.progress
        }
        switch update.feedback {
        case .crossedThreshold?:
            isBeyondThreshold = true
            haptics.perform(.alignment)
        case .returnedBelowThreshold?:
            isBeyondThreshold = false
            haptics.perform(.alignment)
        case .fired?:
            haptics.perform(.levelChange)
            if direction == .left { flyOutAndClean() } else { springBackAndFire() }
        case .cancelled?:
            haptics.perform(.generic)
            springBack()
            onDragEnded()
        case nil:
            break
        }
        return update.consumed
    }

    func cancel() {
        guard gesture.isTracking else { return }
        gesture.reset()
        springBack()
        onDragEnded()
    }

    /// Undo: the banner is replaced by the stage change, so it just settles while the undo starts.
    private func springBackAndFire() {
        springBack()
        Task { await fire() }
    }

    private func springBack() {
        isBeyondThreshold = false
        withAnimation(.smooth(duration: tuning.springBackDuration, extraBounce: 0.1)) {
            offset = 0
            progress = 0
        }
    }

    private func flyOutAndClean() {
        isFlyingOut = true
        isBeyondThreshold = true
        withAnimation(.easeIn(duration: tuning.flyOutDuration)) {
            offset = -width * 1.1
            progress = 1
        }
        Task {
            try? await Task.sleep(for: .seconds(tuning.flyOutDuration))
            // The progress bar takes the card's place; it comes back at rest once the clean is over.
            await fire()
            isFlyingOut = false
            isBeyondThreshold = false
            offset = 0
            progress = 0
        }
    }

    #if DEBUG
    /// Debug snapshots: draw a given drag state without a gesture.
    func debugShow(offsetFraction: Double, beyond: Bool) {
        offset = CGFloat(direction == .left ? -offsetFraction : offsetFraction) * width
        progress = min(1, offsetFraction / (tuning.thresholdFraction * tuning.followRate))
        isBeyondThreshold = beyond
    }
    #endif
}

extension ScrollGestureEvent {
    init(_ event: NSEvent) {
        self.init(
            phase: Self.phase(event.phase),
            isMomentum: !event.momentumPhase.isEmpty,
            deltaX: Double(event.scrollingDeltaX),
            deltaY: Double(event.scrollingDeltaY),
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp
        )
    }

    private static func phase(_ phase: NSEvent.Phase) -> Phase {
        if phase.contains(.began) { return .began }
        if phase.contains(.changed) { return .changed }
        if phase.contains(.ended) { return .ended }
        if phase.contains(.cancelled) { return .cancelled }
        if phase.contains(.mayBegin) { return .mayBegin }
        if phase.contains(.stationary) { return .stationary }
        return .none
    }
}
