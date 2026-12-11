import Foundation
import Observation

public struct UndoBanner: Sendable, Equatable {
    public let freedBytes: Int64
    public internal(set) var secondsRemaining: Int

    public var text: String { L10n.string("undo.banner.freed \(SizeFormatter.string(fromBytes: freedBytes))") }
    public var undoButtonTitle: String { L10n.string("undo.banner.button \(secondsRemaining)") }
}

/// "+432 МБ" next to the free space for a few seconds after the final deletion.
public struct FreedNotice: Sendable, Equatable {
    public let bytes: Int64
    public var text: String { SizeFormatter.freedString(fromBytes: bytes) }

    public init(bytes: Int64) { self.bytes = bytes }
}

/// "Вернул 587 МБ" for a moment after an undo.
public struct RestoredNotice: Sendable, Equatable {
    public let bytes: Int64
    public var text: String { L10n.string("undo.restored \(SizeFormatter.string(fromBytes: bytes))") }

    public init(bytes: Int64) { self.bytes = bytes }
}

/// What the cleaning indicator shows: real deleter progress, smoothed for display.
public struct CleaningProgress: Sendable, Equatable {
    public enum Stage: Sendable, Equatable {
        /// Items are being moved out of the cache.
        case freeing
        /// All moved; the undo window is open.
        case done
        case failed(String)
        /// Undo was pressed while moving; everything was put back.
        case cancelled
    }

    public internal(set) var stage: Stage
    /// Displayed fill, 0...1. Never ahead of the real progress.
    public internal(set) var fraction: Double
    public let totalBytes: Int64

    public init(stage: Stage, fraction: Double, totalBytes: Int64) {
        self.stage = stage
        self.fraction = min(1, max(0, fraction))
        self.totalBytes = max(0, totalBytes)
    }

    public var freedBytes: Int64 { Int64((Double(totalBytes) * fraction).rounded()) }

    public var isFailure: Bool {
        if case .failed = stage { return true }
        return false
    }

    public var text: String {
        switch stage {
        case .freeing:
            let freed = SizeFormatter.string(fromBytes: freedBytes)
            return L10n.string("cleaning.progress.freedOf \(freed) \(SizeFormatter.string(fromBytes: totalBytes))")
        case .done:
            return L10n.string("cleaning.progress.done \(SizeFormatter.string(fromBytes: totalBytes))")
        case .failed(let reason):
            return reason
        case .cancelled:
            return L10n.string("cleaning.cancelled")
        }
    }
}

public struct ProjectRow: Sendable, Equatable, Identifiable {
    public let id: URL
    public let name: String
    public let ageText: String
    public let sizeText: String
    /// Project contents are never measured (rule 9): there is no size to show, the row gets a "Защищено" badge.
    public let isProtected: Bool
}

/// Presentation logic for the menu bar panel. Views only render its state and forward taps.
///
/// Everything that touches the disk goes through `CleaningService`; this type never deletes on its own,
/// and cleaning only starts after `requestClean()` followed by `confirmClean()`.
@MainActor
@Observable
public final class CleaningViewModel {
    public enum ScreenState: Equatable, Sendable {
        case loading
        case notFound
        case noAccess
        case empty
        case ready
        case failed(String)
    }

    public let provider: any CacheProvider
    @ObservationIgnored private let service: CleaningService
    @ObservationIgnored private let runningChecker: any RunningAppChecking
    @ObservationIgnored private let diskSpaceProvider: any DiskSpaceProviding
    @ObservationIgnored private let undoWindow: Duration
    @ObservationIgnored private let tickInterval: Duration
    @ObservationIgnored private let freedNoticeDuration: Duration
    @ObservationIgnored private let restoredNoticeDuration: Duration
    @ObservationIgnored private let undoRewindDuration: Duration
    @ObservationIgnored private let now: @Sendable () -> Date

