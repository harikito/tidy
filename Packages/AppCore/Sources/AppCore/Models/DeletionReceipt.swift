import Foundation

/// One item moved into `.pending`.
public struct StagedItem: Sendable, Hashable {
    /// Where the item lived inside the cache.
    public let originalURL: URL
    /// Where it sits now inside the `.pending-<uuid>` folder.
    public let stagedURL: URL
    public let allocatedBytes: Int64

    public init(originalURL: URL, stagedURL: URL, allocatedBytes: Int64) {
        self.originalURL = originalURL
        self.stagedURL = stagedURL
        self.allocatedBytes = allocatedBytes
    }
}

/// A planned item that `stage` left in the cache: it vanished, or could not be moved (locked, permissions).
/// Its bytes are not counted as freed.
public struct SkippedItem: Sendable, Hashable {
    public let url: URL
    public let allocatedBytes: Int64
    public let reason: String

    public init(url: URL, allocatedBytes: Int64, reason: String) {
        self.url = url
        self.allocatedBytes = allocatedBytes
        self.reason = reason
    }
}

/// Proof of a staged deletion. `SafeDeleter` keeps its own authoritative copy keyed by `id`;
/// a receipt passed back in only identifies the operation and is never trusted for paths.
public struct DeletionReceipt: Sendable, Equatable, Identifiable {
    public enum Status: String, Sendable, Codable {
        /// Items sit in `.pending`; undo and commit are still possible.
        case pending
        /// `.pending` was deleted for good.
        case committed
        /// Everything was moved back into the cache.
        case restored
        /// Commit failed; items may remain in `.pending`.
        case failed
    }

    public let id: UUID
    public let date: Date
    public let location: CacheLocation
    public let items: [StagedItem]
    public let pendingURL: URL
    public internal(set) var status: Status
    /// Planned items that stayed in the cache; not part of `totalBytes`.
    public let skipped: [SkippedItem]

    /// Bytes actually moved out of the cache (skipped items excluded).
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.allocatedBytes } }

    public init(
        id: UUID, date: Date, location: CacheLocation, items: [StagedItem], pendingURL: URL, status: Status,
        skipped: [SkippedItem] = []
    ) {
        self.id = id
        self.date = date
        self.location = location
        self.items = items
        self.pendingURL = pendingURL
        self.status = status
        self.skipped = skipped
    }
}

/// A leftover `.pending-*` folder from an earlier run, handed back for a human decision. Never deleted automatically.
public struct OrphanedPending: Sendable, Equatable {
    public let location: CacheLocation
    public let pendingURL: URL
    /// Direct children of the orphaned folder.
    public let items: [URL]

    public init(location: CacheLocation, pendingURL: URL, items: [URL]) {
        self.location = location
        self.pendingURL = pendingURL
        self.items = items
    }
}

/// Outcome of `SafeDeleter.purgeStaleReservoirs`.
public struct ReservoirPurgeReport: Sendable, Equatable {
    /// Leftover reservoirs that were emptied and removed (or emptied as far as possible).
    public var purged: [URL] = []
    /// `.pending-*` folders that did not look like ours and were left untouched.
    public var kept: [URL] = []
    /// Bytes actually removed.
    public var freedBytes: Int64 = 0

    public init(purged: [URL] = [], kept: [URL] = [], freedBytes: Int64 = 0) {
        self.purged = purged
        self.kept = kept
        self.freedBytes = freedBytes
    }
}
