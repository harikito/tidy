import Foundation

/// Connects providers to `SafeDeleter`. All removal goes through `SafeDeleter`; this type never calls
/// `FileManager.removeItem` itself.
///
/// Only `.safeToClear` categories can enter a plan, and the service decides that itself: it asks the
/// provider to classify each item by name instead of trusting the `safety` a caller attached, and it
/// repeats the check in `clean`, so a hand-built plan cannot smuggle in protected or unknown folders.
public actor CleaningService {
    private let deleter: SafeDeleter
    private var exclusions: ExclusionRules
    /// Providers seen by `plan`, keyed by location. `clean` only accepts plans for a known location.
    private var providers: [CacheLocation: any CacheProvider] = [:]

    public init(deleter: SafeDeleter = SafeDeleter(), exclusions: ExclusionRules = .none) {
        self.deleter = deleter
        self.exclusions = exclusions
    }

    /// Replaces the user's exclusion rules; they apply to every later `plan` and `stage`.
    public func setExclusions(_ rules: ExclusionRules) {
        exclusions = rules
    }

    /// Progress of stage / commit / undo, straight from `SafeDeleter`. Single consumer.
    public nonisolated var progressUpdates: AsyncStream<DeletionProgress> { deleter.progressUpdates }

    public func scan(_ provider: any CacheProvider) async throws -> ProviderScan {
        try await provider.scan()
    }

    /// Dry run. Categories that are not safe to clear are listed in `rejected` with the reason.
    public func plan(categories: [CacheCategory], provider: any CacheProvider) async -> DeletionPlan {
        providers[provider.location] = provider

        var eligible: [CacheEntry] = []
        var rejected: [RejectedItem] = []
        for category in categories {
            if category.safety != .safeToClear {
                let reason: RejectionReason = category.safety == .protected ? .protectedName : .unknownCategory
                rejected.append(RejectedItem(url: category.url, reason: reason))
            } else if let reason = Self.rejection(forItemAt: category.url, provider: provider, exclusions: exclusions) {
                rejected.append(RejectedItem(url: category.url, reason: reason))
            } else {
                eligible.append(CacheEntry(url: category.url, allocatedBytes: category.allocatedBytes, fileCount: category.fileCount))
            }
        }

        // An item whose companion is excluded stays too: the pair is only ever removed together.
        let split = Self.droppingItemsWithExcludedCompanions(eligible, provider: provider, exclusions: exclusions)
        eligible = split.kept
        rejected += split.dropped.map { RejectedItem(url: $0.url, reason: .excluded) }

        eligible += Self.companionEntries(of: eligible, provider: provider)

        // Rule 5: refusals made here never reach the deleter's own journal entries, so write them now.
        await deleter.recordRejections(
            rejected.map { ($0.url, Self.journalDetail(for: $0.reason, provider: provider)) }, in: provider.location
        )

        let base = await deleter.plan(entries: eligible, in: provider.location)
        return DeletionPlan(location: base.location, items: base.items, rejected: rejected + base.rejected)
    }

    /// Stages the plan and commits automatically after `undoWindow` unless `undo` is called first.
    public func clean(plan: DeletionPlan, undoWindow: Duration = .seconds(5)) async throws -> DeletionReceipt {
        let receipt = try await stage(plan: plan)
        try await deleter.scheduleCommit(of: receipt, after: undoWindow)
        return receipt
    }

    /// Moves the plan into `.pending` only (after the same safety checks as `clean`); start the undo window
    /// with `scheduleCommit` once the UI has shown the result.
    public func stage(plan: DeletionPlan) async throws -> DeletionReceipt {
        guard let provider = providers[plan.location] else {
            await deleter.recordRejections([(plan.location.rootURL, "stage: invalidLocation")], in: plan.location)
            throw DeletionError.invalidLocation(plan.location.rootURL)
        }
        for item in plan.items {
            if let reason = Self.rejection(forItemAt: item.url, provider: provider, exclusions: exclusions) {
                await deleter.recordRejections(
                    [(item.url, "stage: " + Self.journalDetail(for: reason, provider: provider))], in: plan.location
                )
                throw DeletionError.planRejected(item.url, reason)
            }
            let parent = item.url.deletingLastPathComponent()
            let companions = provider.companionItemNames(ofCacheItemNamed: item.url.lastPathComponent)
            if companions.contains(where: { exclusions.excludes(parent.appendingPathComponent($0)) }) {
                await deleter.recordRejections([(item.url, "stage: excluded")], in: plan.location)
                throw DeletionError.planRejected(item.url, .excluded)
            }
        }
        return try await deleter.stage(plan)
    }

    public func scheduleCommit(of receipt: DeletionReceipt, after undoWindow: Duration) async throws {
        try await deleter.scheduleCommit(of: receipt, after: undoWindow)
    }

    /// Stops a stage in progress; the stage puts every item back and throws `DeletionError.cancelled`.
    public func cancelStaging() async {
        await deleter.cancelStaging()
    }

    /// Restores a staged cleaning. Refused while the app is running.
    public func undo(_ receipt: DeletionReceipt) async throws {
        try await deleter.undo(receipt)
    }

    /// Removes leftover undo reservoirs of `provider` (quit or crash during an undo window, incomplete
    /// commit) once they are older than `minimumAge`. Only staged items the provider classifies as
    /// `.safeToClear` qualify; a reservoir holding anything else is kept and reported.
    public func purgeStaleReservoirs(
        of provider: any CacheProvider, olderThan minimumAge: Duration = .seconds(600)
    ) async -> ReservoirPurgeReport {
        await deleter.purgeStaleReservoirs(in: provider.location, olderThan: minimumAge) { name in
            provider.safety(ofCacheItemNamed: name) == .safeToClear
        }
    }

    // MARK: - Private

    /// Existing, safe-to-clear siblings the provider says belong with the eligible items (not already listed).
    private static func companionEntries(of eligible: [CacheEntry], provider: any CacheProvider) -> [CacheEntry] {
        var known = Set(eligible.map(\.url.lastPathComponent))
        var extra: [CacheEntry] = []
        for entry in eligible {
            let parent = entry.url.deletingLastPathComponent()
            for name in provider.companionItemNames(ofCacheItemNamed: entry.url.lastPathComponent)
            where !known.contains(name) && provider.safety(ofCacheItemNamed: name) == .safeToClear {
                let url = parent.appendingPathComponent(name)
                guard PathValidator.exists(url) else { continue }
                let size = DirectorySizer.measure(url)
                extra.append(CacheEntry(url: url, allocatedBytes: size.allocatedBytes, fileCount: size.fileCount))
                known.insert(name)
            }
        }
        return extra
    }

    /// The journal text for a refusal; a custom root that is no longer the validated folder is named as such.
    private static func journalDetail(for reason: RejectionReason, provider: any CacheProvider) -> String {
        if reason == .outsideWhitelist, let custom = provider as? CustomCacheProvider, !custom.isRootStillTrusted {
            return "untrusted_root"
        }
        return reason.rawValue
    }

    private static func droppingItemsWithExcludedCompanions(
        _ entries: [CacheEntry], provider: any CacheProvider, exclusions: ExclusionRules
    ) -> (kept: [CacheEntry], dropped: [CacheEntry]) {
        guard !exclusions.isEmpty else { return (entries, []) }
        var kept: [CacheEntry] = []
        var dropped: [CacheEntry] = []
        for entry in entries {
            let parent = entry.url.deletingLastPathComponent()
            let blocked = provider.companionItemNames(ofCacheItemNamed: entry.url.lastPathComponent).contains {
                exclusions.excludes(parent.appendingPathComponent($0))
            }
            if blocked { dropped.append(entry) } else { kept.append(entry) }
        }
        return (kept, dropped)
    }

    /// Item must be a direct child of the cache root whose name the provider classifies as safe, and not excluded.
    private static func rejection(
        forItemAt url: URL, provider: any CacheProvider, exclusions: ExclusionRules
    ) -> RejectionReason? {
        if let reason = rejection(forItemAt: url, provider: provider) { return reason }
        return exclusions.excludes(url) ? .excluded : nil
    }

    private static func rejection(forItemAt url: URL, provider: any CacheProvider) -> RejectionReason? {
        if let custom = provider as? CustomCacheProvider, !custom.isRootStillTrusted { return .outsideWhitelist }
        guard let root = PathValidator.resolvedRoot(provider.location.rootURL),
              PathValidator.candidateURL(for: url).deletingLastPathComponent().pathComponents == root.pathComponents
        else { return .outsideWhitelist }
        switch provider.safety(ofCacheItemNamed: url.lastPathComponent) {
        case .safeToClear: return nil
        case .protected: return .protectedName
        case .unknown: return .unknownCategory
        }
    }
}