    public private(set) var state: ScreenState = .loading
    public private(set) var scanResult: ProviderScan?
    public private(set) var isScanning = false
    public private(set) var diskSpace: DiskSpace?
    public private(set) var isAppRunning = false
    public private(set) var selection: Set<URL> = []
    public var isUntouchedExpanded = false
    public private(set) var isConfirming = false
    public private(set) var isWorking = false
    public private(set) var preview: DeletionPlan?
    public private(set) var undoBanner: UndoBanner?
    /// One-line status or error shown under the controls.
    public private(set) var message: String?
    /// The cleaning indicator; `nil` when no cleaning is shown.
    public private(set) var cleaningProgress: CleaningProgress?
    /// Final deletion after the undo window, 0...1; `nil` when nothing is being deleted.
    public private(set) var commitFraction: Double?
    /// Shown for `freedNoticeDuration` after the final deletion; `nil` otherwise.
    public private(set) var freedNotice: FreedNotice?
    @ObservationIgnored private var freedNoticeTask: Task<Void, Never>?
    /// The one active state of the cleaning area (card, dragging, committing, progress, success, …).
    public private(set) var cleaningStage = CleaningStageModel()
    /// An undo is in flight; a second press is ignored.
    public private(set) var isUndoing = false
    /// "Вернул N МБ", shown for `restoredNoticeDuration` after an undo.
    public private(set) var restoredNotice: RestoredNotice?
    @ObservationIgnored private var restoredNoticeTask: Task<Void, Never>?
    @ObservationIgnored private var undoDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var undoExpiredWhileUndoing = false
    @ObservationIgnored private let progressMinimumDuration: TimeInterval
    /// Set by the UI from the system "Reduce Motion": the freed amount then updates at most 4 times a second
    /// instead of 20.
    @ObservationIgnored public var prefersReducedMotion = false
    @ObservationIgnored private var realStagingFraction: Double = 0
    @ObservationIgnored private var rescanRequested = false
    @ObservationIgnored private var progressListener: Task<Void, Never>?
    @ObservationIgnored private var didPurgeReservoirs = false

    /// Why a quiet refresh was requested.
    public enum RefreshReason: Sendable, Equatable {
        /// Files in the cache changed (reported by a watcher).
        case fileSystemChange
        /// The owning app started or quit, or free disk space changed.
        case appStateChange
        case manual
    }

    /// Set by the app: called with `true` when a panel shows this model and `false` when it closes. Drives
    /// `CacheWatchController` (no refreshes while nothing is on screen).
    @ObservationIgnored public var panelVisibilityChanged: (@MainActor (Bool) -> Void)?
    /// Set by `CleaningCoordinator`: a reason why another provider's cleaning blocks this one, or `nil`.
    @ObservationIgnored public var blockingReasonProvider: (@MainActor () -> String?)?
    /// Bumped by every scan; a quiet refresh whose number is no longer current is discarded.
    @ObservationIgnored private var scanGeneration = 0
    /// Cleanable categories seen by the last applied scan: tells "new folder" from "folder the user unchecked".
    @ObservationIgnored private var knownCleanable: Set<URL> = []

    @ObservationIgnored var undoTask: Task<Void, Never>?
    @ObservationIgnored private(set) var activeReceipt: DeletionReceipt?

    public init(
        provider: any CacheProvider,
        service: CleaningService,
        runningChecker: any RunningAppChecking,
        diskSpaceProvider: any DiskSpaceProviding,
        undoWindow: Duration = .seconds(5),
        tickInterval: Duration = .seconds(1),
        progressMinimumDuration: TimeInterval = 1.1,
        freedNoticeDuration: Duration = .seconds(4),
        restoredNoticeDuration: Duration = .milliseconds(1500),
        undoRewindDuration: Duration = .milliseconds(250),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.provider = provider
        self.service = service
        self.runningChecker = runningChecker
        self.diskSpaceProvider = diskSpaceProvider
        self.undoWindow = undoWindow
        self.tickInterval = tickInterval
        self.now = now
        self.progressMinimumDuration = progressMinimumDuration
        self.freedNoticeDuration = freedNoticeDuration
        self.restoredNoticeDuration = restoredNoticeDuration
        self.undoRewindDuration = undoRewindDuration
        listenToProgress()
    }

    /// Production wiring for any provider: its own `CleaningService` (the progress stream has one consumer).
    /// `allowlist` must include the roots of custom providers; `exclusions` are the user's skip rules.
    public static func make(
        provider: any CacheProvider, undoWindow: Duration = .seconds(5),
        allowlist: CacheRootAllowlist = .standard, exclusions: ExclusionRules = .none
    ) -> CleaningViewModel {
        CleaningViewModel(
            provider: provider,
            service: CleaningService(deleter: SafeDeleter(allowlist: allowlist), exclusions: exclusions),
            runningChecker: WorkspaceRunningAppChecker(),
            diskSpaceProvider: VolumeDiskSpaceProvider(),
            undoWindow: undoWindow
        )
    }

