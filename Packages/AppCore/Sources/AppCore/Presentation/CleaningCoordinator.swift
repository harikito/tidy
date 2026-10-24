import Foundation
import Observation

/// Owns one `CleaningViewModel` per registered provider and decides which one the UI shows.
///
/// Providers stay isolated: each model has its own `CleaningService`, so selection, scan results, undo window
/// and progress never mix. The one thing they share is a lock: while any provider is cleaning or in its undo
/// window, the others cannot start a cleaning.
@MainActor
@Observable
public final class CleaningCoordinator {
    public let registry: ProviderRegistry
    /// Custom cache folders from the config that were refused (a stale or tampered entry), with the reason.
    public let rejectedCustomPaths: [(path: CustomCachePath, reason: CustomPathRejection)]
    /// One model per provider, in registry order.
    public let models: [CleaningViewModel]
    public private(set) var activeModel: CleaningViewModel
    /// "Очистить всё безопасное": confirmation, progress and the result of the last run.
    public private(set) var cleanAllState: CleanAllState = .idle
    @ObservationIgnored private var cleanAllStopRequested = false

    public var isAnyBusy: Bool { models.contains { $0.isBusy } }

    public var totalCleanableBytes: Int64 { models.reduce(0) { $0 + $1.cleanableBytes } }

    public init(
        registry: ProviderRegistry,
        rejectedCustomPaths: [(path: CustomCachePath, reason: CustomPathRejection)] = [],
        makeModel: (any CacheProvider) -> CleaningViewModel = { CleaningViewModel.make(provider: $0) }
    ) {
        self.registry = registry
        self.rejectedCustomPaths = rejectedCustomPaths
        let primary = makeModel(registry.first)
        let rest = registry.others.map(makeModel)
        models = [primary] + rest
        activeModel = primary
        for model in models {
            model.blockingReasonProvider = { [weak self, weak model] in
                guard let self, let model else { return nil }
                if case .running(let current, _, _) = self.cleanAllState, current != model.provider.id {
                    return "Идёт очистка всех редакторов"
                }
                guard let other = self.models.first(where: { $0 !== model && $0.isBusy }) else { return nil }
                return "Идёт очистка: \(other.provider.displayName)"
            }
        }
    }

    /// Production wiring: the built-in providers. `capCutUserDataURL` points CapCut at a test copy; Adobe is
    /// added from `adobeHomeURL` when given (the app passes the real home, and nothing on a test copy).
    ///
    /// `customPaths` adds the user's own cache folders and exclusion rules. Every path is validated again here;
    /// the roots of the accepted ones, and only those, are added to the deleter's allowlist.
    public static func standard(
        capCutUserDataURL: URL? = nil, adobeHomeURL: URL? = nil, undoWindow: Duration = .seconds(5),
        customPaths: CustomPathsConfig = CustomPathsConfig()
    ) -> CleaningCoordinator {
        let base = ProviderRegistry.builtIn(capCutUserDataURL: capCutUserDataURL, adobeHomeURL: adobeHomeURL)
        let custom = base.addingCustom(customPaths.paths)
        let allowlist = CacheRootAllowlist.standard.adding(customProviders: custom.registry.customProviders)
        return CleaningCoordinator(registry: custom.registry, rejectedCustomPaths: custom.rejected) {
            CleaningViewModel.make(
                provider: $0, undoWindow: undoWindow, allowlist: allowlist, exclusions: customPaths.exclusions
            )
        }
    }

    // MARK: - Editor list

    /// One line of the editor list: what the provider is called, what it can free, whether it is shown.
    public struct EditorRow: Sendable, Equatable, Identifiable {
        public enum Status: Sendable, Equatable { case checking, ready, empty, notFound, noAccess, failed }

        public let id: String
        public let title: String
        public let detail: String
        public let cleanableBytes: Int64
        public let status: Status
        public let isActive: Bool
        public let isRunning: Bool
    }

    /// `true` when there is more than one editor to choose from.
    public var hasChoice: Bool { models.count > 1 }

    /// The editor list in registry order.
    public var editorRows: [EditorRow] {
        models.map { model in
            let status: EditorRow.Status
            let detail: String
            switch model.state {
            case .loading: (status, detail) = (.checking, "Проверяем…")
            case .notFound: (status, detail) = (.notFound, "Не найден")
            case .noAccess: (status, detail) = (.noAccess, "Нет доступа")
            case .failed: (status, detail) = (.failed, "Не удалось прочитать")
            case .empty: (status, detail) = (.empty, "Кеш пуст")
            case .ready: (status, detail) = (.ready, SizeFormatter.string(fromBytes: model.cleanableBytes))
            }
            return EditorRow(
                id: model.provider.id, title: model.provider.displayName, detail: detail,
                cleanableBytes: model.cleanableBytes, status: status, isActive: model === activeModel,
                isRunning: model.isAppRunning
            )
        }
    }

