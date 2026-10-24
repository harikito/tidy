import AppKit
import Foundation

/// Keeps one `CleaningViewModel` up to date with its cache folder: watcher events are debounced by
/// `RefreshScheduler` and applied through the quiet `refresh(reason:)`.
///
/// It only reads. Events that arrive while a cleaning is staging or in its undo window are our own and are
/// dropped (the cleaning ends with its own scan). Panel visibility, the owning app starting or quitting and
/// volume unmounts are reported by the UI layer or observed from `NSWorkspace`.
@MainActor
public final class CacheWatchController {
    private let model: CleaningViewModel
    private let watcher: any CacheWatching
    private let runningChecker: any RunningAppChecking
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let slowdown: @Sendable () -> Double
    private let observesWorkspace: Bool

    private var scheduler: RefreshScheduler
    private var panelVisible = false
    private var watchTask: Task<Void, Never>?
    private var fireTask: Task<Void, Never>?
    private var workspaceTokens: [any NSObjectProtocol] = []

    public init(
        model: CleaningViewModel,
        watcher: any CacheWatching = FSEventsCacheWatcher(),
        runningChecker: any RunningAppChecking = WorkspaceRunningAppChecker(),
        policy: RefreshScheduler.Policy = .init(),
        observesWorkspace: Bool = true,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            try? await Task.sleep(for: .seconds(max(seconds, 0)))
        },
        slowdown: @escaping @Sendable () -> Double = CacheWatchController.systemSlowdown
    ) {
        self.model = model
        self.watcher = watcher
        self.runningChecker = runningChecker
        self.observesWorkspace = observesWorkspace
        self.now = now
        self.sleep = sleep
        self.slowdown = slowdown
        scheduler = RefreshScheduler(policy: policy)
    }

    /// Low Power Mode or serious thermal pressure: refresh four times less often.
    public static let systemSlowdown: @Sendable () -> Double = {
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled { return 4 }
        switch info.thermalState {
        case .serious, .critical: return 4
        default: return 1
        }
    }

    public func start() {
        guard watchTask == nil else { return }
        let root = model.provider.location.rootURL
        let stream = watcher.events(watching: root)
        watchTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                self.receive(event, root: root)
            }
        }
        if observesWorkspace { observeWorkspace() }
    }

    public func stop() {
        watchTask?.cancel()
        watchTask = nil
        fireTask?.cancel()
        fireTask = nil
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach(center.removeObserver)
        workspaceTokens = []
    }

    /// The panel opened or closed. While closed, changes pile up as dirty flags; opening applies them.
    public func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        reschedule()
    }

    /// The owning app started or quit, or a volume went away.
    public func appStateChanged(unmounted: Bool = false) {
        if unmounted { scheduler.record(.init(needsFullRescan: true), at: now()) }
        Task { await model.refresh(reason: unmounted ? .fileSystemChange : .appStateChange) }
        reschedule()
    }

    func receive(_ event: WatchEvent, root: URL) {
        guard !model.isBusy else { return }
        scheduler.record(CacheEventMapper.impact(of: event, root: root), at: now())
        reschedule()
    }

    private func reschedule() {
        fireTask?.cancel()
        fireTask = nil
        let editorRunning = runningChecker.isAnyRunning(for: model.provider.location)
        guard let due = scheduler.nextFireDate(
            editorRunning: editorRunning, panelVisible: panelVisible, slowdown: slowdown()
        )
        else { return }
        let delay = due.timeIntervalSince(now())
        let sleep = sleep
        fireTask = Task { [weak self] in
            await sleep(delay)
            guard !Task.isCancelled else { return }
            await self?.fire()
        }
    }

    private func fire() async {
        guard scheduler.take(at: now()) != nil else { return }
        guard !model.isBusy else { return }
        await model.refresh(reason: .fileSystemChange)
        reschedule()
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let bundleIDs = model.provider.location.allBundleIDs
        let appEvent: @Sendable (Notification) -> Void = { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard bundleIDs.contains(where: { WorkspaceRunningAppChecker.matches(pattern: $0, bundleID: app?.bundleIdentifier) })
            else { return }
            Task { @MainActor in self?.appStateChanged() }
        }
        workspaceTokens = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil, using: appEvent),
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil, using: appEvent),
            center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.appStateChanged(unmounted: true) }
            },
        ]
    }
}
