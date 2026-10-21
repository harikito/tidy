import Foundation

/// The one active state of the cleaning area: exactly one of these is on screen at a time.
///
/// `card → dragging → committing → progress → success (undo window) → card`, plus `restoring → restored`
/// after an undo. Impossible jumps (for example `success` without `progress`) are refused: `send` returns
/// false and the stage stays as it was. The model is pure; the view model sends the events at the real
/// moments and the views only render `stage`.
public struct CleaningStageModel: Sendable, Equatable {
    public enum Stage: Sendable, Equatable {
        /// "432 МБ / можно освободить" with the clean button.
        case card
        /// A swipe (card or row) is following the fingers.
        case dragging
        /// The clean was asked for (swipe released, hold finished, confirmed); staging has not reported yet.
        case committing
        /// Items are being moved out; the bar fills.
        case progress
        /// Done; the undo banner with the countdown.
        case success
        /// Undo pressed; putting everything back.
        case restoring
        /// Everything is back: the card with "Вернул N МБ" for a moment.
        case restored
    }

    public enum Event: Sendable, Equatable {
        case dragBegan
        case dragCancelled
        case cleanStarted
        case progressStarted
        case staged
        case failed
        case cancelled
        case undoPressed
        case undoFailed
        case restored
        case restoredNoticeEnded
        case windowExpired
        /// The panel closed: a drag in progress is dropped, a running clean carries on and is shown again
        /// when the panel reopens.
        case panelClosed
        /// A Space switch changes nothing.
        case spaceChanged
    }

    public private(set) var stage: Stage = .card

    public init() {}

    /// Stages that show the card (and so accept a new swipe or press).
    public var showsCard: Bool { stage.showsCard }

    /// The "Что удалится" list may be open only on the card; it folds away for everything else.
    public var allowsDetails: Bool { showsCard }

    /// A clean or an undo is running or its window is open.
    public var isOperationActive: Bool {
        switch stage {
        case .committing, .progress, .success, .restoring: true
        case .card, .dragging, .restored: false
        }
    }

    @discardableResult
    public mutating func send(_ event: Event) -> Bool {
        guard let next = Self.next(from: stage, on: event) else { return false }
        stage = next
        return true
    }

    private static func next(from stage: Stage, on event: Event) -> Stage? {
        if event == .spaceChanged { return stage }
        switch (stage, event) {
        case (.card, .dragBegan), (.restored, .dragBegan):
            return .dragging
        case (.dragging, .dragCancelled):
            return .card
        case (.dragging, .panelClosed):
            return .card
        case (_, .panelClosed):
            return stage
        case (.card, .cleanStarted), (.dragging, .cleanStarted), (.restored, .cleanStarted):
            return .committing
        case (.committing, .progressStarted):
            return .progress
        case (.committing, .failed), (.committing, .cancelled):
            return .card
        case (.progress, .staged):
            return .success
        case (.progress, .failed), (.progress, .cancelled):
            return .card
        case (.success, .undoPressed):
            return .restoring
        case (.success, .windowExpired):
            return .card
        case (.restoring, .undoFailed):
            return .success
        case (.restoring, .restored):
            return .restored
        case (.restored, .restoredNoticeEnded):
            return .card
        default:
            return nil
        }
    }
}

extension CleaningStageModel.Stage {
    public var showsCard: Bool { self == .card || self == .dragging || self == .restored }
}
