import Foundation

/// What "Очистить всё безопасное" is about to do: the editors with something safe to clear, and the ones left
/// out (the editor is running, so its cache must not be touched).
public struct CleanAllPlan: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let bytes: Int64
    }

    public struct Skipped: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let reason: String
    }

    public let entries: [Entry]
    public let skipped: [Skipped]

    public var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    init(entries: [Entry], skipped: [Skipped]) {
        self.entries = entries
        self.skipped = skipped
    }
}

/// How a "clean all" run ended, editor by editor.
public struct CleanAllSummary: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// Moved to `.pending` and left to expire; the amount is what really left the cache.
        case cleaned(Int64)
        /// The user pressed "Отменить" in this editor's undo window; everything is back.
        case undone
        case failed(String)
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let outcome: Outcome
    }

    public let items: [Item]
    public let skipped: [CleanAllPlan.Skipped]
    /// The user stopped the run before the last editor.
    public let stoppedEarly: Bool

    public var freedBytes: Int64 {
        items.reduce(0) { total, item in
            if case .cleaned(let bytes) = item.outcome { return total + bytes }
            return total
        }
    }

    init(items: [Item], skipped: [CleanAllPlan.Skipped], stoppedEarly: Bool) {
        self.items = items
        self.skipped = skipped
        self.stoppedEarly = stoppedEarly
    }
}

public enum CleanAllState: Sendable, Equatable {
    case idle
    /// Waiting for the user's confirmation; nothing has been touched.
    case confirming(CleanAllPlan)
    /// Cleaning `current`, the `index`-th (1-based) of `total` editors.
    case running(current: String, index: Int, total: Int)
    case finished(CleanAllSummary)
}