    /// Production wiring for CapCut. `userDataURL` overrides the data folder (used for testing on a copy).
    public static func capCut(userDataURL: URL? = nil, undoWindow: Duration = .seconds(5)) -> CleaningViewModel {
        make(provider: userDataURL.map { CapCutProvider(userDataURL: $0) } ?? CapCutProvider(), undoWindow: undoWindow)
    }

    // MARK: - Derived state

    private var categories: [CacheCategory] { scanResult?.categories ?? [] }

    /// Selectable, non-empty `.safeToClear` categories.
    public var cleanableCategories: [CacheCategory] {
        categories.filter { $0.safety == .safeToClear && $0.allocatedBytes > 0 }
    }

    /// Non-empty `.protected` / `.unknown` categories, shown greyed out without checkboxes.
    public var untouchedCategories: [CacheCategory] {
        categories.filter { $0.safety != .safeToClear && $0.allocatedBytes > 0 }
    }

    public var hiddenEmptyCount: Int { categories.filter { $0.allocatedBytes == 0 }.count }

    public var cleanableBytes: Int64 { cleanableCategories.reduce(0) { $0 + $1.allocatedBytes } }

    public var selectedCategories: [CacheCategory] { cleanableCategories.filter { selection.contains($0.url) } }

    public var selectedBytes: Int64 { selectedCategories.reduce(0) { $0 + $1.allocatedBytes } }

    public var cleanableText: String { L10n.string("panel.cleanable \(SizeFormatter.string(fromBytes: cleanableBytes))") }

    public var selectedText: String { L10n.string("panel.selected \(SizeFormatter.string(fromBytes: selectedBytes))") }

    public var appRunningText: String { L10n.string("panel.appRunning \(provider.displayName)") }

    /// Big number for the compact notch panel, e.g. "432 МБ".
    public var selectedSizeText: String { SizeFormatter.string(fromBytes: selectedBytes) }

    /// In-place confirmation title, e.g. "Удалить 432 МБ?".
    public var confirmShortText: String { L10n.string("panel.confirm.short \(selectedSizeText)") }

    public var untouchedTitle: String {
        let bytes = untouchedCategories.reduce(0) { $0 + $1.allocatedBytes }
        return L10n.string("panel.untouched \(untouchedCategories.count) \(SizeFormatter.string(fromBytes: bytes))")
    }

    public var confirmText: String {
        L10n.string("panel.confirm.long \(SizeFormatter.string(fromBytes: selectedBytes)) \(Self.wholeSeconds(undoWindow))")
    }

    public var previewTitle: String? {
        guard let preview else { return nil }
        return L10n.string("panel.preview.summary \(preview.items.count) \(SizeFormatter.string(fromBytes: preview.totalBytes))")
    }

    /// Project contents are never measured (rule 9), so a project has no size: it is shown as untouchable.
    public static func projectSizeText(allocatedBytes: Int64) -> String {
        allocatedBytes > 0 ? SizeFormatter.string(fromBytes: allocatedBytes) : L10n.string("category.untouched")
    }

    public var projectRows: [ProjectRow] {
        let current = now()
        return (scanResult?.projects ?? []).map {
            ProjectRow(
                id: $0.url,
                name: $0.name,
                ageText: ProjectAgeFormatter.string(lastModified: $0.lastModified, now: current),
                sizeText: Self.projectSizeText(allocatedBytes: $0.allocatedBytes),
                isProtected: $0.allocatedBytes <= 0
            )
        }
    }

    /// Why "Очистить" is disabled, or `nil` when it is enabled.
    public var cleanDisabledReason: String? {
        if state != .ready { return L10n.string("panel.disabled.nothingToClean") }
        if isAppRunning { return appRunningText }
        if let reason = blockingReasonProvider?() { return reason }
        if undoBanner != nil { return L10n.string("panel.disabled.waitForUndo") }
        if isWorking || isScanning { return L10n.string("panel.disabled.pleaseWait") }
        if selectedCategories.isEmpty { return L10n.string("panel.disabled.selectSomething") }
        return nil
    }

    public var canClean: Bool { cleanDisabledReason == nil }

