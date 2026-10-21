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
        if ProcessInfo.processInfo.environment["APP_DEBUG_STRESS_ONLY"] == "stages" {
            await stressStages(controller: controller, model: model)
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
        if allowClean { await stressStages(controller: controller, model: model) }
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

    /// 100 rounds on the sandbox: swipe to clean → Undo (button or swipe right) or no Undo, with the panel
    /// closed and reopened and a Space switch in the middle of a different stage each round. Refills the
    /// fake cache with `Scripts/dev-sandbox.sh fill` after rounds that really deleted. Checks that a running
    /// clean is never lost, nothing stays busy, and no `.pending` folder is left.
    private static func stressStages(controller: NotchController, model: CleaningViewModel) async {
        guard let userData = AppEnvironment.capCutUserDataOverride else {
            print("stress: stages need the sandbox (APP_CAPCUT_USER_DATA)")
            return
        }
        let stages: [CleaningStageModel.Stage] = [.committing, .progress, .success, .restoring]
        var hits: [CleaningStageModel.Stage: Int] = [:]
        var anomalies = 0
        func anomaly(_ round: Int, _ text: String) {
            anomalies += 1
            print("stress: stages round \(round): \(text) [\(controller.debugStateDescription) stage=\(model.cleaningStage.stage)]")
        }
        func pending() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []).filter { $0.hasPrefix(".pending-") }.count
        }
        func waitStage(_ wanted: CleaningStageModel.Stage, seconds: Double) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if model.cleaningStage.stage == wanted { return true }
                await pause(3)
            }
            return model.cleaningStage.stage == wanted
        }
        func disturb() async {
            controller.debugToggle()          // close (hotkey)
            await pause(120)
            controller.debugSpaceChange()     // Space switch while closed
            await pause(60)
            controller.debugToggle()          // reopen
            await pause(80)
            controller.debugSpaceChange()     // Space switch while open
            await pause(60)
        }

        await model.panelDidAppear()
        for round in 0..<100 {
            if model.selectedBytes == 0 {
                await fillSandbox()
                await model.rescan()
            }
            if !controller.debugIsSettledOpen { controller.debugToggle() }
            await pause(500)
            guard await waitStage(.card, seconds: 4) else { anomaly(round, "never back on the card before the round"); continue }

            // Start the clean with a real swipe on the card, or directly when the panel has no card yet.
            if let card = await DebugGestureSim.waitForCaptureView("swipe.card", in: controller, seconds: 1) {
                await DebugGestureSim.swipe(card, steps: 24, dx: -14)
            } else {
                await model.cleanFromGesture()
            }
            let target = stages[round % stages.count]
            let withUndo = round % 5 != 4
            // `restoring` only exists after an undo press.
            var undoTask: Task<Void, Never>?
            if target == .restoring {
                guard await waitStage(.success, seconds: 6) else { anomaly(round, "no banner"); continue }
                undoTask = Task { await model.undo() }
            }
            if await waitStage(target, seconds: 6) {
                hits[target, default: 0] += 1
                let before = model.cleaningStage.stage
                await disturb()
                let after = model.cleaningStage.stage
                // committing/progress/restoring cannot end by themselves in a few hundred ms; the undo window can.
                let mustPersist = before == .committing || before == .progress || before == .restoring
                if mustPersist, after == .card || after == .dragging {
                    anomaly(round, "lost the \(before) stage across close/reopen/Space")
                }
            }
            await undoTask?.value

            if target != .restoring {
                if withUndo, await waitStage(.success, seconds: 6) {
                    if round % 2 == 0 {
                        await model.undo()
                    } else if let banner = await DebugGestureSim.waitForCaptureView("swipe.undo", in: controller, seconds: 0.6) {
                        await DebugGestureSim.swipe(banner, steps: 20, dx: 12, interval: 0.03, pauseBeforeEnd: 0.1)
                    } else {
                        await model.undo()
                    }
                }
            }
            // Everything settles: back on the card, nothing busy, nothing left in .pending.
            var settled = false
            for _ in 0..<600 {
                if model.cleaningStage.stage == .card, !model.isBusy, model.commitFraction == nil,
                   !controller.debugGestures.isInteracting, pending() == 0 { settled = true; break }
                await pause(20)
            }
            if !settled { anomaly(round, "did not settle (pending=\(pending()), busy=\(model.isBusy))") }
            if round % 10 == 0 { print("stress: stages round \(round) target=\(target) undo=\(withUndo)") }
        }
        if controller.debugIsSettledOpen { controller.debugToggle() }
        print("stress: stages done, stages disturbed \(stages.map { "\($0)=\(hits[$0] ?? 0)" }.joined(separator: " ")), anomalies: \(anomalies), pending: \(pending())")
    }

    /// The sanctioned writer of fake cache files: Scripts/dev-sandbox.sh fill (same path checks as setup).
    private static func fillSandbox() async {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = root.appendingPathComponent("Scripts/dev-sandbox.sh").path
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script, "fill"]
            process.standardOutput = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }.value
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