    // MARK: - Clean all safe

    public var isCleaningAll: Bool {
        if case .running = cleanAllState { return true }
        return false
    }

    /// Something is ready to clear and nothing is cleaning, confirming or running.
    public var canRequestCleanAll: Bool { !isAnyBusy && !isCleaningAll && totalCleanableBytes > 0 }

    /// First step: builds the list of what would be cleaned and asks for confirmation. Changes nothing on disk.
    public func requestCleanAll() {
        guard canRequestCleanAll else { return }
        var entries: [CleanAllPlan.Entry] = []
        var skipped: [CleanAllPlan.Skipped] = []
        for model in models where model.state == .ready && model.cleanableBytes > 0 {
            model.refreshEnvironment()
            let id = model.provider.id
            let title = model.provider.displayName
            if model.isAppRunning {
                skipped.append(.init(id: id, title: title, reason: "приложение запущено"))
            } else {
                entries.append(.init(id: id, title: title, bytes: model.cleanableBytes))
            }
        }
        let plan = CleanAllPlan(entries: entries, skipped: skipped)
        if entries.isEmpty {
            cleanAllState = .finished(CleanAllSummary(items: [], skipped: skipped, stoppedEarly: false))
        } else {
            cleanAllState = .confirming(plan)
        }
    }

    /// Backs out of the confirmation; during a run it stops after the editor that is being cleaned.
    public func cancelCleanAll() {
        switch cleanAllState {
        case .confirming: cleanAllState = .idle
        case .running: cleanAllStopRequested = true
        case .idle, .finished: break
        }
    }

    /// Hides the result of the last run.
    public func dismissCleanAllResult() {
        if case .finished = cleanAllState { cleanAllState = .idle }
    }

    /// Second step, only valid after `requestCleanAll()`. Cleans the editors one after another, each through
    /// its own plan → `.pending` → undo window → commit, and waits for one editor's undo window to end before
    /// starting the next. The panel follows along (the active editor is the one being cleaned).
    public func confirmCleanAll() async {
        guard case .confirming(let plan) = cleanAllState else { return }
        cleanAllStopRequested = false
        var items: [CleanAllSummary.Item] = []
        var skipped = plan.skipped
        var stoppedEarly = false

        for (offset, entry) in plan.entries.enumerated() {
            if cleanAllStopRequested {
                stoppedEarly = true
                break
            }
            guard let model = model(forProviderID: entry.id) else { continue }
            cleanAllState = .running(current: entry.id, index: offset + 1, total: plan.entries.count)
            select(providerID: entry.id)
            if !model.areAllCleanableSelected { model.toggleSelectAll() }
            model.requestClean()
            guard model.isConfirming else {
                skipped.append(.init(id: entry.id, title: entry.title, reason: model.cleanDisabledReason ?? "нечего очищать"))
                continue
            }
            await model.confirmClean()
            guard let banner = model.undoBanner else {
                items.append(.init(id: entry.id, title: entry.title, outcome: .failed(model.message ?? "Не удалось очистить")))
                continue
            }
            var wasUndone = false
            while model.isBusy {
                if model.isUndoing || model.restoredNotice != nil { wasUndone = true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if model.restoredNotice != nil { wasUndone = true }
            items.append(.init(id: entry.id, title: entry.title, outcome: wasUndone ? .undone : .cleaned(banner.freedBytes)))
        }

        cleanAllStopRequested = false
        cleanAllState = .finished(CleanAllSummary(items: items, skipped: skipped, stoppedEarly: stoppedEarly))
    }

    /// Scans every provider that has not been scanned yet, so the list shows sizes before an editor is picked.
    public func prepareAll() async {
        for model in models where model.scanResult == nil && !model.isScanning {
            await model.rescan()
        }
    }

    public func model(forProviderID id: String) -> CleaningViewModel? {
        models.first { $0.provider.id == id }
    }

    /// Makes `id` the shown provider; unknown ids and switching away from a busy provider are ignored.
    @discardableResult
    public func select(providerID id: String) -> Bool {
        guard let model = model(forProviderID: id), !activeModel.isBusy else { return false }
        activeModel = model
        return true
    }

    /// Quiet refresh of every provider (see `CleaningViewModel.refresh(reason:)`).
    public func refreshAll(reason: CleaningViewModel.RefreshReason) async {
        for model in models { await model.refresh(reason: reason) }
    }
}
