import SwiftUI
import AppCore

@main
struct AppMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The menu bar icon is an `NSStatusItem` owned by `AppDelegate`; its left click opens the notch panel.
        Settings { EmptyView() }
    }
}

/// Owns the `CleaningCoordinator`; the menu bar and the notch panel share its active `CleaningViewModel`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings()
    lazy var coordinator = CleaningCoordinator.standard(
        capCutUserDataURL: AppEnvironment.capCutUserDataOverride,
        // Adobe is read from the real home folder; a debug run on a CapCut test copy stays isolated from it.
        adobeHomeURL: AppEnvironment.capCutUserDataOverride == nil ? CacheRootAllowlist.accountHomeDirectory : nil,
        undoWindow: AppEnvironment.debugUndoWindow,
        // Custom cache folders and exclusions; not applied on a CapCut test copy, which must stay isolated.
        customPaths: AppEnvironment.capCutUserDataOverride == nil ? CustomPathsConfig.load() : CustomPathsConfig(),
        // The saved "Подтверждать двумя кликами" setting applies from creation, not only once the notch is set up.
        confirmsGestureWithTwoClicks: settings.confirmWithTwoClicks
    )
    var model: CleaningViewModel { coordinator.activeModel }
    let welcome = WelcomeModel(store: UserDefaults.standard)
    let launchAtLogin = LaunchAtLoginModel(controller: SMAppServiceLoginItem())
    lazy var windows = WindowPresenter(welcome: welcome, settings: settings, access: CapCutAccessModel(), launchAtLogin: launchAtLogin)
    /// Shared by the menu bar and the notch panel, so the 80 ms throttle covers both.
    lazy var haptics: any HapticsProviding = ThrottledHaptics(
        performer: Self.hapticsPerformer, isEnabled: { [settings] in settings.hapticsEnabled }
    )

    private static var hapticsPerformer: any HapticsProviding {
        #if DEBUG
        if DebugGestureSim.isEnabled || DebugStress.isEnabled { return HapticsLog(name: "panel", base: SystemHaptics()) }
        #endif
        return SystemHaptics()
    }
    private var notch: NotchController?
    private var statusItem: StatusItemController?
    private var watchers: [CacheWatchController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything is created or scanned: a second copy asks the first one to show itself and quits.
        guard SingleInstance.claim() else { return }
        #if DEBUG
        if let directory = DebugSnapshot.outputDirectory {
            Task { await DebugSnapshot.run(in: directory, settings: settings) }
            return
        }
        if let url = DebugMenuBarPreview.outputURL {
            DebugMenuBarPreview.run(writingTo: url)
            return
        }
        if let directory = DebugStateGallery.outputDirectory {
            Task { await DebugStateGallery.run(in: directory, settings: settings) }
            return
        }
        #endif
        startWatchingCaches()
        let notch = NotchController(coordinator: coordinator, settings: settings, haptics: haptics)
        notch.start()
        self.notch = notch
        statusItem = StatusItemController(
            coordinator: coordinator, windows: windows,
            diagnostics: { [unowned self] in DiagnosticsActions(model: model, settings: settings) }
        ) { [weak notch] in
            notch?.togglePinnedFromStatusItem()
        }
        windows.showWelcomeIfFirstLaunch()
        SingleInstance.onShowRequest = { [weak self] in self?.notch?.showPinned() }
        #if DEBUG
        if DebugStress.isEnabled {
            Task { await DebugStress.run(controller: notch, model: model) }
        } else if DebugGestureSim.isEnabled {
            Task { await DebugGestureSim.run(controller: notch, model: model) }
        }
        #endif
    }
}

extension AppDelegate {
    /// Opening the app again (double click on the running one) shows the panel, like the menu bar icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        notch?.showPinned()
        return false
    }
}

