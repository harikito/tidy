#if DEBUG
import AppKit
import SwiftUI
import AppCore

/// Debug-only gesture check on the sandbox: `APP_DEBUG_GESTURE_SIM=1` with `APP_CAPCUT_USER_DATA` set.
///
/// Builds real trackpad-like scroll events (`CGEvent` with scroll phases, turned into `NSEvent`) and sends
/// them to the swipe targets' capture views in the open notch panel, so conversion, the gesture model, the
/// haptics and the whole clean (plan → stage → undo window → commit) run as they would for a real swipe.
/// Hit-testing by the window server is the one part it cannot reach. Prints PASS/FAIL lines and quits.
@MainActor
enum DebugGestureSim {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["APP_DEBUG_GESTURE_SIM"] == "1" }

    private static var failures = 0

    static func run(controller: NotchController, model: CleaningViewModel) async {
        guard let userData = AppEnvironment.capCutUserDataOverride else {
            print("sim: refused, APP_CAPCUT_USER_DATA (sandbox) is not set")
            NSApplication.shared.terminate(nil)
            return
        }
        await model.panelDidAppear()
        controller.debugToggle()
        await pause(700)
        guard model.state == .ready, let card = captureView("swipe.card", in: controller) else {
            print("sim: FAIL no card to swipe (state \(model.state)); run Scripts/dev-sandbox.sh fill first")
            NSApplication.shared.terminate(nil)
            return
        }
        let selected = model.selectedBytes
        print("sim: sandbox \(userData.path), selected \(SizeFormatter.string(fromBytes: selected))")
        logConversion()

        print("sim: 1. short slow swipe (below threshold)")
        await swipe(card, steps: 10, dx: -10, interval: 0.05, pauseBeforeEnd: 0.3)
        await pause(400)
        check(model.undoBanner == nil && pendingCount(userData) == 0, "nothing staged")
        check(model.selectedBytes == selected, "cache untouched")

        print("sim: 2. vertical scroll over the card")
        await swipe(card, steps: 30, dx: -2, dy: -10)
        await pause(300)
        check(model.undoBanner == nil && pendingCount(userData) == 0, "vertical scroll ignored")

        print("sim: 3. full swipe left on the card")
        await swipe(card, steps: 30, dx: -12)
        let staged = await waitFor { model.undoBanner != nil }
        check(staged, "clean started, undo banner shown")
        check(model.undoBanner?.freedBytes == selected, "whole selection staged")
        check(pendingCount(userData) == 1, "moved to .pending (undo window), not deleted")

        print("sim: 4. swipe while busy (undo window open)")
        let gestures = controller.debugGestures
        await swipe(cleaner: gestures.card, steps: 30, dx: -12)
        await pause(300)
        check(pendingCount(userData) == 1 && model.undoBanner?.freedBytes == selected, "second swipe ignored")

        print("sim: 5. undo")
        await model.undo()
        check(model.restoredNotice != nil && pendingCount(userData) == 0, "everything restored, \(model.restoredNotice?.text ?? "no notice")")
        check(model.selectedBytes == selected, "same size as before")

        print("sim: 6. swipe with CapCut running (fake checker)")
        await runningAppScenario(userData: userData)

        print("sim: 8. swipe right on the banner undoes")
        await waitFor { model.cleaningStage.stage == .card }
        await swipe(card, steps: 30, dx: -12)
        check(await waitFor { model.cleaningStage.stage == .success }, "banner shown (stage success)")
        check(model.undoRemaining.map { $0 > 3.5 } ?? false, "countdown from the real deadline: \(String(format: "%.1f", model.undoRemaining ?? -1)) s left")
        if let banner = await waitForCaptureView("swipe.undo", in: controller) {
            await swipe(banner, steps: 20, dx: 10, interval: 0.05, pauseBeforeEnd: 0.3)
            check(await waitFor { model.cleaningStage.stage == .restored }, "swipe right restored")
            check(model.restoredNotice?.bytes == selected && pendingCount(userData) == 0, "\(model.restoredNotice?.text ?? "no notice"), no .pending")
        } else {
            check(false, "undo banner capture view found")
        }

        print("sim: 10. double Отменить")
        await waitFor { model.cleaningStage.stage == .card }
        await swipe(card, steps: 30, dx: -12)
        check(await waitFor { model.cleaningStage.stage == .success }, "banner shown again")
        async let first: Void = model.undo()
        async let second: Void = model.undo()
        _ = await (first, second)
        check(model.cleaningStage.stage == .restored && pendingCount(userData) == 0, "restored once, second press ignored")
        check(model.selectedBytes == selected, "same size as before")
        await waitFor { model.cleaningStage.stage == .card }

        print("sim: 7. swipe one row of the list")
        controller.debugToggleDetails()
        await pause(600)
        let target = model.selectedCategories.max { $0.allocatedBytes < $1.allocatedBytes }
        if let target, let row = await waitForCaptureView("swipe.row.\(target.name)", in: controller) {
            let others = model.selectedBytes - target.allocatedBytes
            await swipe(row, steps: 30, dx: -12)
            let rowStaged = await waitFor { model.undoBanner != nil }
            check(rowStaged && model.undoBanner?.freedBytes == target.allocatedBytes, "only \(target.name) staged")
            print("sim:    waiting for the undo window to run out and the final delete")
            let committed = await waitFor(seconds: 12) { model.freedNotice != nil }
            check(committed, "committed, \(model.freedNotice?.text ?? "no notice") shown")
            await waitFor { model.selectedBytes == others }
            check(model.selectedBytes == others, "other categories untouched")
            check(pendingCount(userData) == 0, "no .pending left")

            print("sim: 9. swipe right after the undo window closed is ignored")
            check(model.cleaningStage.stage == .card && !model.canUndo, "window over, stage card")
            await swipe(cleaner: controller.debugGestures.undo, steps: 20, dx: 10, interval: 0.05)
            await pause(300)
            check(model.restoredNotice == nil && model.cleaningStage.stage == .card, "nothing restored")
            check(!FileManager.default.fileExists(atPath: userData.appendingPathComponent("Cache/\(target.name)").path), "\(target.name) stays deleted")
        } else {
            check(false, "row capture view found")
        }

        print("sim: done, failures: \(failures)")
        NSApplication.shared.terminate(nil)
    }

    /// A model whose checker always reports CapCut as running: swipes and the gesture path stay blocked.
    private static func runningAppScenario(userData: URL) async {
        let model = CleaningViewModel(
            provider: CapCutProvider(userDataURL: userData), service: CleaningService(),
            runningChecker: AlwaysRunning(), diskSpaceProvider: VolumeDiskSpaceProvider()
        )
        await model.panelDidAppear()
        let recorder = HapticsLog(name: "running")
        let gestures = NotchGestures(model: model, haptics: recorder, defaults: UserDefaults(suiteName: "debug-gesture-runs") ?? .standard)
        gestures.card.width = 380
        await swipe(cleaner: gestures.card, steps: 30, dx: -12)
        await model.cleanFromGesture()
        check(model.undoBanner == nil && pendingCount(userData) == 0, "blocked: \(model.message ?? "")")
        check(recorder.count == 0, "no haptics for a blocked swipe")
    }

    // MARK: - Synthetic events

    private static func logConversion() {
        guard let event = scrollEvent(phase: 2, dx: -12, dy: 0) else { return }
        let converted = ScrollGestureEvent(event)
        print("sim: event check: phase=\(converted.phase) dx=\(converted.deltaX) precise=\(converted.hasPreciseDeltas) inverted=\(converted.isDirectionInverted)")
    }

    /// Phases as in CGScrollPhase: began 1, changed 2, ended 4, cancelled 8. `dx` is the finger movement.
    static func scrollEvent(phase: Int64, dx: Double, dy: Double) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0) else { return nil }
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        // Not inverted: scrolling deltas are opposite to the fingers.
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: -dx)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -dy)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -dx)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -dy)
        return NSEvent(cgEvent: cg)
    }

    /// began, `steps` × changed at `interval`, ended — sent to the capture view like the window would.
    static func swipe(_ view: NSView, steps: Int, dx: Double, dy: Double = 0, interval: Double = 1.0 / 60,
                      pauseBeforeEnd: Double = 0) async {
        await send(steps: steps, dx: dx, dy: dy, interval: interval, pauseBeforeEnd: pauseBeforeEnd) { view.scrollWheel(with: $0) }
    }

    static func swipe(cleaner: SwipeCleaner, steps: Int, dx: Double, dy: Double = 0, interval: Double = 1.0 / 60) async {
        await send(steps: steps, dx: dx, dy: dy, interval: interval, pauseBeforeEnd: 0) { cleaner.handle(ScrollGestureEvent($0)) }
    }

    private static func send(steps: Int, dx: Double, dy: Double, interval: Double, pauseBeforeEnd: Double,
                             deliver: (NSEvent) -> Void) async {
        if let began = scrollEvent(phase: 1, dx: 0, dy: 0) { deliver(began) }
        for _ in 0..<steps {
            try? await Task.sleep(for: .seconds(interval))
            if let changed = scrollEvent(phase: 2, dx: dx, dy: dy) { deliver(changed) }
        }
        try? await Task.sleep(for: .seconds(pauseBeforeEnd + 0.005))
        if let ended = scrollEvent(phase: 4, dx: 0, dy: 0) { deliver(ended) }
    }

    /// The view appears a moment after its stage starts (the stage transition inserts it with a small delay).
    static func waitForCaptureView(_ identifier: String, in controller: NotchController, seconds: Double = 3) async -> NSView? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let view = captureView(identifier, in: controller) { return view }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return captureView(identifier, in: controller)
    }

    static func captureView(_ identifier: String, in controller: NotchController) -> NSView? {
        guard let root = controller.debugPanelView else { return nil }
        return find(NSUserInterfaceItemIdentifier(identifier), in: root)
    }

    private static func find(_ identifier: NSUserInterfaceItemIdentifier, in view: NSView) -> NSView? {
        if view.identifier == identifier { return view }
        for child in view.subviews { if let found = find(identifier, in: child) { return found } }
        return nil
    }

    // MARK: - Helpers

    private static func pendingCount(_ userData: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []).filter { $0.hasPrefix(".pending-") }.count
    }

    private static func check(_ condition: Bool, _ what: String) {
        if !condition { failures += 1 }
        print("sim:    \(condition ? "PASS" : "FAIL") \(what)")
    }

    @discardableResult
    private static func waitFor(seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            await pause(20)
        }
        return condition()
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private struct AlwaysRunning: RunningAppChecking {
        func isRunning(bundleID: String) -> Bool { true }
    }
}

/// Debug runs: prints every haptic that passed the throttle, then plays it.
@MainActor
final class HapticsLog: HapticsProviding {
    private let name: String
    private let base: (any HapticsProviding)?
    private(set) var count = 0

    init(name: String, base: (any HapticsProviding)? = nil) {
        self.name = name
        self.base = base
    }

    func perform(_ feedback: HapticFeedback) {
        count += 1
        print("haptic[\(name)]: \(feedback)")
        base?.perform(feedback)
    }
}
#endif
