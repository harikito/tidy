import Foundation

/// Mood of the notch mascot. Pure and derived: the cleaning stage wins while a swipe or a clean is in flight,
/// otherwise the total cache size decides between sleeping and awake.
public enum MascotState: Sendable, Equatable {
    /// Nothing to clean across all editors.
    case sleeping
    /// Something to clean; the eyes follow the chosen editor.
    case awake
    /// A swipe is being dragged, or the clean it started is running.
    case interacting
    /// The clean finished; stays until the undo window closes.
    case celebrating

    /// Priority: stage (`success` > in-flight) > a running "clean all" > total size. `success` wins over an
    /// empty cache, since the cache is already 0 B for the whole undo window. During "clean all" the card
    /// shows briefly between two editors; `isCleaningAll` keeps the mascot busy there instead of letting it
    /// flick to awake or asleep and back.
    public init(totalCleanableBytes: Int64, stage: CleaningStageModel.Stage, isCleaningAll: Bool = false) {
        switch stage {
        case .success:
            self = .celebrating
        case .dragging, .committing, .progress:
            self = .interacting
        case .card, .restoring, .restored:
            if isCleaningAll {
                self = .interacting
            } else {
                self = totalCleanableBytes > 0 ? .awake : .sleeping
            }
        }
    }

    /// Only the sleeping mascot breathes; every other mood is still between changes.
    public var breathes: Bool { self == .sleeping }

    /// Horizontal eye offset, -1 (first chip) ... 1 (last chip); 0 for a single or unknown editor.
    public static func gaze(activeIndex: Int?, count: Int) -> Double {
        guard let activeIndex, count > 1, (0..<count).contains(activeIndex) else { return 0 }
        return Double(activeIndex) / Double(count - 1) * 2 - 1
    }
}