extension AppDelegate {
    /// Live size updates: one FSEvents watcher per provider, applied quietly while a panel is open.
    fileprivate func startWatchingCaches() {
        watchers = coordinator.models.map { model in
            let watcher = CacheWatchController(model: model)
            model.panelVisibilityChanged = { [weak watcher] visible in watcher?.setPanelVisible(visible) }
            watcher.start()
            return watcher
        }
    }
}

enum AppEnvironment {
    /// Visible name from Info.plist, which takes it from `APP_DISPLAY_NAME` in project.yml.
    static var displayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName
    }

    /// Address for bug reports (`FEEDBACK_URL` in project.yml via Info.plist); empty when not configured.
    static var feedbackURL: String {
        Bundle.main.object(forInfoDictionaryKey: "FeedbackURL") as? String ?? ""
    }

    /// Debug builds only: `APP_CAPCUT_USER_DATA=/path/to/User Data` points the app at a test copy of the data.
    static var capCutUserDataOverride: URL? {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["APP_CAPCUT_USER_DATA"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
        #else
        return nil
        #endif
    }

    /// Debug stress runs on the sandbox shorten the 5 s undo window (`APP_DEBUG_UNDO_WINDOW_MS`); Release and
    /// normal runs always use 5 s.
    static var debugUndoWindow: Duration {
        #if DEBUG
        if capCutUserDataOverride != nil,
           let text = ProcessInfo.processInfo.environment["APP_DEBUG_UNDO_WINDOW_MS"], let ms = Int(text), ms >= 300 {
            return .milliseconds(ms)
        }
        #endif
        return .seconds(5)
    }

    /// Debug builds run from `dev-sandbox.sh` only: `APP_DEBUG_PANEL_SIZE=360x300` replaces the panel's maximum
    /// size. Release never reads it.
    static var panelSizeOverride: CGSize? {
        #if DEBUG
        guard capCutUserDataOverride != nil else { return nil }
        return PanelSizeOverride.parse(ProcessInfo.processInfo.environment["APP_DEBUG_PANEL_SIZE"])
        #else
        return nil
        #endif
    }

    /// Modes that must not hand over to a running copy: the sandbox and the (self-quitting) state gallery.
    static var isSingleInstanceExempt: Bool {
        #if DEBUG
        // Read the variable directly: `DebugStateGallery` is main-actor isolated and cannot be used inside `||`'s autoclosure.
        let galleryDirectory = ProcessInfo.processInfo.environment["APP_DEBUG_STATE_GALLERY_DIR"] ?? ""
        return capCutUserDataOverride != nil || !galleryDirectory.isEmpty
        #else
        return false
        #endif
    }

    /// Running on a test copy instead of the real data (Debug builds with the override only).
    static var isSandbox: Bool { capCutUserDataOverride != nil }
}

/// One copy of the app per bundle ID, whatever its path (build/, /Applications, a Debug build).
@MainActor
enum SingleInstance {
    /// Posted by a second copy; carries no data.
    static let showRequest = Notification.Name("\(Bundle.main.bundleIdentifier ?? "app").showPanelRequest")
    static var onShowRequest: (() -> Void)?
    private static var observer: NSObjectProtocol?

    /// `true`: this copy goes on (and listens for requests). `false`: an older copy runs, it was asked to show
    /// its panel, and this one is quitting.
    static func claim() -> Bool {
        let center = DistributedNotificationCenter.default()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let running = Bundle.main.bundleIdentifier.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? []
        let own = running.first { $0.processIdentifier == ownPID }
        let decision = SingleInstancePolicy.decide(
            running: running.map { RunningInstance(pid: $0.processIdentifier, launchDate: $0.launchDate) },
            ownPID: ownPID, ownLaunchDate: own?.launchDate, isExempt: AppEnvironment.isSingleInstanceExempt
        )
        if decision == .yieldToExisting {
            center.postNotificationName(showRequest, object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return false
        }
        observer = center.addObserver(forName: showRequest, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onShowRequest?() }
        }
        return true
    }
}
