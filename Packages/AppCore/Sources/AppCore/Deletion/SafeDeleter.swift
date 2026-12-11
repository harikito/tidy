import Foundation

/// Removes cache entries in three reversible steps: `plan` (dry run) → `stage` (rename into a hidden
/// `.pending-<uuid>` folder next to the cache root) → `commit` (the only step that deletes data).
/// `undo` moves everything back as long as the receipt has not been committed.
///
/// Every path is validated by `PathValidator` at plan time *and again* at stage time, the cache root must
/// be on the `CacheRootAllowlist`, and receipts are looked up by id so a forged receipt cannot point the
/// deleter at arbitrary paths. Moves go through `SafeRename` (no symlink following, no overwriting).
///
/// An item that cannot be moved (locked, no permission, already gone) is skipped, not fatal: the rest is
/// staged and the receipt lists what stayed. Freed sizes only ever count items that really left.
public actor SafeDeleter {
    private let runningChecker: any RunningAppChecking
    private let journal: DeletionJournal
    private let allowlist: CacheRootAllowlist
    private var receipts: [UUID: DeletionReceipt] = [:]
    private var scheduledCommits: [UUID: Task<Void, Never>] = [:]
    private var stagingPendingURL: URL?
    private var stagingCancelled = false

    /// Progress of every stage / commit / undo, for a single consumer (the UI). Never blocks the deleter.
    public nonisolated let progressUpdates: AsyncStream<DeletionProgress>
    private let progressContinuation: AsyncStream<DeletionProgress>.Continuation

    public init(
        runningChecker: any RunningAppChecking = WorkspaceRunningAppChecker(),
        journal: DeletionJournal = DeletionJournal(),
        allowlist: CacheRootAllowlist = .standard
    ) {
        self.runningChecker = runningChecker
        self.journal = journal
        self.allowlist = allowlist
        (progressUpdates, progressContinuation) = AsyncStream.makeStream(of: DeletionProgress.self)
    }

    // MARK: - Dry run

    /// Validates `entries` against `location` without touching the file system.
    /// Nested or duplicate entries are collapsed into their outermost ancestor.
    public func plan(entries: [CacheEntry], in location: CacheLocation) async -> DeletionPlan {
        let running = isRunning(location)
        let rootAllowed = trustedRoot(location) != nil
        let reservoirAllowed = (try? reservoirParent(for: location)) != nil
        var accepted: [(entry: CacheEntry, components: [String])] = []
        var rejected: [RejectedItem] = []

        for entry in entries {
            if !rootAllowed {
                rejected.append(RejectedItem(url: entry.url, reason: .outsideWhitelist))
            } else if !reservoirAllowed {
                rejected.append(RejectedItem(url: entry.url, reason: .unsafeReservoir))
            } else if running {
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
    /// Items that vanished or cannot be moved are skipped and listed in `receipt.skipped`; if none can be
    /// moved it throws `.nothingStaged`. Reports progress after every item and yields between items, so
    /// `cancelStaging()` can stop it; a cancelled stage moves every item back before throwing.
    public func stage(_ plan: DeletionPlan) async throws -> DeletionReceipt {
        try await journalingRefusals("stage", location: plan.location) { try await stageChecked(plan) }
    }

    private func stageChecked(_ plan: DeletionPlan) async throws -> DeletionReceipt {
        let location = plan.location
        guard !plan.items.isEmpty else { throw DeletionError.nothingToDelete }
        guard stagingPendingURL == nil else { throw DeletionError.stagingInProgress }
        guard let root = trustedRoot(location) else { throw DeletionError.invalidLocation(location.rootURL) }
        var (movable, skipped) = try revalidate(plan)

        let pendingParent = try ReservoirLocator.parent(for: location, resolvedRoot: root)
        for item in movable where !Self.sameVolume(PathValidator.candidateURL(for: item.url), pendingParent) {
            throw DeletionError.crossVolume(item.url)
        }
        guard !movable.isEmpty else { throw DeletionError.nothingStaged(skipped) }

        let id = UUID()
        let pendingURL = pendingParent.appendingPathComponent(UndoReservoir.prefix + id.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: pendingURL, withIntermediateDirectories: false)
        } catch {
            throw DeletionError.stageFailed(pendingURL, error.localizedDescription)
        }
        stagingPendingURL = pendingURL
        stagingCancelled = false
        defer { stagingPendingURL = nil }

        var tracker = DeletionProgressTracker(
            receiptID: id, phase: .staging, totalItems: plan.items.count, totalBytes: plan.totalBytes
        )
        for item in skipped { _ = tracker.advance(bytes: item.allocatedBytes) }
        progressContinuation.yield(tracker.progress)

        var staged: [StagedItem] = []
        do {
            for (index, item) in movable.enumerated() {
                let source = PathValidator.candidateURL(for: item.url)
                let destination = pendingURL.appendingPathComponent("\(index)-\(source.lastPathComponent)")
                do {
                    try SafeRename.move(source, to: destination)
                    staged.append(StagedItem(originalURL: item.url, stagedURL: destination, allocatedBytes: item.allocatedBytes))
                } catch {
                    // Locked, no permission, swapped for a symlink…: leave it where it is and go on.
                    skipped.append(SkippedItem(url: item.url, allocatedBytes: item.allocatedBytes, reason: error.localizedDescription))
                    journal.record(.init(
                        operation: .skip, location: location.displayName, receiptID: id, paths: [item.url.path],
                        bytes: item.allocatedBytes, detail: error.localizedDescription
                    ))
                }
                progressContinuation.yield(tracker.advance(bytes: item.allocatedBytes))
                await Task.yield()
                if stagingCancelled { throw DeletionError.cancelled }
            }
            if staged.isEmpty { throw DeletionError.nothingStaged(skipped) }
        } catch {
            for item in staged.reversed() {
                try? SafeRename.move(item.stagedURL, to: PathValidator.candidateURL(for: item.originalURL))
            }
            Self.removeIfEmpty(pendingURL)
            let cancelled = (error as? DeletionError) == .cancelled
            progressContinuation.yield(tracker.finish(cancelled ? .cancelled : .failed("\(error)")))
            journal.record(.init(
                operation: .error, location: location.displayName,
                detail: cancelled ? "stage cancelled, items restored" : "stage failed: \(error)"
            ))
            throw AlreadyJournaled(underlying: error)
        }
        progressContinuation.yield(tracker.finish(.staged))

        let receipt = DeletionReceipt(
            id: id, date: Date(), location: location, items: staged, pendingURL: pendingURL, status: .pending,
            skipped: skipped
        )
        receipts[id] = receipt
        journal.record(.init(
            operation: .stage, location: location.displayName, receiptID: id,
            paths: staged.map(\.originalURL.path), bytes: receipt.totalBytes,
            detail: "\(pendingURL.path) skipped=\(skipped.count)"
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

    /// Moves every staged item back to exactly where it came from (a rename, so dates, permissions and
    /// extended attributes are kept). Refuses to overwrite anything; all-or-nothing.
    public func undo(_ receipt: DeletionReceipt) async throws {
        try await journalingRefusals("undo", location: receipt.location, receiptID: receipt.id) {
            try undoChecked(receipt)
        }
    }

    private func undoChecked(_ receipt: DeletionReceipt) throws {
        var stored = try pendingReceipt(receipt.id)
        guard !isRunning(stored.location) else { throw DeletionError.appRunning }
        guard trustedRoot(stored.location) != nil else { throw DeletionError.invalidLocation(stored.location.rootURL) }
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
                try SafeRename.move(pair.item.stagedURL, to: pair.destination)
                restored.append(pair)
            }
        } catch {
            for pair in restored.reversed() { try? SafeRename.move(pair.destination, to: pair.item.stagedURL) }
            journal.record(.init(
                operation: .error, location: stored.location.displayName, receiptID: stored.id,
                detail: "undo failed: \(error)"
            ))
            throw AlreadyJournaled(underlying: DeletionError.restoreFailed(stored.pendingURL, error.localizedDescription))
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
        try await journalingRefusals("commit", location: receipt.location, receiptID: receipt.id) {
            _ = try pendingReceipt(receipt.id)
            try commitStored(receipt.id)
        }
    }

    public func receipt(for id: UUID) -> DeletionReceipt? { receipts[id] }

    // MARK: - Recovery

    /// Finds `.pending-*` folders left behind by an earlier run. Reports only; never deletes or restores.
    public func recoverPending(in locations: [CacheLocation]) async -> [OrphanedPending] {
        let fileManager = FileManager.default
        let tracked = trackedReservoirPaths()
        var orphans: [OrphanedPending] = []

        for location in locations {
            guard let parent = try? reservoirParent(for: location),
                  let siblings = try? fileManager.contentsOfDirectory(
                      at: parent, includingPropertiesForKeys: nil, options: []
                  )
            else { continue }
            for url in siblings where url.lastPathComponent.hasPrefix(UndoReservoir.prefix) {
                guard !tracked.contains(url.standardizedFileURL.path), PathValidator.isRealDirectory(url) else { continue }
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

    /// Deletes undo reservoirs whose window is long over: left by a quit or crash during the undo window, or
    /// by a commit that could not remove everything. Only folders this deleter is not tracking, created
    /// more than `minimumAge` ago, owned by this user, named `.pending-<uuid>` and holding nothing but
    /// staged items whose original names `allowsItemNamed` accepts. Anything else is kept and reported.
    public func purgeStaleReservoirs(
        in location: CacheLocation,
        olderThan minimumAge: Duration,
        now: Date = Date(),
        allowsItemNamed: @Sendable (String) -> Bool
    ) async -> ReservoirPurgeReport {
        var report = ReservoirPurgeReport()
        guard let parent = try? reservoirParent(for: location),
              let siblings = try? FileManager.default.contentsOfDirectory(
                  at: parent, includingPropertiesForKeys: nil, options: []
              )
        else { return report }
        let tracked = trackedReservoirPaths()
        let cutoff = now.addingTimeInterval(-minimumAge.timeInterval)

        for url in siblings.sorted(by: { $0.path < $1.path }) where url.lastPathComponent.hasPrefix(UndoReservoir.prefix) {
            guard !tracked.contains(url.standardizedFileURL.path) else { continue }
            let verdict = UndoReservoir.isReservoirName(url.lastPathComponent)
                ? UndoReservoir.inspect(url, createdBefore: cutoff, allowsItemNamed: allowsItemNamed)
                : .keep("unexpected name")
            switch verdict {
            case .tooRecent:
                continue
            case .keep(let why):
                report.kept.append(url)
                journal.record(.init(operation: .recover, location: location.displayName, paths: [url.path], detail: "kept: \(why)"))
            case .purge(let children):
                let (freed, failures) = Self.remove(children)
                if failures.isEmpty { Self.removeIfEmpty(url) }
                report.purged.append(url)
                report.freedBytes += freed
                journal.record(.init(
                    operation: .purge, location: location.displayName, paths: children.map(\.path), bytes: freed,
                    detail: failures.isEmpty ? url.path : "\(url.path) left=\(failures.count)"
                ))
            }
        }
        return report
    }

    // MARK: - Private

    private func isRunning(_ location: CacheLocation) -> Bool {
        runningChecker.isAnyRunning(for: location)
    }

    /// The resolved cache root, or `nil` when it is not a usable folder or not on the allowlist.
    private func trustedRoot(_ location: CacheLocation) -> URL? {
        guard let root = PathValidator.resolvedRoot(location.rootURL), allowlist.permits(root) else { return nil }
        return root
    }

    /// Where `location`'s `.pending-<uuid>` folders live; throws when that would be inside a project bundle.
    private func reservoirParent(for location: CacheLocation) throws -> URL {
        guard let root = trustedRoot(location) else { throw DeletionError.invalidLocation(location.rootURL) }
        return try ReservoirLocator.parent(for: location, resolvedRoot: root)
    }

    /// Stage-time re-check of every planned item. A vanished item is skipped (nothing to free, nothing to
    /// protect); any other rejection means the plan is stale or forged and stops the whole stage.
    private func revalidate(_ plan: DeletionPlan) throws -> (movable: [PlannedItem], skipped: [SkippedItem]) {
        let location = plan.location
        var movable: [PlannedItem] = []
        var skipped: [SkippedItem] = []
        for item in plan.items {
            let reason = isRunning(location)
                ? RejectionReason.appRunning
                : PathValidator.rejection(for: item.url, root: location.rootURL)
            guard let reason else {
                movable.append(item)
                continue
            }
            journal.record(.init(
                operation: .reject, location: location.displayName, paths: [item.url.path], detail: reason.rawValue
            ))
            guard reason == .missing else { throw AlreadyJournaled(underlying: DeletionError.planRejected(item.url, reason)) }
            skipped.append(SkippedItem(url: item.url, allocatedBytes: item.allocatedBytes, reason: reason.rawValue))
        }
        return (movable, skipped)
    }

    /// Reservoirs this deleter still owns: pending receipts and a stage in progress.
    private func trackedReservoirPaths() -> Set<String> {
        var tracked = Set(receipts.values.filter { $0.status == .pending }.map { $0.pendingURL.standardizedFileURL.path })
        if let stagingPendingURL { tracked.insert(stagingPendingURL.standardizedFileURL.path) }
        return tracked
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
        do { try commitStored(id) } catch {
            // Auto-commit has no caller to tell; a refusal not journaled yet is written here.
            if !(error is AlreadyJournaled), let stored = receipts[id] {
                recordRefusal(error, operation: "commit", location: stored.location, receiptID: id)
            }
        }
    }

    /// Deletes the pending folder of a stored, still-pending receipt after re-checking where it lives.
    /// Items that cannot be removed stay in the reservoir (retried by `purgeStaleReservoirs`); the
    /// reported bytes are only what actually left the disk.
    private func commitStored(_ id: UUID) throws {
        var stored = try pendingReceipt(id)
        cancelScheduledCommit(id)

        guard trustedRoot(stored.location) != nil else { throw DeletionError.invalidLocation(stored.location.rootURL) }
        let pending = stored.pendingURL.standardizedFileURL
        let expectedParent = try reservoirParent(for: stored.location).pathComponents
        guard pending.lastPathComponent.hasPrefix(UndoReservoir.prefix),
              pending.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents == expectedParent,
              PathValidator.isRealDirectory(pending)
        else { throw DeletionError.unsafePendingLocation(stored.pendingURL) }
        // Every item must live directly inside the pending folder; checked before anything is removed.
        for item in stored.items where item.stagedURL.deletingLastPathComponent().standardizedFileURL.path != pending.path {
            throw DeletionError.unsafePendingLocation(item.stagedURL)
        }

        var tracker = DeletionProgressTracker(
            receiptID: id, phase: .committing, totalItems: stored.items.count, totalBytes: stored.totalBytes
        )
        progressContinuation.yield(tracker.progress)
        var freed: Int64 = 0
        var failures: [URL] = []
        // Item by item so progress is real and one locked item does not stop the rest.
        for item in stored.items {
            if PathValidator.exists(item.stagedURL) {
                let (itemFreed, itemFailures) = Self.remove([item.stagedURL], expectedBytes: item.allocatedBytes)
                freed += itemFreed
                failures += itemFailures
            }
            progressContinuation.yield(tracker.advance(bytes: item.allocatedBytes))
        }

        let done = DeletionProgress(
            receiptID: id, phase: .committed, completedItems: stored.items.count, totalItems: stored.items.count,
            completedBytes: freed, totalBytes: stored.totalBytes
        )
        guard failures.isEmpty else {
            progressContinuation.yield(DeletionProgress(
                receiptID: id, phase: .failed("\(failures.count) item(s) could not be removed"),
                completedItems: done.completedItems - failures.count, totalItems: done.totalItems,
                completedBytes: freed, totalBytes: done.totalBytes
            ))
            stored.status = .failed
            receipts[id] = stored
            journal.record(.init(
                operation: .error, location: stored.location.displayName, receiptID: id,
                paths: failures.map(\.path), bytes: freed, detail: "commit incomplete, left in \(pending.path)"
            ))
            throw AlreadyJournaled(
                underlying: DeletionError.commitFailed(stored.pendingURL, "\(failures.count) item(s) could not be removed")
            )
        }
        Self.removeIfEmpty(pending)
        stored.status = .committed
        receipts[id] = stored
        progressContinuation.yield(done)
        journal.record(.init(
            operation: .commit, location: stored.location.displayName, receiptID: id,
            paths: stored.items.map(\.originalURL.path), bytes: freed
        ))
    }
}

// MARK: - Refusal journaling

extension SafeDeleter {
    /// Marks an error whose refusal or failure is already in the journal, so `journalingRefusals` does not
    /// write it twice. Never leaves the deleter: the public methods rethrow `underlying`.
    private struct AlreadyJournaled: Error {
        let underlying: any Error
    }

    /// Runs a public `stage` / `undo` / `commit` body and journals every `DeletionError` it throws (rule 5),
    /// once: errors already journaled where they were raised are only unwrapped. The error itself is rethrown
    /// unchanged, so checks, their order and what callers see stay the same.
    private func journalingRefusals<T>(
        _ operation: String, location: CacheLocation, receiptID: UUID? = nil, _ body: () async throws -> T
    ) async throws -> T {
        do {
            return try await body()
        } catch let journaled as AlreadyJournaled {
            throw journaled.underlying
        } catch {
            recordRefusal(error, operation: operation, location: location, receiptID: receiptID)
            throw error
        }
    }

    private func recordRefusal(_ error: any Error, operation: String, location: CacheLocation, receiptID: UUID?) {
        let (reason, paths) = (error as? DeletionError)?.journalSummary ?? ("\(error)", [])
        journal.record(.init(
            operation: .reject, location: location.displayName, receiptID: receiptID, paths: paths,
            detail: "\(operation): \(reason)"
        ))
    }
}

// MARK: - File helpers

extension SafeDeleter {
    /// Removes each URL and returns the bytes that really left plus the URLs that could not be removed.
    /// For a partly removed folder, what is left is measured and subtracted. `expectedBytes` (the scan's
    /// size) is used for a single item when given; otherwise each item is measured before removal.
    private static func remove(_ urls: [URL], expectedBytes: Int64? = nil) -> (freed: Int64, failures: [URL]) {
        var freed: Int64 = 0
        var failures: [URL] = []
        for url in urls {
            let size = expectedBytes ?? DirectorySizer.measure(url).allocatedBytes
            do {
                try FileManager.default.removeItem(at: url)
                freed += size
            } catch {
                failures.append(url)
                freed += max(0, size - DirectorySizer.measure(url).allocatedBytes)
            }
        }
        return (freed, failures)
    }

    private static func sameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let a = try? lhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier,
              let b = try? rhs.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        else { return false }
        return a.isEqual(b)
    }

    /// Removes a folder only if it is empty, so a failed rollback can never destroy staged data.
    private static func removeIfEmpty(_ url: URL) {
        let contents = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        if contents?.isEmpty == true { try? FileManager.default.removeItem(at: url) }
    }
}

extension SafeDeleter {
    /// Writes refusals made before the deleter was involved (the service's own checks) to the journal.
    public func recordRejections(_ items: [(url: URL, detail: String)], in location: CacheLocation) {
        for item in items {
            journal.record(.init(
                operation: .reject, location: location.displayName, paths: [item.url.path], detail: item.detail
            ))
        }
    }
}

private extension DeletionError {
    /// A short reason and the paths involved, for the journal.
    var journalSummary: (reason: String, paths: [String]) {
        switch self {
        case .nothingToDelete: ("nothingToDelete", [])
        case .invalidLocation(let url): ("invalidLocation", [url.path])
        case .planRejected(let url, let reason): ("planRejected \(reason.rawValue)", [url.path])
        case .crossVolume(let url): ("crossVolume", [url.path])
        case .appRunning: ("appRunning", [])
        case .stageFailed(let url, let why): ("stageFailed \(why)", [url.path])
        case .nothingStaged(let skipped): ("nothingStaged", skipped.map(\.url.path))
        case .cancelled: ("cancelled", [])
        case .stagingInProgress: ("stagingInProgress", [])
        case .unknownReceipt(let id): ("unknownReceipt \(id.uuidString)", [])
        case .invalidState(_, let status): ("invalidState \(status)", [])
        case .restoreConflict(let url): ("restoreConflict", [url.path])
        case .restoreFailed(let url, let why): ("restoreFailed \(why)", [url.path])
        case .unsafePendingLocation(let url): ("unsafePendingLocation", [url.path])
        case .unsafeReservoirLocation(let url): ("unsafeReservoirLocation", [url.path])
        case .commitFailed(let url, let why): ("commitFailed \(why)", [url.path])
        }
    }
}