    /// True while a confirmation, a clean or an undo window is in progress; panels must stay open.
    public var isBusy: Bool {
        isConfirming || isWorking || isUndoing || undoBanner != nil || cleaningProgress?.stage == .freeing
    }

    // MARK: - Undo window (single source of truth for the banner, strip and ring)

    /// Numbers for the countdown visuals; `nil` outside the undo window.
    public var undoCountdown: UndoCountdown? {
        undoDeadline == nil ? nil : UndoCountdown(total: undoWindow.timeInterval)
    }

    /// Seconds left of the real undo window, read from its deadline; `nil` outside the window.
    public var undoRemaining: TimeInterval? {
        undoDeadline.map { max(0, ContinuousClock.now.duration(to: $0).timeInterval) }
    }

    /// Undo is possible: a staged receipt, the window not over, and no undo already running.
    public var canUndo: Bool {
        activeReceipt != nil && !isUndoing && (undoRemaining ?? 0) > 0
    }

    // MARK: - Stage events from the gestures

    public func gestureDragBegan() { cleaningStage.send(.dragBegan) }
    public func gestureDragCancelled() { cleaningStage.send(.dragCancelled) }
    public func panelDidClose() {
        cleaningStage.send(.panelClosed)
        panelVisibilityChanged?(false)
    }
    public func spaceDidChange() { cleaningStage.send(.spaceChanged) }

    public var canPreview: Bool { state == .ready && !selectedCategories.isEmpty && !isWorking && !isScanning }

    public func isSelected(_ category: CacheCategory) -> Bool { selection.contains(category.url) }

    // MARK: - Panel lifecycle

    /// Call whenever the panel becomes visible: refreshes the running/disk status and scans once per app run.
    /// The first time, it also clears undo reservoirs left by an earlier session (quit during an undo window).
    public func panelDidAppear() async {
        panelVisibilityChanged?(true)
        await refreshEnvironmentInBackground()
        if !didPurgeReservoirs {
            didPurgeReservoirs = true
            let report = await service.purgeStaleReservoirs(of: provider)
            if report.freedBytes > 0 { await refreshEnvironmentInBackground() }
        }
        if scanResult == nil { await rescan() }
    }

    /// Same as `refreshEnvironment()`, but the volume and running-app queries run off the main thread and
    /// state is only touched when a value actually changed, so opening a panel never stalls a frame.
    public func refreshEnvironmentInBackground() async {
        let disk = diskSpaceProvider
        let checker = runningChecker
        let location = provider.location
        let (space, running) = await Task.detached(priority: .userInitiated) {
            (disk.currentDiskSpace(), checker.isAnyRunning(for: location))
        }.value
        if diskSpace != space { diskSpace = space }
        if isAppRunning != running { isAppRunning = running }
    }

    public func refreshEnvironment() {
        diskSpace = diskSpaceProvider.currentDiskSpace()
        isAppRunning = runningChecker.isAnyRunning(for: provider.location)
    }

    /// Scans in the background; previous results stay on screen until the new ones arrive.
    /// A request that arrives while a scan runs (e.g. undo right after a clean) scans again afterwards,
    /// so the result never reflects files that have since moved back.
    public func rescan() async {
        guard !isScanning else {
            rescanRequested = true
            return
        }
        isScanning = true
        defer { isScanning = false }
        if scanResult == nil { state = .loading }
        preview = nil
        isConfirming = false

        repeat {
            rescanRequested = false
            scanGeneration += 1
            do {
                let result = try await service.scan(provider)
                scanResult = result
                knownCleanable = Self.cleanableURLs(in: result)
                selection = knownCleanable
                state = result.categories.allSatisfy { $0.allocatedBytes == 0 } ? .empty : .ready
            } catch {
                scanResult = nil
                knownCleanable = []
                selection = []
                state = Self.state(for: error)
            }
        } while rescanRequested
        await refreshEnvironmentInBackground()
    }

