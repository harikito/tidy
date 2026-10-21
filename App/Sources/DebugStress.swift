#if DEBUG
import AppKit
import SwiftUI
import AppCore

/// Debug-only stress run for the notch panel: `APP_DEBUG_STRESS_NOTCH=1`.
///
/// Drives the real controller and windows on screen: 300 rounds of open → toggle the list → confirm/cancel →
/// close, swapping the simulated screen geometry every 25 rounds. Clean + undo rounds run only when
/// `APP_CAPCUT_USER_DATA` points at a test copy. Prints progress and quits; a layout-loop bug aborts the process.
@MainActor
enum DebugStress {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["APP_DEBUG_STRESS_NOTCH"] == "1" }

    private static let macBook = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 90, width: 1728, height: 994),
        safeAreaTop: 32, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5
    )
    private static let external = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415),
        safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
    )

    static func run(controller: NotchController, model: CleaningViewModel) async {
        let allowClean = AppEnvironment.capCutUserDataOverride != nil
        let screens: [(ScreenDescriptor, Bool)] = [(macBook, true), (external, true), (macBook, false)]
        await model.panelDidAppear()
        if ProcessInfo.processInfo.environment["APP_DEBUG_STRESS_ONLY"] == "space" {
            await stressSpaceChanges(controller: controller, model: model)
            NSApplication.shared.terminate(nil)
            return
        }
        await measureFrames(controller: controller)
        print("stress: start, clean rounds \(allowClean ? "on (test copy)" : "off")")

        for round in 0..<300 {
            if round % 25 == 0 {
                let (screen, menuBarVisible) = screens[(round / 25) % screens.count]
                controller.debugRelayout(screen: screen, menuBarVisible: menuBarVisible)
            }
            controller.debugToggle()
            await pause(12)
            await gestureSeries(round: round, controller: controller, model: model, allowClean: allowClean)
            controller.debugToggleDetails()
            await pause(12)
            model.requestClean()
            await pause(8)
            model.cancelClean()
            if allowClean, round % 100 == 50 {
                model.requestClean()
                await model.confirmClean()
                await pause(60)
                await model.undo()
            }
            controller.debugToggle()
            await pause(12)
            if round % 50 == 0 { print("stress: round \(round)") }
        }
        await stressSpaceChanges(controller: controller, model: model)
        print("stress: completed 300 rounds without crashing")
        NSApplication.shared.terminate(nil)
    }

    /// Swipes on the open panel each round: a short one (springs back), a vertical scroll and a cancelled
    /// one; with a test copy, a full swipe plus undo every 100 rounds.
    private static func gestureSeries(round: Int, controller: NotchController, model: CleaningViewModel, allowClean: Bool) async {
        let gestures = controller.debugGestures
        guard let card = DebugGestureSim.captureView("swipe.card", in: controller) else { return }
        await DebugGestureSim.swipe(card, steps: 6, dx: -5)
        await DebugGestureSim.swipe(card, steps: 6, dx: 0, dy: -8)
        if let began = DebugGestureSim.scrollEvent(phase: 1, dx: 0, dy: 0) { card.scrollWheel(with: began) }
        if let changed = DebugGestureSim.scrollEvent(phase: 2, dx: -40, dy: 0) { card.scrollWheel(with: changed) }
        if let cancelled = DebugGestureSim.scrollEvent(phase: 8, dx: 0, dy: 0) { card.scrollWheel(with: cancelled) }
        if allowClean, round % 100 == 75 {
            await DebugGestureSim.swipe(card, steps: 30, dx: -12)
            for _ in 0..<100 where model.undoBanner == nil { await pause(20) }
            let started = model.undoBanner?.text
            await model.undo()
            print("stress: swipe clean at \(round): \(started ?? "not started (\(model.cleanDisabledReason ?? "?"))"), undo: \(model.message ?? "-")")
        }
        // The swipe finishes once the clean call returns; give it a moment before calling it stuck.
        for _ in 0..<100 where gestures.isInteracting { await pause(20) }
        if gestures.isInteracting { print("stress: gesture still active after round \(round)") }
    }

    /// 100 simulated Space switches (single and in quick bursts) with the panel open, closed or confirming.
    /// After each one the panel must keep exactly the state it had, with the nudge finished.
    private static func stressSpaceChanges(controller: NotchController, model: CleaningViewModel) async {
        var stuck = 0
        for index in 0..<100 {
            // Start from closed: a real click or pointer pass during the run may have changed the parity.
            if controller.debugIsSettledOpen { controller.debugToggle() }
            await pause(20)
            let open = index % 3 != 0
            if open { controller.debugToggle() }
            let confirming = open && index % 5 == 0
            if confirming { model.requestClean() }
            await pause(30)
            controller.debugSpaceChange()
            if index % 4 == 0 {
                await pause(60)
                controller.debugSpaceChange()
            }
            await pause(400)
            let kept = controller.debugIsExpanded == open && controller.debugIsSettledOpen == open
                && model.isConfirming == (confirming && model.canClean)
            if !kept || !controller.debugIsSettled {
                stuck += 1
                print("stress: state changed at \(index) (open=\(open) confirming=\(confirming)): \(controller.debugStateDescription)")
            }
            model.cancelClean()
            if controller.debugIsSettledOpen { controller.debugToggle() }
            await pause(20)
        }
        print("stress: 100 space changes done, changed or unsettled states: \(stuck)")
    }

    /// 15 measured cycles of open / list expand / close, each given time to finish its animation.
    private static func measureFrames(controller: NotchController) async {
        guard let view = controller.debugPanelView else { return }
        let meter = DebugFrameMeter()
        meter.start(on: view)
        controller.debugRelayout(screen: macBook, menuBarVisible: true)
        await pause(300)
        for _ in 0..<15 {
            meter.begin("open")
            controller.debugToggle()
            await pause(600)
            meter.begin("list")
            controller.debugToggleDetails()
            await pause(500)
            meter.end()
            controller.debugToggleDetails()
            await pause(450)
            meter.begin("close")
            controller.debugToggle()
            await pause(500)
            meter.end()
        }
        meter.stop()
        print(meter.report())
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}
#endif
