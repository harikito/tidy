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
        confirmsGestureWithTwoClicks: Bool = false,
        makeModel: (any CacheProvider) -> CleaningViewModel = { CleaningViewModel.make(provider: $0) }
    ) {
        self.registry = registry
        self.rejectedCustomPaths = rejectedCustomPaths
        self.confirmsGestureWithTwoClicks = confirmsGestureWithTwoClicks
        let primary = makeModel(registry.first)
        let rest = registry.others.map(makeModel)
        models = [primary] + rest
        activeModel = primary
        for model in models {
            model.blockingReasonProvider = { [weak self, weak model] in
                guard let self, let model else { return nil }
                if case .running(let current, _, _) = self.cleanAllState, current != model.provider.id {
                    return L10n.string("coordinator.busy.cleaningAll")
                }
                guard let other = self.models.first(where: { $0 !== model && $0.isBusy }) else { return nil }
                return L10n.string("coordinator.busy.cleaning \(other.provider.displayName)")
            }
        }
    }

    /// Production wiring: the built-in providers. `capCutUserDataURL` points CapCut at a test copy; Adobe is
    /// added from `adobeHomeURL` when given (the app passes the real home, and nothing on a test copy).
    ///
    /// `customPaths` adds the user's own cache folders and exclusion rules. Every path is validated again here;
    /// the roots of the accepted ones, and only those, are added to the deleter's allowlist.
    ///
    /// `confirmsGestureWithTwoClicks` has no default: the app passes its saved setting, so the coordinator
    /// follows it from the start, before any screen is shown.
    public static func standard(
        capCutUserDataURL: URL? = nil, adobeHomeURL: URL? = nil, undoWindow: Duration = .seconds(5),
        customPaths: CustomPathsConfig = CustomPathsConfig(), confirmsGestureWithTwoClicks: Bool
    ) -> CleaningCoordinator {
        let base = ProviderRegistry.builtIn(capCutUserDataURL: capCutUserDataURL, adobeHomeURL: adobeHomeURL)
        let custom = base.addingCustom(customPaths.paths)
        let allowlist = CacheRootAllowlist.standard.adding(customProviders: custom.registry.customProviders)
        return CleaningCoordinator(
            registry: custom.registry, rejectedCustomPaths: custom.rejected,
            confirmsGestureWithTwoClicks: confirmsGestureWithTwoClicks
        ) {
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
        /// The user's checkbox; on by default. Only a row that `canBeChecked` takes part in a clean.
        public var isChecked = true

        /// Something to free right now: ready, a non-zero safe amount, and the editor is not running.
        public var canBeChecked: Bool { status == .ready && cleanableBytes > 0 && !isRunning }

        /// The row asks for the user's attention instead of offering a size: running with cache to free,
        /// no access to its folder, or a read error.
        public var needsAttention: Bool {
            switch status {
            case .noAccess, .failed: true
            case .ready: isRunning && cleanableBytes > 0
            case .checking, .empty, .notFound: false
            }
        }

        /// Shown in the panel: there is something to clean, or the user has to do something. Editors that
        /// are not installed, still being measured or have nothing to free are left out.
        public var isShown: Bool { canBeChecked || needsAttention }

        /// The short status shown in place of the size, or `nil` for a row that shows its size.
        public var statusText: String? {
            switch status {
            case .noAccess: PanelText.rowNoAccess
            case .failed: PanelText.rowFailed
            case .ready where isRunning && cleanableBytes > 0: PanelText.rowRunning
            default: nil
            }
        }
    }

    /// `true` when there is more than one editor to choose from.
    public var hasChoice: Bool { models.count > 1 }

    /// The editor list in registry order.
    public var editorRows: [EditorRow] {
        models.map { model in
            let status: EditorRow.Status
            let detail: String
            switch model.state {
            case .loading: (status, detail) = (.checking, L10n.string("editor.status.checking"))
            case .notFound: (status, detail) = (.notFound, L10n.string("editor.status.notFound"))
            case .noAccess: (status, detail) = (.noAccess, L10n.string("editor.status.noAccess"))
            case .failed: (status, detail) = (.failed, L10n.string("editor.status.failed"))
            case .empty: (status, detail) = (.empty, L10n.string("editor.status.empty"))
            case .ready: (status, detail) = (.ready, SizeFormatter.string(fromBytes: model.cleanableBytes))
            }
            return EditorRow(
                id: model.provider.id, title: model.provider.displayName, detail: detail,
                cleanableBytes: model.cleanableBytes, status: status, isActive: model === activeModel,
                isRunning: model.isAppRunning, isChecked: !uncheckedEditorIDs.contains(model.provider.id)
            )
        }
    }

    // MARK: - The panel: shown editors and their checkboxes

    /// What the panel shows in place of the cleaning card.
    public enum PanelContent: Sendable, Equatable {
        /// Nothing to show yet: an editor is still being measured.
        case measuring
        /// At least one editor row to show.
        case editors
        /// Every editor is empty or not installed.
        case allClean
    }

    /// Editors the user unchecked. Everything else is checked, including editors that appear later.
    public private(set) var uncheckedEditorIDs: Set<String> = []

    /// The rows the notch panel and the popover show, in registry order (see `EditorRow.isShown`). A single
    /// installed editor still gets its row, so it is clear what "Очистить" cleans.
    public var shownEditorRows: [EditorRow] { editorRows.filter(\.isShown) }

    public var panelContent: PanelContent {
        if editorRows.contains(where: \.isShown) { return .editors }
        return models.contains { $0.state == .loading } ? .measuring : .allClean
    }

    public func isChecked(providerID id: String) -> Bool { !uncheckedEditorIDs.contains(id) }

    /// Checks or unchecks one editor. Locked while a clean, a confirmation or an undo window is in progress,
    /// so the amount being cleaned never changes under the user.
    public func toggleChecked(providerID id: String) {
        guard model(forProviderID: id) != nil, !isAnyBusy, !isCleaningAll, !isConfirmingClean else { return }
        if uncheckedEditorIDs.contains(id) {
            uncheckedEditorIDs.remove(id)
        } else {
            uncheckedEditorIDs.insert(id)
        }
    }

    /// Checked editors that can be cleaned right now (ready, something to free, not running), in order.
    /// A clean takes every category the engine marks safe (`cleanableCategories`); the panel adds nothing.
    public var checkedModels: [CleaningViewModel] {
        models.filter { model in
            isChecked(providerID: model.provider.id) && model.state == .ready && model.cleanableBytes > 0
                && !model.isAppRunning
        }
    }

    /// The big number: what "Очистить" frees across the checked editors.
    public var checkedBytes: Int64 { checkedModels.reduce(0) { $0 + $1.cleanableBytes } }

    /// A shown, checked editor holds cache but is running: the clean waits until it is closed.
    public var runningCheckedModel: CleaningViewModel? {
        models.first { model in
            isChecked(providerID: model.provider.id) && model.state == .ready && model.cleanableBytes > 0
                && model.isAppRunning
        }
    }

    /// Why "Очистить" (button, hold or swipe) is unavailable, or `nil` when it can clean.
    public var cleanDisabledReason: String? {
        if isCleaningAll { return PanelText.cleaningInProgress }
        if let busy = models.first(where: \.isBusy) {
            return busy.undoBanner != nil ? PanelText.waitForUndoWindow : PanelText.pleaseWait
        }
        if !checkedModels.isEmpty { return nil }
        if let running = runningCheckedModel { return running.appRunningText }
        if shownEditorRows.contains(where: \.canBeChecked) { return PanelText.nothingChecked }
        if shownEditorRows.contains(where: { $0.status == .noAccess }) { return PanelText.noAccessHint }
        return PanelText.nothingToClean
    }

    public var canClean: Bool { cleanDisabledReason == nil }

    /// Swipe and hold are available exactly when the button is.
    public var canCleanByGesture: Bool { canClean && !isConfirmingClean }

    /// The two-click confirmation ("Удалить 432 МБ?") is open.
    public var isConfirmingClean: Bool {
        if case .confirming = cleanAllState { return true }
        return false
    }

    /// Amount asked about in the two-click confirmation.
    public var confirmingBytes: Int64? {
        if case .confirming(let plan) = cleanAllState { return plan.totalBytes }
        return nil
    }

    /// The "Подтверждать двумя кликами" setting. When on, a gesture only opens the same confirmation as the
    /// button ("Удалить 432 МБ?") and never starts the clean by itself. Given at creation from the app's
    /// saved setting (see `standard`) and updated when the setting changes.
    public var confirmsGestureWithTwoClicks: Bool

    /// Gesture path (swipe or hold): cleans the checked editors without the confirmation step, one after
    /// another, each through its own plan → `.pending` → undo window → commit (see `confirmCleanAll`).
    /// Returns once the first editor's clean has started and returned (staged, failed or refused), like a
    /// single editor's gesture did; the rest of the run carries on in the background.
    /// With `confirmsGestureWithTwoClicks` it stops at the confirmation, like the button does.
    public func cleanCheckedFromGesture() async {
        guard canCleanByGesture else {
            activeModel.gestureDragCancelled()
            return
        }
        requestCleanAll()
        guard isConfirmingClean, !confirmsGestureWithTwoClicks else {
            activeModel.gestureDragCancelled()
            return
        }
        let signal = FirstEditorSignal()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            signal.continuation = continuation
            Task { await self.confirmCleanAll(firstEditorDone: { signal.fire() }) }
        }
    }

    // MARK: - Clean all safe

    public var isCleaningAll: Bool {
        if case .running = cleanAllState { return true }
        return false
    }

    /// Something is ready to clear and nothing is cleaning, confirming or running.
    public var canRequestCleanAll: Bool { !isAnyBusy && !isCleaningAll && totalCleanableBytes > 0 }

    /// First step: builds the list of what would be cleaned (the checked editors) and asks for confirmation.
    /// Changes nothing on disk.
    public func requestCleanAll() {
        guard canRequestCleanAll else { return }
        var entries: [CleanAllPlan.Entry] = []
        var skipped: [CleanAllPlan.Skipped] = []
        for model in models where model.state == .ready && model.cleanableBytes > 0
            && isChecked(providerID: model.provider.id) {
            model.refreshEnvironment()
            let id = model.provider.id
            let title = model.provider.displayName
            if model.isAppRunning {
                skipped.append(.init(id: id, title: title, reason: L10n.string("cleanAll.skipped.appRunning")))
            } else {
                entries.append(.init(id: id, title: title, bytes: model.cleanableBytes))
            }
        }
        let plan = CleanAllPlan(entries: entries, skipped: skipped)
        if entries.isEmpty && skipped.isEmpty {
            return
        } else if entries.isEmpty {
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
    /// starting the next. The panel follows along (the active editor is the one being cleaned). An undo means
    /// the user changed their mind: the editors after it are left alone.
    public func confirmCleanAll() async {
        await confirmCleanAll(firstEditorDone: nil)
    }

    /// `firstEditorDone` is called once, when the first editor's clean has returned (or the run ends sooner).
    private func confirmCleanAll(firstEditorDone: (() -> Void)?) async {
        var notifyFirst = firstEditorDone
        defer { notifyFirst?() }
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
                let reason = model.cleanDisabledReason ?? L10n.string("cleanAll.skipped.nothingToClean")
                skipped.append(.init(id: entry.id, title: entry.title, reason: reason))
                continue
            }
            await model.confirmClean()
            notifyFirst?()
            notifyFirst = nil
            guard let banner = model.undoBanner else {
                items.append(.init(id: entry.id, title: entry.title, outcome: .failed(model.message ?? L10n.string("cleanAll.failed"))))
                continue
            }
            var wasUndone = false
            while model.isBusy {
                if model.isUndoing || model.restoredNotice != nil { wasUndone = true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if model.restoredNotice != nil { wasUndone = true }
            items.append(.init(id: entry.id, title: entry.title, outcome: wasUndone ? .undone : .cleaned(banner.freedBytes)))
            if wasUndone, offset < plan.entries.count - 1 {
                stoppedEarly = true
                break
            }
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

/// Resumes the gesture's wait exactly once, when the first editor of a run is done (or the run ends).
@MainActor
private final class FirstEditorSignal {
    var continuation: CheckedContinuation<Void, Never>?

    func fire() {
        continuation?.resume()
        continuation = nil
    }
}