    /// Quiet update for background events. Unlike `rescan()` it keeps what the user is doing: the checkbox
    /// selection (a folder that appeared is selected, one the user unchecked stays unchecked), an open
    /// confirmation and the preview. It shows no spinner, writes only what really changed, and does nothing
    /// while a scan or a cleaning is running (both end with their own scan); a result that a newer scan has
    /// overtaken is dropped. A transient read error keeps the data on screen.
    public func refresh(reason: RefreshReason) async {
        guard !isScanning, !isCleaningInProgress else { return }
        scanGeneration += 1
        let generation = scanGeneration
        let outcome: Result<ProviderScan, Error>
        do {
            outcome = .success(try await service.scan(provider))
        } catch {
            outcome = .failure(error)
        }
        if generation == scanGeneration, !isScanning, !isCleaningInProgress {
            switch outcome {
            case .success(let result):
                applyRefreshed(result)
            case .failure(let error):
                let failed = Self.state(for: error)
                if failed == .notFound || failed == .noAccess {
                    if scanResult != nil { scanResult = nil }
                    knownCleanable = []
                    if !selection.isEmpty { selection = [] }
                    if state != failed { state = failed }
                }
            }
        }
        if reason == .appStateChange { await refreshEnvironmentInBackground() }
    }

    /// A cleaning is staging, undoing or inside its undo window (an open confirmation does not count).
    private var isCleaningInProgress: Bool {
        isWorking || isUndoing || undoBanner != nil || cleaningProgress?.stage == .freeing
    }

    private func applyRefreshed(_ result: ProviderScan) {
        let cleanable = Self.cleanableURLs(in: result)
        // Under an open confirmation a new folder stays unchecked: the amount being confirmed never grows.
        let added = isConfirming ? [] : cleanable.subtracting(knownCleanable)
        let newSelection = selection.intersection(cleanable).union(added)
        knownCleanable = cleanable
        if scanResult != result { scanResult = result }
        if selection != newSelection { selection = newSelection }
        let newState: ScreenState = result.categories.allSatisfy { $0.allocatedBytes == 0 } ? .empty : .ready
        if state != newState { state = newState }
    }

    private static func cleanableURLs(in result: ProviderScan) -> Set<URL> {
        Set(result.categories.filter { $0.safety == .safeToClear && $0.allocatedBytes > 0 }.map(\.url))
    }

    // MARK: - Selection

    /// Only `.safeToClear` categories can be toggled.
    public func toggle(_ category: CacheCategory) {
        guard category.safety == .safeToClear else { return }
        if selection.contains(category.url) {
            selection.remove(category.url)
        } else {
            selection.insert(category.url)
        }
        preview = nil
        isConfirming = false
    }

    public var areAllCleanableSelected: Bool {
        !cleanableCategories.isEmpty && cleanableCategories.allSatisfy { selection.contains($0.url) }
    }

    /// "Выбрать всё" / "Снять всё": checks every cleanable category, or unchecks them all if all are checked.
    public func toggleSelectAll() {
        if areAllCleanableSelected {
            selection.subtract(cleanableCategories.map(\.url))
        } else {
            selection.formUnion(cleanableCategories.map(\.url))
        }
        preview = nil
        isConfirming = false
    }

    // MARK: - Dry run

    /// Builds the deletion plan for the current selection. Changes nothing on disk.
    public func showPreview() async {
        guard canPreview else { return }
        isWorking = true
        defer { isWorking = false }
        preview = await service.plan(categories: selectedCategories, provider: provider)
    }

    public func hidePreview() { preview = nil }

    // MARK: - Cleaning

    /// First step: asks for confirmation. Nothing is deleted yet.
    public func requestClean() {
        refreshEnvironment()
        guard canClean else { return }
        message = nil
        cleaningProgress = nil
        isConfirming = true
    }

    public func cancelClean() { isConfirming = false }

    /// Second step, only valid after `requestClean()`: stages the selection and starts the undo window.
    public func confirmClean() async {
        guard isConfirming else { return }
        isConfirming = false
        await clean(selectedCategories)
    }

    /// Gesture path (swipe or hold): the same plan → stage → undo window → commit as the button, without
    /// the separate confirmation step. `only` limits it to one category, which must be selected and
    /// `.safeToClear`; anything else is refused. Never cleans while the app is running or busy.
    public func cleanFromGesture(only category: CacheCategory? = nil) async {
        guard !isBusy || isConfirming else {
            cleaningStage.send(.dragCancelled)
            return
        }
        isConfirming = false
        if let category {
            guard category.safety == .safeToClear,
                  let selected = selectedCategories.first(where: { $0.url == category.url })
            else {
                cleaningStage.send(.dragCancelled)
                message = L10n.string("cleaning.error.cannotClean")
                return
            }
            await clean([selected])
        } else {
            await clean(selectedCategories)
        }
    }

