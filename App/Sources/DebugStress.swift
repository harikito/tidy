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
        print("stress: start, clean rounds \(allowClean ? "on (test copy)" : "off")")

        for round in 0..<300 {
            if round % 25 == 0 {
                let (screen, menuBarVisible) = screens[(round / 25) % screens.count]
                controller.debugRelayout(screen: screen, menuBarVisible: menuBarVisible)
            }
            controller.debugToggle()
            await pause(12)
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { controller.state.isDetailsExpanded.toggle() }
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
        print("stress: completed 300 rounds without crashing")
        NSApplication.shared.terminate(nil)
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}
#endif
