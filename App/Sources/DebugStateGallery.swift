#if DEBUG
import AppKit
import SwiftUI
import AppCore

/// Debug-only: draws every state of the notch panel and of the popover off screen, writes one small PNG per
/// state and quits. Nothing is cleaned and nothing is deleted: states are drawn through `NotchState`'s debug
/// overrides, and the editor is always reported as not running.
///
/// `APP_DEBUG_STATE_GALLERY_DIR=<dir> Scripts/dev-sandbox.sh run` — the amounts then come from the sandbox
/// copy. Started any other way it uses a small synthetic cache it writes into the temporary folder, never
/// the real data. The same states are available as SwiftUI previews at the bottom of this file.
@MainActor
enum DebugStateGallery {
    static var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["APP_DEBUG_STATE_GALLERY_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Geometry of a 16" MacBook Pro (185×32 pt cutout).
    static let macBook = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 90, width: 1728, height: 994),
        safeAreaTop: 32, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5
    )
    static let canvasWidth: CGFloat = 440
    static let canvasMargin: CGFloat = 20
    /// Stands in for the desktop behind the panel, so the black shape and its corners are visible.
    static let backdrop = Color(white: 0.56)

    /// One state of the notch panel. The raw value is the file name.
    @MainActor
    enum Panel: String, CaseIterable {
        case measuring = "01-measuring"
        case allClean = "02-all-clean"
        case ready = "03-ready"
        case unchecked = "04-nothing-checked"
        case holding = "05-hold-to-clean"
        case confirming = "06-confirm-two-clicks"
        case swiping = "07-swipe-to-clean"
        case cleaningStart = "08-cleaning-0"
        case cleaningHalf = "09-cleaning-45"
        case cleaningEnd = "10-cleaning-100"
        case doneUndo = "11-done-can-undo"
        case undoLastSecond = "12-undo-last-second"
        case undoReduceMotion = "13-undo-reduce-motion"
        case doneFreed = "14-done-freed"

        func apply(to state: NotchState, coordinator: CleaningCoordinator) {
            let total = coordinator.checkedBytes
            switch self {
            case .measuring: state.contentOverride = .measuring
            case .allClean: state.contentOverride = .allClean
            case .ready: break
            case .unchecked:
                for row in coordinator.shownEditorRows { coordinator.toggleChecked(providerID: row.id) }
            case .holding: state.holdRingOverride = 0.6
            case .confirming:
                state.confirmWithTwoClicks = true
                coordinator.requestCleanAll()
            case .swiping: state.gestures?.card.debugShow(offsetFraction: 0.45, beyond: true)
            case .cleaningStart: state.stageOverride = .committing
            case .cleaningHalf, .cleaningEnd:
                state.stageOverride = .progress
                state.progressOverride = CleaningProgress(
                    stage: .freeing, fraction: self == .cleaningHalf ? 0.45 : 1, totalBytes: total
                )
            case .doneUndo, .undoLastSecond, .undoReduceMotion:
                state.stageOverride = .success
                state.freedBytesOverride = total
                state.remainingOverride = self == .undoLastSecond ? 0.8 : 4.2
                state.reduceMotionOverride = self == .undoReduceMotion ? true : nil
            case .doneFreed:
                state.contentOverride = .allClean
                state.freedNoticeOverride = FreedNotice(bytes: total)
            }
        }

        static func reset(_ state: NotchState, coordinator: CleaningCoordinator) {
            if coordinator.isConfirmingClean { coordinator.cancelCleanAll() }
            for id in coordinator.uncheckedEditorIDs { coordinator.toggleChecked(providerID: id) }
            state.gestures?.card.debugShow(offsetFraction: 0, beyond: false)
            state.confirmWithTwoClicks = false
            state.holdRingOverride = nil
            state.contentOverride = nil
            state.stageOverride = nil
            state.progressOverride = nil
            state.remainingOverride = nil
            state.freedBytesOverride = nil
            state.reduceMotionOverride = nil
            state.freedNoticeOverride = nil
        }
    }

    static func run(in directory: URL, settings: AppSettings) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let userData = AppEnvironment.capCutUserDataOverride ?? GalleryFixture.capCutUserData()
        print("gallery: CapCut data at \(userData.path)")

        let single = GalleryFixture.single(GalleryFixture.model(userData: userData))
        let state = await open(single)
        let host = notchHost(state: state, coordinator: single)
        for panel in Panel.allCases {
            panel.apply(to: state, coordinator: single)
            await capture(host, state: state, name: "notch-\(panel.rawValue)", in: directory)
            Panel.reset(state, coordinator: single)
        }

        // Rows that ask for attention (no access to a folder, a read error); four rows in all.
        let attention = GalleryFixture.attentionCoordinator(capCutUserData: userData)
        await capture(attention, name: "notch-15-no-access-and-error", in: directory)

        // The editor is running: the clean is refused and the panel says why.
        let running = GalleryFixture.single(GalleryFixture.model(userData: userData, isRunning: true))
        await capture(running, name: "notch-18-editor-running", in: directory)

        // Several editors: CapCut plus an Adobe cache from a synthetic home folder in the temporary folder.
        let editors = GalleryFixture.coordinator(capCutUserData: userData)
        await capture(editors, name: "notch-19-editors", in: directory)

        // The first editor is not installed and the After Effects cache is empty: neither has a row.
        let missing = GalleryFixture.coordinator(capCutUserData: GalleryFixture.missingUserData)
        await capture(missing, name: "notch-20-editors-one-missing", in: directory)

        let empty = GalleryFixture.single(GalleryFixture.model(userData: GalleryFixture.missingUserData))
        for editor in empty.models { await editor.panelDidAppear() }
        await capturePopover(editors: editors, single: single, empty: empty, settings: settings, in: directory)
        print("gallery: done, \(directory.path)")
        NSApplication.shared.terminate(nil)
    }

    private static func open(_ coordinator: CleaningCoordinator) async -> NotchState {
        for editor in coordinator.models { await editor.panelDidAppear() }
        return GalleryFixture.openState(for: coordinator)
    }

    private static func notchHost(state: NotchState, coordinator: CleaningCoordinator) -> NSView {
        let host = PanelHostingView(
            rootView: NotchRootView(state: state, model: coordinator.activeModel, coordinator: coordinator).background(backdrop)
        )
        hold(host)
        return host
    }

    /// The open panel of `coordinator` as it is, no overrides.
    private static func capture(_ coordinator: CleaningCoordinator, name: String, in directory: URL) async {
        let state = await open(coordinator)
        await capture(notchHost(state: state, coordinator: coordinator), state: state, name: name, in: directory)
    }

    /// The popover in the light and the dark menu bar, and the menu bar icon in both.
    private static func capturePopover(
        editors: CleaningCoordinator, single: CleaningCoordinator, empty: CleaningCoordinator, settings: AppSettings,
        in directory: URL
    ) async {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            let look = NSAppearance(named: appearance)
            for (coordinator, name) in [(single, "menu-one-editor"), (editors, "menu-editors"), (empty, "menu-all-clean")] {
                let host = fixedHost(
                    MenuBarPanel(
                        coordinator: coordinator, settings: settings, haptics: SystemHaptics(), windows: nil, launchAtLogin: nil
                    )
                    .background(Color(nsColor: .windowBackgroundColor)),
                    appearance: look
                )
                await capture(host, name: "\(name)-\(suffix)", in: directory)
            }

            let icon = fixedHost(MenuBarIconSample(totalBytes: single.totalCleanableBytes), appearance: look)
            await capture(icon, name: "menu-icon-\(suffix)", in: directory)
        }
    }

    /// A host that keeps the size its content asked for once. A hosting view that keeps resizing itself
    /// inside a window can end in a layout loop, which AppKit turns into a crash.
    private static func fixedHost(_ content: some View, appearance: NSAppearance?) -> NSView {
        let measuring = NSHostingView(rootView: content)
        measuring.appearance = appearance
        let size = measuring.fittingSize
        let host = PanelHostingView(rootView: content)
        host.appearance = appearance
        host.frame = NSRect(origin: .zero, size: size)
        hold(host)
        host.frame = NSRect(origin: .zero, size: size)
        return host
    }

    private static var windows: [NSWindow] = []

    private static func hold(_ view: NSView) {
        let size = CGSize(width: canvasWidth, height: NotchGeometry.defaultExpandedSize.height + canvasMargin)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        // Inside a plain container, as in the real notch window, so SwiftUI never drives the window's size.
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.addSubview(view)
        window.contentView = container
        windows.append(window)
    }

    /// Lets the layout settle, crops the canvas to the open panel (or to the view's own size) and writes the PNG.
    private static func capture(_ view: NSView, state: NotchState? = nil, name: String, in directory: URL) async {
        let fixedSize = view.frame.size
        if state != nil {
            view.frame = NSRect(x: 0, y: 0, width: canvasWidth, height: NotchGeometry.defaultExpandedSize.height + canvasMargin)
        }
        view.layoutSubtreeIfNeeded()
        // Measured content heights arrive asynchronously, and stage transitions take a moment.
        try? await Task.sleep(for: .milliseconds(700))
        if let state {
            view.frame = NSRect(x: 0, y: 0, width: canvasWidth, height: (state.expandedHeight + canvasMargin).rounded(.up))
        } else {
            view.frame = NSRect(origin: .zero, size: fixedSize)
        }
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let url = directory.appendingPathComponent("\(name).png")
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        print("gallery: \(name) \(Int(view.bounds.width))×\(Int(view.bounds.height))")
    }
}

