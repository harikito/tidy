import Foundation

/// Decides *when* the accumulated file-system changes become one refresh. Pure value type: time is passed in.
///
/// - Trailing debounce: a refresh waits until `debounce` seconds pass without a new event, but never longer
///   than `maxWait` after the first one.
/// - While the owning editor runs it keeps writing, so refreshes are at least `busyEditorInterval` apart.
/// - While the panel is closed nothing fires; the dirty flags are kept and fire when it opens.
/// - `slowdown` (Low Power Mode, thermal pressure) stretches every interval.
public struct RefreshScheduler: Sendable, Equatable {
    public struct Policy: Sendable, Equatable {
        public var debounce: TimeInterval
        public var maxWait: TimeInterval
        public var busyEditorInterval: TimeInterval

        public init(debounce: TimeInterval = 3, maxWait: TimeInterval = 30, busyEditorInterval: TimeInterval = 15) {
            self.debounce = debounce
            self.maxWait = maxWait
            self.busyEditorInterval = busyEditorInterval
        }
    }

    /// Everything that became dirty since the last `take`.
    public struct Batch: Sendable, Equatable {
        public let dirtyCategories: Set<String>
        public let needsFullRescan: Bool
    }

    public let policy: Policy
    private var impact = CacheEventMapper.Impact()
    private var firstEventAt: Date?
    private var lastEventAt: Date?
    private var lastRefreshAt: Date?

    public init(policy: Policy = Policy()) { self.policy = policy }

    public var hasPendingChanges: Bool { !impact.isEmpty }

    public mutating func record(_ newImpact: CacheEventMapper.Impact, at now: Date) {
        guard !newImpact.isEmpty else { return }
        impact.dirtyCategories.formUnion(newImpact.dirtyCategories)
        impact.needsFullRescan = impact.needsFullRescan || newImpact.needsFullRescan
        if firstEventAt == nil { firstEventAt = now }
        lastEventAt = now
    }

    /// When the pending changes should be applied, or `nil` when nothing is due (no changes, panel closed).
    public func nextFireDate(editorRunning: Bool, panelVisible: Bool, slowdown: Double = 1) -> Date? {
        guard panelVisible, let first = firstEventAt, let last = lastEventAt else { return nil }
        let factor = max(slowdown, 1)
        var due = min(last.addingTimeInterval(policy.debounce * factor), first.addingTimeInterval(policy.maxWait * factor))
        if editorRunning, let lastRefreshAt {
            due = max(due, lastRefreshAt.addingTimeInterval(policy.busyEditorInterval * factor))
        }
        return due
    }

    /// Hands out the pending changes and starts a new accumulation.
    public mutating func take(at now: Date) -> Batch? {
        guard hasPendingChanges else { return nil }
        let batch = Batch(dirtyCategories: impact.dirtyCategories, needsFullRescan: impact.needsFullRescan)
        impact = CacheEventMapper.Impact()
        firstEventAt = nil
        lastEventAt = nil
        lastRefreshAt = now
        return batch
    }

    /// Drops pending changes (e.g. events caused by our own cleaning).
    public mutating func discardPending() {
        impact = CacheEventMapper.Impact()
        firstEventAt = nil
        lastEventAt = nil
    }
}
