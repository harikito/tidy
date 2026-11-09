#if DEBUG
import AppKit
import SwiftUI
import AppCore

/// Debug-only visual check: renders the real menu bar and notch views off screen and writes PNGs, then quits.
///
/// `APP_DEBUG_SNAPSHOT_DIR=<dir>` enables it. Cleaning steps (preview → confirm → clean → undo) run only when
/// `APP_CAPCUT_USER_DATA` points at a test copy; against the real data folder nothing is changed.
@MainActor
enum DebugSnapshot {
    static var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["APP_DEBUG_SNAPSHOT_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Geometry of this MacBook (16", 185×32 pt cutout) and of a 1440p external display without one.
    private static let macBook = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 90, width: 1728, height: 994),
        safeAreaTop: 32, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5
    )
    private static let external = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415),
        safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
    )

    static func run(in directory: URL, settings: AppSettings) async {
        let override = AppEnvironment.capCutUserDataOverride
        let model = CleaningViewModel.capCut(userDataURL: override)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let shooter = Shooter(directory: directory)

        let menuHost = NSHostingView(
            rootView: EditorPanel(model: model, settings: settings, haptics: SystemHaptics()).background(Color(nsColor: .windowBackgroundColor))
        )
        hold(menuHost, size: CGSize(width: 340, height: 700))
        await model.panelDidAppear()
        await shooter.capture(menuHost, name: "1-menu-bar")

        let state = NotchState()
        let gestures = NotchGestures(
            model: model, haptics: HapticsLog(name: "snapshot"), defaults: UserDefaults(suiteName: "debug-gesture-runs") ?? .standard
        )
        state.gestures = gestures
        let notchHost = PanelHostingView(rootView: NotchRootView(state: state, model: model).background(Color(white: 0.55)))
        hold(notchHost, size: CGSize(width: 440, height: 520))
        let canvas = CGSize(width: 440, height: 300)

        state.apply(NotchGeometry.layout(for: macBook))
        // Collapsed: nothing is drawn over the cutout; the virtual pill (no cutout) has no ring either.
        await shooter.capture(notchHost, name: "c1-collapsed-notch-mac", size: CGSize(width: 440, height: 80))
        state.apply(NotchGeometry.layout(for: external))
        await shooter.capture(notchHost, name: "c2-collapsed-virtual-pill", size: CGSize(width: 440, height: 80))
        state.apply(NotchGeometry.layout(for: macBook))

        // Opening animation frames, using the same spring and content delay as the live transition.
        let spring = NotchMotion.openSpring
        for ms in [0, 80, 160, 240, 320, 400] {
            let t = Double(ms) / 1000
            state.renderProgress = spring.value(target: 1.0, time: t)
            state.renderContentOpacity = min(1, max(0, (t - NotchMotion.contentInDelay) / 0.2))
            await shooter.capture(notchHost, name: String(format: "a-open-%03dms", ms), size: canvas)
        }
        state.renderProgress = nil
        state.renderContentOpacity = nil

        state.isExpanded = true
        await shooter.capture(notchHost, name: "n2-compact", size: canvas)

        // Swipe-to-clean: card dragged ~20 %, past the threshold, gone; then one row of the list.
        for (fraction, beyond, name) in [(0.2, false, "g1-swipe-20"), (0.52, true, "g2-swipe-beyond-threshold"), (1.1, true, "g3-swipe-gone")] {
            gestures.card.debugShow(offsetFraction: fraction, beyond: beyond)
            await shooter.capture(notchHost, name: name, size: canvas)
        }
        gestures.card.debugShow(offsetFraction: 0, beyond: false)
        if let row = model.selectedCategories.first {
            state.isDetailsExpanded = true
            await shooter.capture(notchHost, name: "g4-details-before-row-swipe", size: CGSize(width: 440, height: 400))
            gestures.row(for: row).debugShow(offsetFraction: 0.5, beyond: true)
            await shooter.capture(notchHost, name: "g5-row-swipe-\(row.name)", size: CGSize(width: 440, height: 400))
            gestures.row(for: row).debugShow(offsetFraction: 0, beyond: false)
            state.isDetailsExpanded = false
        }
        // Hold-to-confirm ring at 0, 50 and 100 %.
        for fill in [0.0, 0.5, 1.0] {
            state.holdRingOverride = fill
            await shooter.capture(notchHost, name: "h-hold-\(Int(fill * 100))", size: canvas)
        }
        state.holdRingOverride = nil
        gestures.debugShowHint(true)
        await shooter.capture(notchHost, name: "i-first-use-hint", size: canvas)
        gestures.debugShowHint(false)

        await captureStageChoreography(state: state, gestures: gestures, model: model, shooter: shooter, notchHost: notchHost, canvas: canvas)

        // After the final deletion: "+432 МБ" next to the free space (shown with tenths).
        state.freedNoticeOverride = FreedNotice(bytes: 432_000_000)
        await shooter.capture(notchHost, name: "b1-freed-432", size: canvas)
        state.freedNoticeOverride = nil
        let header = NSHostingView(rootView: DiskHeaderView(
            diskSpace: DiskSpace(availableBytes: 153_832_000_000, totalBytes: 494_000_000_000),
            freedNotice: FreedNotice(bytes: 432_000_000)
        ).padding(12).frame(width: 340).background(Color(nsColor: .windowBackgroundColor)))
        hold(header, size: CGSize(width: 340, height: 80))
        await shooter.capture(header, name: "b2-menu-bar-freed-432")

        let total = model.selectedBytes
        let progressCases: [(CleaningProgress, String)] = [
            (CleaningProgress(stage: .freeing, fraction: 0, totalBytes: total), "p1-progress-0"),
            (CleaningProgress(stage: .freeing, fraction: 0.35, totalBytes: total), "p2-progress-35"),
            (CleaningProgress(stage: .freeing, fraction: 0.7, totalBytes: total), "p3-progress-70"),
        ]
        state.stageOverride = .progress
        for (progress, name) in progressCases {
            state.progressOverride = progress
            await shooter.capture(notchHost, name: name, size: canvas)
        }
        state.progressOverride = nil
        state.stageOverride = nil

        // Space change: the panel stays open; frames of the nudge (scale 0.98 → 1, same spring as live).
        let start = NotchMotion.spaceNudgeScale
        for ms in [0, 60, 120, 250] {
            let t = Double(ms) / 1000
            state.nudgeScale = start + (1 - start) * NotchMotion.spaceNudgeSpring.value(target: 1.0, time: t)
            await shooter.capture(notchHost, name: String(format: "s1-space-nudge-%03dms", ms), size: canvas)
        }
        state.nudgeScale = 1
        state.isDetailsExpanded = true
        await shooter.capture(notchHost, name: "n3-details", size: CGSize(width: 440, height: 400))
        state.isDetailsExpanded = false
        model.requestClean()
        await shooter.capture(notchHost, name: "n4-confirm", size: canvas)
        model.cancelClean()

        state.isExpanded = false
        state.apply(NotchGeometry.layout(for: external))
        await shooter.capture(notchHost, name: "n5-virtual-pill", size: CGSize(width: 440, height: 80))
        state.isExpanded = true
        await shooter.capture(notchHost, name: "n6-virtual-pill-open", size: canvas)

        state.isExpanded = false
        state.apply(NotchGeometry.layout(for: macBook, topInset: 33), menuBarVisible: false)
        await shooter.capture(notchHost, name: "n7-menubar-hidden-collapsed", size: CGSize(width: 440, height: 80))
        state.isExpanded = true
        await shooter.capture(notchHost, name: "n7-menubar-hidden-open", size: canvas)

        await captureRunningApp(shooter: shooter, userDataURL: override)

        guard override != nil else {
            print("snapshot: real data, nothing changed")
            NSApplication.shared.terminate(nil)
            return
        }
        state.apply(NotchGeometry.layout(for: macBook))
        state.isExpanded = true
        model.requestClean()
        await model.confirmClean()
        print("snapshot: cleaned, banner=\(model.undoBanner?.text ?? "none")")
        await shooter.capture(notchHost, name: "n9-undo-banner", size: canvas)
        await shooter.capture(menuHost, name: "2-menu-bar-undo-banner")
        await model.undo()
        print("snapshot: undo message=\(model.message ?? "none")")
        await shooter.capture(notchHost, name: "n10-after-undo", size: canvas)
        await shooter.capture(menuHost, name: "3-menu-bar-sandbox")

        // Real clean on the test copy: let the 5 s undo window run out and the final deletion finish.
        let before = model.diskSpace?.shortText ?? "?"
        let selected = model.selectedBytes
        model.requestClean()
        await model.confirmClean()
        for _ in 0..<200 where model.freedNotice == nil { try? await Task.sleep(for: .milliseconds(50)) }
        print("snapshot: committed \(selected) bytes, notice=\(model.freedNotice?.text ?? "none"), free \(before) -> \(model.diskSpace?.shortText ?? "?")")
        await shooter.capture(notchHost, name: "b3-live-freed-after-commit", size: canvas)
        await shooter.capture(menuHost, name: "4-menu-bar-live-freed")
        NSApplication.shared.terminate(nil)
    }

    /// Frames of the cleaning stages: undo banner over its window, undo rewind, swipe right, zone → bar morph.
    private static func captureStageChoreography(
        state: NotchState, gestures: NotchGestures, model: CleaningViewModel, shooter: Shooter,
        notchHost: NSView, canvas: CGSize
    ) async {
        let total = model.selectedBytes
        state.freedBytesOverride = total

        // Undo banner at 0 s, 2.5 s and 4.5 s of its 5 s window (the strip and ring come from the deadline).
        state.stageOverride = .success
        for (elapsed, name) in [(0.0, "u1-banner-0s"), (2.5, "u2-banner-2.5s"), (4.5, "u3-banner-4.5s")] {
            state.remainingOverride = 5 - elapsed
            await shooter.capture(notchHost, name: name, size: canvas)
        }
        // Rewind after "Отменить": strip and ring run back to full (interpolated states of the 0.25 s rewind).
        for (remaining, name) in [(1.5, "u4-rewind-0"), (2.8, "u4-rewind-1"), (4.0, "u4-rewind-2"), (5.0, "u4-rewind-3")] {
            state.remainingOverride = remaining
            await shooter.capture(notchHost, name: name, size: canvas)
        }
        // Swipe right on the banner: ~30 % and past the threshold.
        state.remainingOverride = 3
        for (fraction, beyond, name) in [(0.3, false, "u5-undo-swipe-30"), (0.5, true, "u5-undo-swipe-beyond")] {
            gestures.undo.debugShow(offsetFraction: fraction, beyond: beyond)
            await shooter.capture(notchHost, name: name, size: canvas)
        }
        gestures.undo.debugShow(offsetFraction: 0, beyond: false)
        // Reduce Motion look of the banner.
        state.reduceMotionOverride = true
        await shooter.capture(notchHost, name: "u6-banner-reduce-motion", size: canvas)
        state.reduceMotionOverride = nil
        state.remainingOverride = nil
        state.stageOverride = nil
        state.freedBytesOverride = nil

        // Red zone → progress bar, frame by frame (0, 60, 120, 180, 240 ms), with the live animation.
        state.stageOverride = .committing
        await shooter.capture(notchHost, name: "z0-committing-settled", size: canvas)
        let clock = ContinuousClock()
        let start = clock.now
        withAnimation(NotchMotion.progressFill) {
            state.progressOverride = CleaningProgress(stage: .freeing, fraction: 0.3, totalBytes: total)
            state.stageOverride = .progress
        }
        for ms in [0, 60, 120, 180, 240] {
            let due = start.advanced(by: .milliseconds(ms))
            if clock.now < due { try? await clock.sleep(until: due) }
            await shooter.captureNow(notchHost, name: String(format: "z1-zone-to-bar-%03dms", ms), size: canvas)
        }
        state.progressOverride = nil
        state.stageOverride = nil
    }

    /// Same data, but with a checker that always reports CapCut as running.
    private static func captureRunningApp(shooter: Shooter, userDataURL: URL?) async {
        let provider = userDataURL.map { CapCutProvider(userDataURL: $0) } ?? CapCutProvider()
        let model = CleaningViewModel(
            provider: provider, service: CleaningService(), runningChecker: AlwaysRunning(),
            diskSpaceProvider: VolumeDiskSpaceProvider()
        )
        await model.panelDidAppear()
        let state = NotchState()
        state.apply(NotchGeometry.layout(for: macBook))
        state.isExpanded = true
        let host = PanelHostingView(rootView: NotchRootView(state: state, model: model).background(Color(white: 0.55)))
        hold(host, size: CGSize(width: 440, height: 300))
        await shooter.capture(host, name: "n8-capcut-running", size: CGSize(width: 440, height: 300))
    }

    private struct AlwaysRunning: RunningAppChecking {
        func isRunning(bundleID: String) -> Bool { true }
    }

    private static var windows: [NSWindow] = []

    private static func hold(_ view: NSView, size: CGSize) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        windows.append(window)
    }

    @MainActor
    private struct Shooter {
        let directory: URL

        /// No settling delays: a frame of an animation that is running right now.
        func captureNow(_ view: NSView, name: String, size: CGSize? = nil) async {
            view.frame = NSRect(origin: .zero, size: size ?? view.fittingSize)
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        }

        func capture(_ view: NSView, name: String, size: CGSize? = nil) async {
            try? await Task.sleep(for: .milliseconds(250))
            view.frame = NSRect(origin: .zero, size: size ?? view.fittingSize)
            view.layoutSubtreeIfNeeded()
            // Second pass: measured content heights arrive asynchronously.
            try? await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        }
    }
}
#endif
