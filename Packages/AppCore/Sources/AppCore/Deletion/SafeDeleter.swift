import Foundation

/// Removes cache entries in three reversible steps: `plan` (dry run) → `stage` (rename into a hidden
/// `.pending-<uuid>` folder next to the cache root) → `commit` (the only step that deletes data).
/// `undo` moves everything back as long as the receipt has not been committed.
///
/// Every path is validated by `PathValidator` at plan time *and again* at stage time, and receipts are
/// looked up by id so a forged receipt cannot point the deleter at arbitrary paths.
public actor SafeDeleter {
    private let runningChecker: any RunningAppChecking
    private let journal: DeletionJournal
    private var receipts: [UUID: DeletionReceipt] = [:]
    private var scheduledCommits: [UUID: Task<Void, Never>] = [:]
    private var stagingPendingURL: URL?
    private var stagingCancelled = false

    /// Progress of every stage / commit / undo, for a single consumer (the UI). Never blocks the deleter.
    public nonisolated let progressUpdates: AsyncStream<DeletionProgress>
    private let progressContinuation: AsyncStream<DeletionProgress>.Continuation

    private static let pendingPrefix = ".pending-"

    public init(
        runningChecker: any RunningAppChecking = WorkspaceRunningAppChecker(),
        journal: DeletionJournal = DeletionJournal()
    ) {
        self.runningChecker = runningChecker
        self.journal = journal
        (progressUpdates, progressContinuation) = AsyncStream.makeStream(of: DeletionProgress.self)
    }

    // MARK: - Dry run

    /// Validates `entries` against `location` without touching the file system.
    /// Nested or duplicate entries are collapsed into their outermost ancestor.
    public func plan(entries: [CacheEntry], in location: CacheLocation) async -> DeletionPlan {
        let running = isRunning(location)
        var accepted: [(entry: CacheEntry, components: [String])] = []
        var rejected: [RejectedItem] = []

        for entry in entries {
            if running {
                rejected.append(RejectedItem(url: entry.url, reason: .appRunning))
            } else if let reason = PathValidator.rejection(for: entry.url, root: location.rootURL) {
                rejected.append(RejectedItem(url: entry.url, reason: reason))
            } else {
                accepted.append((entry, PathValidator.candidateURL(for: entry.url).pathComponents))
            }
        }

        let items = accepted.enumerated().compactMap { index, candidate -> PlannedItem? in
            let isCovered = accepted.enumerated().contains { otherIndex, other in
                guard otherIndex != index, other.components.count <= candidate.components.count,
                      Array(candidate.components.prefix(other.components.count)) == other.components
                else { return false }
                // Same path: keep the first occurrence only.
                return other.components.count < candidate.components.count || otherIndex < index
            }
            return isCovered ? nil : PlannedItem(url: candidate.entry.url, allocatedBytes: candidate.entry.allocatedBytes)
        }

        let plan = DeletionPlan(location: location, items: items, rejected: rejected)
        journal.record(.init(
            operation: .plan, location: location.displayName, paths: items.map(\.url.path),
            bytes: plan.totalBytes, detail: "items=\(items.count) rejected=\(rejected.count)"
        ))
        for item in rejected {
            journal.record(.init(
                operation: .reject, location: location.displayName, paths: [item.url.path],
                detail: item.reason.rawValue
            ))
        }
        return plan
    }

    // MARK: - Staging

    /// Moves the planned items into `.pending-<uuid>` (a rename on the same volume — nothing is deleted).
    ///
    /// Reports progress after every item and yields between items, so `cancelStaging()` can stop it; a
    /// cancelled or failed stage moves every item back before throwing.
    public func stage(_ plan: DeletionPlan) async throws -> DeletionReceipt {
        let location = plan.location
        guard !plan.items.isEmpty else { throw DeletionError.nothingToDelete }
        guard stagingPendingURL == nil else { throw DeletionError.stagingInProgress }
        guard let root = PathValidator.resolvedRoot(location.rootURL) else {
            throw DeletionError.invalidLocation(location.rootURL)
        }

        for item in plan.items {
            let reason = isRunning(location)
                ? RejectionReason.appRunning
                : PathValidator.rejection(for: item.url, root: location.rootURL)
            if let reason {
                journal.record(.init(
                    operation: .reject, location: location.displayName, paths: [item.url.path],
                    detail: reason.rawValue
                ))
                throw DeletionError.planRejected(item.url, reason)
            }
        }

        let fileManager = FileManager.default
        let pendingParent = root.deletingLastPathComponent()
        for item in plan.items where !Self.sameVolume(PathValidator.candidateURL(for: item.url), pendingParent) {
            throw DeletionError.crossVolume(item.url)
        }

        let id = UUID()
        let pendingURL = pendingParent.appendingPathComponent(Self.pendingPrefix + id.uuidString, isDirectory: true)
        do {
            try fileManager.createDirectory(at: pendingURL, withIntermediateDirectories: false)
        } catch {
            throw DeletionError.stageFailed(pendingURL, error.localizedDescription)
        }
        stagingPendingURL = pendingURL
        stagingCancelled = false
        defer { stagingPendingURL = nil }

        var tracker = DeletionProgressTracker(
            receiptID: id, phase: .staging, totalItems: plan.items.count, totalBytes: plan.totalBytes
        )
        progressContinuation.yield(tracker.progress)

        var staged: [StagedItem] = []
        do {
            for (index, item) in plan.items.enumerated() {
                let source = PathValidator.candidateURL(for: item.url)
                let destination = pendingURL.appendingPathComponent("\(index)-\(source.lastPathComponent)")
                do {
                    try fileManager.moveItem(at: source, to: destination)
                } catch {
                    throw DeletionError.stageFailed(item.url, error.localizedDescription)
                }
                staged.append(StagedItem(originalURL: item.url, stagedURL: destination, allocatedBytes: item.allocatedBytes))
                progressContinuation.yield(tracker.advance(bytes: item.allocatedBytes))
                await Task.yield()
                if stagingCancelled { throw DeletionError.cancelled }
            }
        } catch {
            for item in staged.reversed() {
                try? fileManager.moveItem(at: item.stagedURL, to: PathValidator.candidateURL(for: item.originalURL))
            }
            Self.removeIfEmpty(pendingURL)
            let cancelled = (error as? DeletionError) == .cancelled
            progressContinuation.yield(tracker.finish(cancelled ? .cancelled : .failed("\(error)")))
            journal.record(.init(
                operation: .error, location: location.displayName,
                detail: cancelled ? "stage cancelled, items restored" : "stage failed: \(error)"
            ))
            throw error
        }
        progressContinuation.yield(tracker.finish(.staged))

        let receipt = DeletionReceipt(
            id: id, date: Date(), location: location, items: staged, pendingURL: pendingURL, status: .pending
        )
        receipts[id] = receipt
        journal.record(.init(
            operation: .stage, location: location.displayName, receiptID: id,
            paths: staged.map(\.originalURL.path), bytes: receipt.totalBytes, detail: pendingURL.path
        ))
        return receipt
    }

    /// Stages the plan, then commits automatically after `undoWindow` unless `undo` or `commit` ran first.
    public func stageAndScheduleCommit(
        plan: DeletionPlan, undoWindow: Duration = .seconds(5)
    ) async throws -> DeletionReceipt {
        let receipt = try await stage(plan)
        try scheduleCommit(of: receipt, after: undoWindow)
        return receipt
    }

    /// Starts the undo window of an already staged receipt: commits after `undoWindow` unless undone first.
    public func scheduleCommit(of receipt: DeletionReceipt, after undoWindow: Duration) throws {
        let id = try pendingReceipt(receipt.id).id
        scheduledCommits[id]?.cancel()
        scheduledCommits[id] = Task { [weak self] in
            do { try await Task.sleep(for: undoWindow) } catch { return }
            await self?.runScheduledCommit(id)
        }
    }

    /// Stops a `stage` that is still moving items; it puts everything back and throws `.cancelled`.
    public func cancelStaging() {
        if stagingPendingURL != nil { stagingCancelled = true }
    }

    /// Suspends until the scheduled auto-commit of `receipt` has finished or been cancelled.
    public func awaitScheduledCommit(of receipt: DeletionReceipt) async {
        guard let task = scheduledCommits[receipt.id] else { return }
        await task.value
    }

    // MARK: - Undo / commit

    /// Moves every staged item back to where it came from. Refuses to overwrite anything.
    public func undo(_ receipt: DeletionReceipt) async throws {
        var stored = try pendingReceipt(receipt.id)
        guard !isRunning(stored.location) else { throw DeletionError.appRunning }
        let fileManager = FileManager.default

        var destinations: [(item: StagedItem, destination: URL)] = []
        for item in stored.items {
            let destination = PathValidator.candidateURL(for: item.originalURL)
            guard PathValidator.isStrictDescendant(destination, of: stored.location.rootURL) else {
                throw DeletionError.restoreFailed(item.originalURL, "original location is outside the cache root")
            }
            guard PathValidator.exists(item.stagedURL) else {
                throw DeletionError.restoreFailed(item.stagedURL, "staged item is missing")
            }
            guard !PathValidator.exists(destination) else { throw DeletionError.restoreConflict(destination) }
            destinations.append((item, destination))
        }

        var restored: [(item: StagedItem, destination: URL)] = []
        do {
            for pair in destinations {
                try fileManager.createDirectory(
                    at: pair.destination.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: pair.item.stagedURL, to: pair.destination)
                restored.append(pair)
            }
        } catch {
            for pair in restored.reversed() { try? fileManager.moveItem(at: pair.destination, to: pair.item.stagedURL) }
            journal.record(.init(
                operation: .error, location: stored.location.displayName, receiptID: stored.id,
                detail: "undo failed: \(error)"
            ))
            throw DeletionError.restoreFailed(stored.pendingURL, error.localizedDescription)
        }

        cancelScheduledCommit(stored.id)
        Self.removeIfEmpty(stored.pendingURL)
        stored.status = .restored
        receipts[stored.id] = stored
        var restoredProgress = DeletionProgressTracker(
            receiptID: stored.id, phase: .restored, totalItems: stored.items.count, totalBytes: stored.totalBytes
        )
        progressContinuation.yield(restoredProgress.finish(.restored))
        journal.record(.init(
            operation: .undo, location: stored.location.displayName, receiptID: stored.id,
            paths: stored.items.map(\.originalURL.path), bytes: stored.totalBytes
        ))
    }

    /// Permanently deletes the `.pending-<uuid>` folder created by `stage`. The only step that destroys data.
    public func commit(_ receipt: DeletionReceipt) async throws {
        _ = try pendingReceipt(receipt.id)
        try commitStored(receipt.id)
    }

    public func receipt(for id: UUID) -> DeletionReceipt? { receipts[id] }

    // MARK: - Recovery

    /// Finds `.pending-*` folders left behind by an earlier run. Reports only; never deletes or restores.
    public func recoverPending(in locations: [CacheLocation]) async -> [OrphanedPending] {
        let fileManager = FileManager.default
        var tracked = Set(receipts.values.filter { $0.status == .pending }.map { $0.pendingURL.standardizedFileURL.path })
        if let stagingPendingURL { tracked.insert(stagingPendingURL.standardizedFileURL.path) }
        var orphans: [OrphanedPending] = []

        for location in locations {
            guard let root = PathValidator.resolvedRoot(location.rootURL),
                  let siblings = try? fileManager.contentsOfDirectory(
                      at: root.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: []
                  )
            else { continue }
            for url in siblings where url.lastPathComponent.hasPrefix(Self.pendingPrefix) {
                guard !tracked.contains(url.standardizedFileURL.path), Self.isRealDirectory(url) else { continue }
                let items = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
                orphans.append(OrphanedPending(location: location, pendingURL: url, items: items))
                journal.record(.init(
                    operation: .recover, location: location.displayName, paths: [url.path],
                    detail: "orphaned items=\(items.count)"
                ))
            }
        }
        return orphans.sorted { $0.pendingURL.path < $1.pendingURL.path }
    }

    // MARK: - Private

    private func isRunning(_ location: CacheLocation) -> Bool {
        guard let bundleID = location.appBundleID else { return false }
        return runningChecker.isRunning(bundleID: bundleID)
    }

    private func pendingReceipt(_ id: UUID) throws -> DeletionReceipt {
        guard let stored = receipts[id] else { throw DeletionError.unknownReceipt(id) }
        guard stored.status == .pending else { throw DeletionError.invalidState(id, stored.status) }
        return stored
    }

    private func cancelScheduledCommit(_ id: UUID) {
        scheduledCommits[id]?.cancel()
        scheduledCommits[id] = nil
    }

    private func runScheduledCommit(_ id: UUID) {
        defer { scheduledCommits[id] = nil }
        guard receipts[id]?.status == .pending else { return }
        try? commitStored(id)
    }

    /// Deletes the pending folder of a stored, still-pending receipt after re-checking where it lives.
    private func commitStored(_ id: UUID) throws {
        var stored = try pendingReceipt(id)
        cancelScheduledCommit(id)

        guard let root = PathValidator.resolvedRoot(stored.location.rootURL) else {
            throw DeletionError.invalidLocation(stored.location.rootURL)
        }
        let pending = stored.pendingURL.standardizedFileURL
        let expectedParent = root.deletingLastPathComponent().pathComponents
        guard pending.lastPathComponent.hasPrefix(Self.pendingPrefix),
              pending.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents == expectedParent,
              Self.isRealDirectory(pending)
        else { throw DeletionError.unsafePendingLocation(stored.pendingURL) }

        var tracker = DeletionProgressTracker(
            receiptID: id, phase: .committing, totalItems: stored.items.count, totalBytes: stored.totalBytes
        )
        progressContinuation.yield(tracker.progress)
        do {
            // Item by item (each one checked to live directly inside the pending folder) so progress is real.
            for item in stored.items {
                guard item.stagedURL.deletingLastPathComponent().standardizedFileURL.path == pending.path else {
                    throw DeletionError.unsafePendingLocation(item.stagedURL)
                }
                if PathValidator.exists(item.stagedURL) { try FileManager.default.removeItem(at: item.stagedURL) }
                progressContinuation.yield(tracker.advance(bytes: item.allocatedBytes))
            }
            try FileManager.default.removeItem(at: pending)
        } catch {
            progressContinuation.yield(tracker.finish(.failed("\(error)")))
            stored.status = .failed
            receipts[id] = stored
            journal.record(.init(
                operation: .error, location: stored.location.displayName, receiptID: id,
                detail: "commit failed: \(error)"
            ))
            throw DeletionError.commitFailed(stored.pendingURL, error.localizedDescription)
        }
        stored.status = .committed
        receipts[id] = stored
        progressContinuation.yield(tracker.finish(.committed))
        journal.record(.init(
            operation: .commit, location: stored.location.displayName, receiptID: id,
            paths: stored.items.map(\.originalURL.path), bytes: stored.totalBytes
        ))
    }

    private static func sameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let a = try? lhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier,
              let b = try? rhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        else { return false }
        return a.isEqual(b)
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        guard let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        else { return false }
        return type == .typeDirectory
    }

    /// Removes a folder only if it is empty, so a failed rollback can never destroy staged data.
    private static func removeIfEmpty(_ url: URL) {
        let contents = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        if contents?.isEmpty == true { try? FileManager.default.removeItem(at: url) }
    }
}
