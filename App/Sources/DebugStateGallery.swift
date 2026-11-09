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
        case empty = "02-empty"
        case ready = "03-ready"
        case readyList = "04-ready-list"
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
        case notFound = "15-editor-not-found"
        case noAccess = "16-no-access"
        case failed = "17-error"

        func apply(to state: NotchState, model: CleaningViewModel) {
            let total = model.selectedBytes
            switch self {
            case .measuring: state.screenOverride = .loading
            case .empty: state.screenOverride = .empty
            case .ready: break
            case .readyList: state.isDetailsExpanded = true
            case .holding: state.holdRingOverride = 0.6
            case .confirming:
                state.confirmWithTwoClicks = true
                model.requestClean()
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
                state.screenOverride = .empty
                state.freedNoticeOverride = FreedNotice(bytes: total)
            case .notFound: state.screenOverride = .notFound
            case .noAccess: state.screenOverride = .noAccess
            case .failed: state.screenOverride = .failed("Папка кеша недоступна для чтения")
            }
        }

        static func reset(_ state: NotchState, model: CleaningViewModel) {
            model.cancelClean()
            state.gestures?.card.debugShow(offsetFraction: 0, beyond: false)
            state.confirmWithTwoClicks = false
            state.isDetailsExpanded = false
            state.holdRingOverride = nil
            state.screenOverride = nil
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

        let model = GalleryFixture.model(userData: userData)
        await model.panelDidAppear()
        let state = GalleryFixture.openState(for: model)
        let host = PanelHostingView(rootView: NotchRootView(state: state, model: model).background(backdrop))
        hold(host)
        for panel in Panel.allCases {
            panel.apply(to: state, model: model)
            await capture(host, state: state, name: "notch-\(panel.rawValue)", in: directory)
            Panel.reset(state, model: model)
        }

        // The editor is running: the clean is refused and the panel says why.
        let running = GalleryFixture.model(userData: userData, isRunning: true)
        await running.panelDidAppear()
        let runningState = GalleryFixture.openState(for: running)
        let runningHost = PanelHostingView(rootView: NotchRootView(state: runningState, model: running).background(backdrop))
        hold(runningHost)
        await capture(runningHost, state: runningState, name: "notch-18-editor-running", in: directory)

        // Several editors: CapCut plus an Adobe cache from a synthetic home folder in the temporary folder.
        let editors = GalleryFixture.coordinator(capCutUserData: userData)
        await editors.prepareAll()
        let editorsState = GalleryFixture.openState(for: editors.activeModel)
        let editorsHost = PanelHostingView(
            rootView: NotchRootView(state: editorsState, model: editors.activeModel, coordinator: editors).background(backdrop)
        )
        hold(editorsHost)
        await capture(editorsHost, state: editorsState, name: "notch-19-editors", in: directory)

        // The first editor is not installed: its row is grey and says nothing.
        let missing = GalleryFixture.coordinator(capCutUserData: GalleryFixture.missingUserData)
        await missing.prepareAll()
        let missingState = GalleryFixture.openState(for: missing.activeModel)
        let missingHost = PanelHostingView(
            rootView: NotchRootView(state: missingState, model: missing.activeModel, coordinator: missing).background(backdrop)
        )
        hold(missingHost)
        await capture(missingHost, state: missingState, name: "notch-20-editors-one-missing", in: directory)

        await capturePopover(editors: editors, model: model, settings: settings, in: directory)
        print("gallery: done, \(directory.path)")
        NSApplication.shared.terminate(nil)
    }

    /// The popover in the light and the dark menu bar, and the menu bar icon in both.
    private static func capturePopover(
        editors: CleaningCoordinator, model: CleaningViewModel, settings: AppSettings, in directory: URL
    ) async {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            let look = NSAppearance(named: appearance)
            let single = fixedHost(
                EditorPanel(model: model, settings: settings, haptics: SystemHaptics())
                    .background(Color(nsColor: .windowBackgroundColor)),
                appearance: look
            )
            await capture(single, name: "menu-one-editor-\(suffix)", in: directory)

            let several = fixedHost(
                MenuBarPanel(
                    coordinator: editors, settings: settings, haptics: SystemHaptics(), windows: nil, launchAtLogin: nil
                )
                .background(Color(nsColor: .windowBackgroundColor)),
                appearance: look
            )
            await capture(several, name: "menu-editors-\(suffix)", in: directory)

            let icon = fixedHost(MenuBarIconSample(totalBytes: model.cleanableBytes), appearance: look)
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
    static func openState(for model: CleaningViewModel) -> NotchState {
        let state = NotchState()
        state.gestures = NotchGestures(
            model: model, haptics: HapticsLog(name: "gallery"),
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
    @State private var model = GalleryFixture.model()
    @State private var state: NotchState?

    var body: some View {
        ZStack(alignment: .top) {
            DebugStateGallery.backdrop
            if let state { NotchRootView(state: state, model: model) }
        }
        .frame(width: DebugStateGallery.canvasWidth, height: NotchGeometry.defaultExpandedSize.height)
        .task {
            await model.panelDidAppear()
            let open = GalleryFixture.openState(for: model)
            panel.apply(to: open, model: model)
            state = open
        }
    }
}

#Preview("Считаем кеш") { PanelPreview(panel: .measuring) }
#Preview("Пусто") { PanelPreview(panel: .empty) }
#Preview("Есть что чистить") { PanelPreview(panel: .ready) }
#Preview("Список «Что удалится»") { PanelPreview(panel: .readyList) }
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
#Preview("Редактор не найден") { PanelPreview(panel: .notFound) }
#Preview("Нет доступа") { PanelPreview(panel: .noAccess) }
#Preview("Ошибка") { PanelPreview(panel: .failed) }
#endif