    /// Gestures are available exactly when the clean button is.
    public var canCleanByGesture: Bool { canClean && !isBusy }

    private func clean(_ categories: [CacheCategory]) async {
        refreshEnvironment()
        guard canClean else {
            cleaningStage.send(.dragCancelled)
            message = cleanDisabledReason
            return
        }

        guard cleaningStage.send(.cleanStarted) else { return }
        restoredNoticeTask?.cancel()
        restoredNotice = nil
        isWorking = true
        defer { isWorking = false }
        let plan = await service.plan(categories: categories, provider: provider)
        guard !plan.items.isEmpty else {
            cleaningStage.send(.failed)
            message = plan.rejected.first?.reason.explanation ?? L10n.string("cleaning.error.nothingToClean")
            return
        }
        preview = nil
        message = nil
        realStagingFraction = 0
        cleaningProgress = CleaningProgress(stage: .freeing, fraction: 0, totalBytes: plan.totalBytes)
        cleaningStage.send(.progressStarted)
        let display = Task { await self.followStagingProgress(totalBytes: plan.totalBytes) }
        do {
            let receipt = try await service.stage(plan: plan)
            realStagingFraction = 1
            await display.value
            activeReceipt = receipt
            // "Done" counts only what really left the cache; skipped (locked, vanished) items are not freed.
            cleaningProgress = CleaningProgress(stage: .done, fraction: 1, totalBytes: receipt.totalBytes)
            message = Self.skippedText(receipt.skipped)
            // The undo window starts when the user sees "done", not while the bar was still filling.
            try await service.scheduleCommit(of: receipt, after: undoWindow)
            cleaningStage.send(.staged)
            startUndoCountdown(for: receipt)
            isWorking = false
            await rescan()
        } catch {
            display.cancel()
            let wasCancelled = (error as? DeletionError) == .cancelled
            cleaningProgress = nil
            message = wasCancelled ? L10n.string("cleaning.cancelled") : message(for: error)
            cleaningStage.send(wasCancelled ? .cancelled : .failed)
            isWorking = false
            await rescan()
        }
    }