/// The menu bar icon with its title, on a strip the height of a menu bar.
private struct MenuBarIconSample: View {
    let totalBytes: Int64

    var body: some View {
        HStack(spacing: 0) {
            Image(nsImage: StatusItemController.islandIcon(accessibilityDescription: "")).renderingMode(.template)
            Text(StatusItemController.title(totalBytes: totalBytes, isSandbox: false))
                .font(.system(size: NSFont.menuBarFont(ofSize: 0).pointSize).monospacedDigit())
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Models and data for the gallery and the previews. Files are only ever written inside
/// `<temporary folder>/app-state-gallery`, and nothing is removed.
@MainActor
enum GalleryFixture {
    private struct FixedRunning: RunningAppChecking {
        let value: Bool
        func isRunning(bundleID: String) -> Bool { value }
    }

    private static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("app-state-gallery", isDirectory: true)
    }

    /// A CapCut data folder that does not exist.
    static var missingUserData: URL { root.appendingPathComponent("missing/User Data", isDirectory: true) }

    /// A synthetic CapCut "User Data" with a few megabytes in cache folders CapCut lets us clean.
    static func capCutUserData() -> URL {
        let userData = root.appendingPathComponent("capcut/User Data", isDirectory: true)
        let cache = userData.appendingPathComponent("Cache", isDirectory: true)
        for (name, megabytes) in [("prerender", 9), ("segmentPrerenderCache", 6), ("frameThumbnail", 3), ("audioWave", 1)] {
            write(megabytes: megabytes, into: cache.appendingPathComponent(name, isDirectory: true))
        }
        return userData
    }

    /// A synthetic home folder with an Adobe Media Cache and an empty After Effects disk cache.
    static func adobeHome() -> URL {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let common = home.appendingPathComponent("Library/Application Support/Adobe/Common", isDirectory: true)
        write(megabytes: 5, into: common.appendingPathComponent("Media Cache Files", isDirectory: true))
        let manager = FileManager.default
        try? manager.createDirectory(at: common.appendingPathComponent("Media Cache", isDirectory: true), withIntermediateDirectories: true)
        try? manager.createDirectory(
            at: home.appendingPathComponent("Library/Caches/Adobe/After Effects/25.0", isDirectory: true),
            withIntermediateDirectories: true
        )
        return home
    }

    private static func write(megabytes: Int, into folder: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("gallery-sample.bin")
        guard !manager.fileExists(atPath: file.path) else { return }
        try? Data(count: megabytes * 1_000_000).write(to: file)
    }

    static func model(userData: URL? = nil, isRunning: Bool = false) -> CleaningViewModel {
        CleaningViewModel(
            provider: CapCutProvider(userDataURL: userData ?? capCutUserData()), service: CleaningService(),
            runningChecker: FixedRunning(value: isRunning), diskSpaceProvider: VolumeDiskSpaceProvider()
        )
    }

    /// A scan that always fails with `error`: a row that needs attention. Its folder is never created or read.
    private struct FailingProvider: CacheProvider {
        let id: String
        let displayName: String
        let location: CacheLocation
        let error: Error

        init(name: String, root: URL, error: Error) {
            id = name
            displayName = name
            location = CacheLocation(
                rootURL: root.appendingPathComponent("failing/\(name)", isDirectory: true), appBundleID: nil, displayName: name
            )
            self.error = error
        }

        func scan() async throws -> ProviderScan { throw error }
        func safety(ofCacheItemNamed name: String) -> CacheSafety { .unknown }
    }

    /// One editor, the way the app looks with only CapCut installed.
    static func single(_ model: CleaningViewModel) -> CleaningCoordinator {
        CleaningCoordinator(registry: ProviderRegistry(model.provider)) { _ in model }
    }

    /// CapCut plus two editors whose folders are locked and one whose cache cannot be read: four rows, the
    /// most the panel shows before the list scrolls.
    static func attentionCoordinator(capCutUserData: URL) -> CleaningCoordinator {
        let base = ProviderRegistry(CapCutProvider(userDataURL: capCutUserData))
        let registry = (try? base
            .adding(FailingProvider(name: "Premiere Pro", root: root, error: CocoaError(.fileReadNoPermission)))
            .adding(FailingProvider(name: "DaVinci Resolve", root: root, error: CocoaError(.fileReadCorruptFile)))
            .adding(FailingProvider(name: "Final Cut Pro", root: root, error: CocoaError(.fileReadNoPermission)))) ?? base
        return CleaningCoordinator(registry: registry) { provider in
            CleaningViewModel(
                provider: provider, service: CleaningService(), runningChecker: FixedRunning(value: false),
                diskSpaceProvider: VolumeDiskSpaceProvider()
            )
        }
    }

    static func coordinator(capCutUserData: URL) -> CleaningCoordinator {
        CleaningCoordinator(
            registry: ProviderRegistry.builtIn(capCutUserDataURL: capCutUserData, adobeHomeURL: adobeHome())
        ) { provider in
            CleaningViewModel(
                provider: provider, service: CleaningService(), runningChecker: FixedRunning(value: false),
                diskSpaceProvider: VolumeDiskSpaceProvider()
            )
        }
    }

    /// An open panel on the MacBook cutout, with gestures that keep their one-time hint apart from the real one.
    static func openState(for coordinator: CleaningCoordinator) -> NotchState {
        let state = NotchState()
        state.gestures = NotchGestures(
            model: coordinator.activeModel, coordinator: coordinator, haptics: HapticsLog(name: "gallery"),
            defaults: UserDefaults(suiteName: "debug-gesture-runs") ?? .standard
        )
        state.apply(NotchGeometry.layout(for: DebugStateGallery.macBook))
        state.isExpanded = true
        return state
    }
}

// MARK: - Previews: one per state

private struct PanelPreview: View {
    let panel: DebugStateGallery.Panel
    @State private var coordinator = GalleryFixture.single(GalleryFixture.model())
    @State private var state: NotchState?

    var body: some View {
        ZStack(alignment: .top) {
            DebugStateGallery.backdrop
            if let state { NotchRootView(state: state, model: coordinator.activeModel, coordinator: coordinator) }
        }
        .frame(width: DebugStateGallery.canvasWidth, height: NotchGeometry.defaultExpandedSize.height)
        .task {
            await coordinator.activeModel.panelDidAppear()
            let open = GalleryFixture.openState(for: coordinator)
            panel.apply(to: open, coordinator: coordinator)
            state = open
        }
    }
}

#Preview("Считаем кеш") { PanelPreview(panel: .measuring) }
#Preview("Всё чисто") { PanelPreview(panel: .allClean) }
#Preview("Есть что чистить") { PanelPreview(panel: .ready) }
#Preview("Ничего не отмечено") { PanelPreview(panel: .unchecked) }
#Preview("Удержание") { PanelPreview(panel: .holding) }
#Preview("Подтверждение двумя нажатиями") { PanelPreview(panel: .confirming) }
#Preview("Свайп") { PanelPreview(panel: .swiping) }
#Preview("Очистка 0 %") { PanelPreview(panel: .cleaningStart) }
#Preview("Очистка 45 %") { PanelPreview(panel: .cleaningHalf) }
#Preview("Очистка 100 %") { PanelPreview(panel: .cleaningEnd) }
#Preview("Готово, можно отменить") { PanelPreview(panel: .doneUndo) }
#Preview("Отмена, последняя секунда") { PanelPreview(panel: .undoLastSecond) }
#Preview("Отмена, Reduce Motion") { PanelPreview(panel: .undoReduceMotion) }
#Preview("Готово, освобождено") { PanelPreview(panel: .doneFreed) }
#endif