    /// Steps the displayed fill toward the real staging progress (see `ProgressSmoother`) until it is full.
    /// The fill is published about 20 times a second (4 with Reduce Motion), so the freed amount next to
    /// it does not flicker; the last value (1) is always published.
    private func followStagingProgress(totalBytes: Int64) async {
        var smoother = ProgressSmoother(
            minimumDuration: ProgressSmoother.minimumDuration(base: progressMinimumDuration, totalBytes: totalBytes)
        )
        var lastPublish = -TimeInterval.infinity
        while !Task.isCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            let shown = smoother.step(target: realStagingFraction, now: now)
            let interval: TimeInterval = prefersReducedMotion ? 0.25 : 0.05
            if smoother.isComplete || now - lastPublish >= interval - 0.005 {
                lastPublish = now
                if cleaningProgress?.fraction != shown { cleaningProgress?.fraction = shown }
            }
            if smoother.isComplete { return }
            try? await Task.sleep(for: .milliseconds(prefersReducedMotion ? 50 : 25))
        }
    }

    private func listenToProgress() {
        let updates = service.progressUpdates
        progressListener = Task { [weak self] in
            for await event in updates { self?.handle(event) }
        }
    }

    private func handle(_ event: DeletionProgress) {
        switch event.phase {
        case .staging, .staged:
            realStagingFraction = max(realStagingFraction, event.fraction)
        case .committing:
            commitFraction = event.fraction
        case .committed:
            commitFraction = nil
            Task {
                await refreshEnvironmentInBackground()
                showFreedNotice(bytes: event.completedBytes)
            }
        case .failed:
            if commitFraction != nil {
                commitFraction = nil
                message = L10n.string("cleaning.error.purgeIncomplete")
                // Whatever did go is still real freed space.
                if event.completedBytes > 0 {
                    Task {
                        await refreshEnvironmentInBackground()
                        showFreedNotice(bytes: event.completedBytes)
                    }
                }
            }
        case .restored, .cancelled:
            break
        }
    }

    /// Restores everything from the active receipt while the undo window is open.
    public func undo() async {
        if activeReceipt == nil, cleaningProgress?.stage == .freeing {
            // Still moving: stop it; `confirmClean` puts everything back and shows "cancelled".
            await service.cancelStaging()
            return
        }
        guard let receipt = activeReceipt, canUndo, cleaningStage.send(.undoPressed) else { return }
        isUndoing = true
        do {
            try await service.undo(receipt)
            // Files are back; let the banner's strip rewind before the card returns.
            try? await Task.sleep(for: undoRewindDuration)
            endUndoWindow()
            cleaningProgress = nil
            message = nil
            isUndoing = false
            undoExpiredWhileUndoing = false
            cleaningStage.send(.restored)
            showRestoredNotice(bytes: receipt.totalBytes)
            await rescan()
        } catch {
            isUndoing = false
            message = message(for: error)
            cleaningStage.send(.undoFailed)
            if undoExpiredWhileUndoing {
                undoExpiredWhileUndoing = false
                await undoWindowDidExpire()
            }
        }
    }

    // MARK: - Private

    /// Shown together with the recounted free space, then hidden again.
    private func showFreedNotice(bytes: Int64) {
        guard bytes > 0 else { return }
        freedNoticeTask?.cancel()
        freedNotice = FreedNotice(bytes: bytes)
        let duration = freedNoticeDuration
        freedNoticeTask = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.freedNotice = nil
        }
    }

    private func startUndoCountdown(for receipt: DeletionReceipt) {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: undoWindow)
        let tick = tickInterval
        undoDeadline = deadline
        undoBanner = UndoBanner(freedBytes: receipt.totalBytes, secondsRemaining: Self.wholeSeconds(undoWindow))
        undoTask = Task { [weak self] in
            while true {
                let remaining = clock.now.duration(to: deadline)
                guard remaining > .zero else { break }
                do { try await Task.sleep(for: min(tick, remaining)) } catch { return }
                self?.undoBanner?.secondsRemaining = Self.wholeSeconds(max(.zero, clock.now.duration(to: deadline)))
            }
            await self?.undoWindowDidExpire()
        }
    }

    private func undoWindowDidExpire() async {
        // An undo that is already running finishes first; if it fails, the window is closed afterwards.
        guard !isUndoing else {
            undoExpiredWhileUndoing = true
            return
        }
        undoTask = nil
        undoDeadline = nil
        cleaningStage.send(.windowExpired)
        undoBanner = nil
        activeReceipt = nil
        cleaningProgress = nil
        await rescan()
    }

    private func showRestoredNotice(bytes: Int64) {
        restoredNoticeTask?.cancel()
        restoredNotice = RestoredNotice(bytes: bytes)
        let duration = restoredNoticeDuration
        restoredNoticeTask = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.restoredNotice = nil
            self?.cleaningStage.send(.restoredNoticeEnded)
        }
    }

    private func endUndoWindow() {
        undoTask?.cancel()
        undoTask = nil
        undoDeadline = nil
        undoBanner = nil
        activeReceipt = nil
    }

    private func message(for error: Error) -> String {
        switch error as? DeletionError {
        case .appRunning?:
            return L10n.string("cleaning.error.closeToUndo \(provider.displayName)")
        case .planRejected(_, let reason)?:
            return reason.explanation
        case .restoreConflict?:
            return L10n.string("cleaning.error.restoreConflict")
        case .nothingStaged?:
            return L10n.string("cleaning.error.nothingStaged")
        default:
            return L10n.string("cleaning.error.generic \(error.localizedDescription)")
        }
    }

    static func state(for error: Error) -> ScreenState {
        if case CapCutScannerError.cacheDirectoryNotFound = error { return .notFound }
        if case AdobeProviderError.cacheDirectoryNotFound = error { return .notFound }
        if FileAccessError.isPermissionDenied(error as NSError) { return .noAccess }
        return .failed(error.localizedDescription)
    }

    /// "Пропущено 2 (заняты или недоступны)" when a clean left some items in place; `nil` otherwise.
    static func skippedText(_ skipped: [SkippedItem]) -> String? {
        guard !skipped.isEmpty else { return nil }
        let bytes = skipped.reduce(0) { $0 + $1.allocatedBytes }
        return L10n.string("cleaning.skipped \(skipped.count) \(SizeFormatter.string(fromBytes: bytes))")
    }

    /// Whole seconds, rounded up: 4.2 s → 5.
    static func wholeSeconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }
}

extension Duration {
    /// Whole and fractional seconds as a `TimeInterval`.
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
