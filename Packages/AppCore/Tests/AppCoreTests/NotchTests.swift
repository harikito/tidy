import XCTest
@testable import AppCore

final class NotchGeometryTests: XCTestCase {
    /// 14" MacBook Pro: 1512×982 points, 32 pt camera housing, 650 pt usable on each side.
    private let macBook = ScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
        safeAreaTop: 32, auxiliaryLeftWidth: 650, auxiliaryRightWidth: 650
    )

    func testHardwareNotchIsMeasuredFromAuxiliaryAreas() {
        let layout = NotchGeometry.layout(for: macBook)
        XCTAssertEqual(layout.kind, .hardware)
        XCTAssertEqual(layout.notchRect, CGRect(x: 650, y: 950, width: 212, height: 32))
        XCTAssertEqual(layout.hitZone, CGRect(x: 650, y: 950, width: 212, height: 32), "hit zone is never narrower than the notch")
        XCTAssertEqual(layout.panelFrame, CGRect(x: 566, y: 510, width: 380, height: 472))
        XCTAssertEqual(layout.notchOffsetX, 0)
    }

    func testScreenWithoutNotchGetsCenteredVirtualPill() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
            safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        let layout = NotchGeometry.layout(for: screen)
        XCTAssertEqual(layout.kind, .virtual)
        XCTAssertEqual(layout.notchRect, CGRect(x: 870, y: 1055, width: 180, height: 25))
        XCTAssertEqual(layout.hitZone, CGRect(x: 860, y: 1055, width: 200, height: 25))
        XCTAssertEqual(layout.panelFrame.maxY, 1080)
        XCTAssertEqual(layout.panelFrame.midX, 960)
    }

    func testExternalMonitorUsesItsOwnOrigin() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 1512, y: 200, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 200, width: 2560, height: 1415),
            safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        let layout = NotchGeometry.layout(for: screen)
        XCTAssertEqual(layout.kind, .virtual)
        XCTAssertEqual(layout.notchRect.midX, 2792)
        XCTAssertEqual(layout.notchRect.maxY, 1640)
        XCTAssertEqual(layout.panelFrame.maxY, 1640)
        XCTAssertTrue(screen.frame.contains(layout.panelFrame))
    }

    func testSafeAreaWithoutAuxiliaryAreasFallsBackToVirtual() {
        let screen = ScreenDescriptor(
            frame: macBook.frame, visibleFrame: macBook.visibleFrame, safeAreaTop: 32,
            auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        XCTAssertEqual(NotchGeometry.layout(for: screen).kind, .virtual)
    }

    func testHiddenMenuBarUsesFallbackPillHeight() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        XCTAssertEqual(NotchGeometry.layout(for: screen).notchRect.height, NotchGeometry.fallbackPillHeight)
    }

    func testTinyScreenClampsEverythingInside() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 100, y: 0, width: 300, height: 200), visibleFrame: CGRect(x: 100, y: 0, width: 300, height: 176),
            safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        let layout = NotchGeometry.layout(for: screen)
        XCTAssertEqual(layout.panelFrame, CGRect(x: 100, y: 0, width: 300, height: 200))
        XCTAssertTrue(screen.frame.contains(layout.hitZone))
        XCTAssertTrue(screen.frame.contains(layout.notchRect))
    }

    // MARK: Disk ring

    func testRingThresholds() {
        XCTAssertEqual(DiskRingLevel(usedFraction: 0.79), .normal)
        XCTAssertEqual(DiskRingLevel(usedFraction: 0.80), .warning)
        XCTAssertEqual(DiskRingLevel(usedFraction: 0.89), .warning)
        XCTAssertEqual(DiskRingLevel(usedFraction: 0.90), .critical)
    }

    func testRingBoundaries() {
        XCTAssertEqual(DiskRingLevel(usedFraction: 0), .normal)
        XCTAssertEqual(DiskRingLevel(usedFraction: 1), .critical)
        XCTAssertEqual(DiskRingLevel(usedFraction: -0.5), .normal)
        XCTAssertEqual(DiskRingLevel(usedFraction: 1.7), .critical)
        XCTAssertEqual(DiskRingLevel(usedFraction: .nan), .normal)
        XCTAssertEqual(DiskRingLevel.clampedFraction(-0.5), 0)
        XCTAssertEqual(DiskRingLevel.clampedFraction(1.7), 1)
        XCTAssertEqual(DiskRingLevel.clampedFraction(.nan), 0)
        XCTAssertEqual(DiskRingLevel.clampedFraction(0.42), 0.42)
    }

    func testRingFollowsDiskSpace() {
        let disk = DiskSpace(availableBytes: 100, totalBytes: 1_000)
        XCTAssertEqual(DiskRingLevel(usedFraction: disk.usedFraction), .critical)
    }

    // MARK: Scroll hint

    func testScrollHint() {
        XCTAssertTrue(ScrollHint.hasMoreBelow(contentMaxY: 600, viewportHeight: 420))
        XCTAssertFalse(ScrollHint.hasMoreBelow(contentMaxY: 420, viewportHeight: 420))
        XCTAssertFalse(ScrollHint.hasMoreBelow(contentMaxY: 300, viewportHeight: 420))
        XCTAssertFalse(ScrollHint.hasMoreBelow(contentMaxY: 300, viewportHeight: 0))
    }
}

final class HoverIntentTests: XCTestCase {
    /// Feeds a pointer timeline `(time, inside)` and returns the actions with their times.
    private func run(
        _ intent: inout HoverIntent, _ steps: [(TimeInterval, Bool)],
        allowed: Bool = true, busy: (TimeInterval) -> Bool = { _ in false }
    ) -> [(TimeInterval, HoverIntent.Action)] {
        steps.compactMap { time, inside in
            intent.update(pointerInside: inside, autoOpenAllowed: allowed, isBusy: busy(time), now: time).map { (time, $0) }
        }
    }

    private func ticks(from start: TimeInterval, to end: TimeInterval, inside: Bool) -> [(TimeInterval, Bool)] {
        stride(from: start, through: end, by: 1.0 / 30).map { ($0, inside) }
    }

    func testOpensAfterDebounceAndStaysOpenWhileMovingFromZoneIntoPanel() {
        var intent = HoverIntent()
        // Zone, then the (union) panel area without a gap: inside stays true the whole time.
        let actions = run(&intent, ticks(from: 0, to: 3, inside: true))
        XCTAssertEqual(actions.map(\.1), [.open])
        XCTAssertGreaterThanOrEqual(actions[0].0, 0.1)
        XCTAssertLessThan(actions[0].0, 0.15)
        XCTAssertTrue(intent.isOpen)
    }

    func testPassingOverDoesNotOpen() {
        var intent = HoverIntent()
        let actions = run(&intent, [(0, true), (0.05, true), (0.08, false), (0.3, false), (1, false)])
        XCTAssertTrue(actions.isEmpty)
        XCTAssertFalse(intent.isOpen)
    }

    func testClosesAboutThreeHundredMillisecondsAfterLeaving() {
        var intent = HoverIntent()
        _ = run(&intent, ticks(from: 0, to: 1, inside: true))
        let actions = run(&intent, ticks(from: 1.0, to: 2, inside: false))
        XCTAssertEqual(actions.map(\.1), [.close])
        XCTAssertEqual(actions[0].0, 1.3, accuracy: 0.04)
    }

    func testReturningWithinCloseDelayKeepsItOpen() {
        var intent = HoverIntent()
        _ = run(&intent, ticks(from: 0, to: 1, inside: true))
        let actions = run(&intent, [(1.0, false), (1.2, false), (1.25, true), (1.3, false), (1.5, false)])
        XCTAssertTrue(actions.isEmpty, "the close timer restarts after returning")
        XCTAssertEqual(run(&intent, [(1.61, false)]).map(\.1), [.close])
    }

    func testStaysOpenForMinimumDurationAfterOpening() {
        var intent = HoverIntent()
        let opened = run(&intent, ticks(from: 0, to: 0.12, inside: true))
        XCTAssertEqual(opened.map(\.1), [.open])
        let openTime = opened[0].0
        // Leave right away; 300 ms later it must still be open because 400 ms have not passed.
        XCTAssertTrue(run(&intent, [(openTime + 0.01, false), (openTime + 0.35, false)]).isEmpty)
        XCTAssertEqual(run(&intent, [(openTime + 0.41, false)]).map(\.1), [.close])
    }

    func testBusyKeepsPanelOpenUntilReleased() {
        var intent = HoverIntent()
        _ = run(&intent, ticks(from: 0, to: 1, inside: true))
        let actions = run(&intent, ticks(from: 1, to: 5, inside: false), busy: { $0 < 4 })
        XCTAssertEqual(actions.map(\.1), [.close])
        XCTAssertGreaterThanOrEqual(actions[0].0, 4)
    }

    func testAutoOpenDisallowedNeverOpensByHover() {
        var intent = HoverIntent()
        XCTAssertTrue(run(&intent, ticks(from: 0, to: 2, inside: true), allowed: false).isEmpty)
    }

    func testHotkeyOpensManuallyAndClosesOnLeaveAfterVisit() {
        var intent = HoverIntent()
        XCTAssertEqual(intent.toggle(pointerInside: false, now: 0), .open)
        XCTAssertTrue(intent.openedManually)
        XCTAssertTrue(run(&intent, ticks(from: 0, to: 5, inside: false)).isEmpty, "pointer never visited: stays open")
        _ = run(&intent, [(5.1, true)])
        XCTAssertEqual(run(&intent, ticks(from: 5.2, to: 6, inside: false)).map(\.1), [.close])
    }

    func testHotkeyAgainCloses() {
        var intent = HoverIntent()
        XCTAssertEqual(intent.toggle(pointerInside: false, now: 0), .open)
        XCTAssertEqual(intent.toggle(pointerInside: false, now: 1), .close)
        XCTAssertFalse(intent.isOpen)
    }

    func testClickOutsideClosesUnlessBusy() {
        var intent = HoverIntent()
        _ = intent.toggle(pointerInside: false, now: 0)
        XCTAssertNil(intent.clickOutside(isBusy: true))
        XCTAssertTrue(intent.isOpen)
        XCTAssertEqual(intent.clickOutside(isBusy: false), .close)
        XCTAssertNil(intent.clickOutside(isBusy: false), "already closed")
    }

    func testPendingFlagDrivesFastPolling() {
        var intent = HoverIntent()
        XCTAssertFalse(intent.isPending)
        _ = run(&intent, [(0, true)])
        XCTAssertTrue(intent.isPending)
        _ = run(&intent, [(0.2, true)])
        XCTAssertFalse(intent.isPending)
        _ = run(&intent, [(1, false)])
        XCTAssertTrue(intent.isPending)
    }
}

final class NotchPolicyTests: XCTestCase {
    func testAutoOpenMatrix() {
        XCTAssertTrue(NotchPolicy.isAutoOpenAllowed(menuBarVisible: true, openOnHoverInFullScreen: false))
        XCTAssertTrue(NotchPolicy.isAutoOpenAllowed(menuBarVisible: true, openOnHoverInFullScreen: true))
        XCTAssertFalse(NotchPolicy.isAutoOpenAllowed(menuBarVisible: false, openOnHoverInFullScreen: false))
        XCTAssertTrue(NotchPolicy.isAutoOpenAllowed(menuBarVisible: false, openOnHoverInFullScreen: true))
    }

    func testMenuBarVisibility() {
        let frame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let normal = CGRect(x: 0, y: 90, width: 1728, height: 994)
        let fullScreen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        XCTAssertTrue(NotchPolicy.isMenuBarVisible(screenFrame: frame, visibleFrame: normal, systemReportsVisible: true))
        XCTAssertFalse(NotchPolicy.isMenuBarVisible(screenFrame: frame, visibleFrame: fullScreen, systemReportsVisible: true))
        XCTAssertFalse(NotchPolicy.isMenuBarVisible(screenFrame: frame, visibleFrame: normal, systemReportsVisible: false))
    }

    func testTopInset() {
        XCTAssertEqual(NotchPolicy.topInset(menuBarVisible: true, menuBarHeight: 33), 0)
        XCTAssertEqual(NotchPolicy.topInset(menuBarVisible: false, menuBarHeight: 33), 33)
        XCTAssertEqual(NotchPolicy.topInset(menuBarVisible: false, menuBarHeight: -5), 0)
    }

    func testDetachedLayoutSitsBelowHiddenMenuBar() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaTop: 32, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5
        )
        let layout = NotchGeometry.layout(for: screen, topInset: 33)
        XCTAssertFalse(layout.isAttached)
        XCTAssertEqual(layout.panelFrame.maxY, 1117 - 33)
        XCTAssertEqual(layout.contentTopPadding, 14)
        XCTAssertEqual(layout.hitZone.maxY, 1117, "activation zone stays at the screen edge")
    }

    func testAttachedContentStartsBelowCutout() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 90, width: 1728, height: 994),
            safeAreaTop: 32, auxiliaryLeftWidth: 771.5, auxiliaryRightWidth: 771.5
        )
        let layout = NotchGeometry.layout(for: screen)
        XCTAssertTrue(layout.isAttached)
        XCTAssertEqual(layout.notchRect.width, 185)
        XCTAssertEqual(layout.contentTopPadding, 40)
        XCTAssertEqual(layout.windowFrame(height: 150), CGRect(x: 674, y: 967, width: 380, height: 150))
        XCTAssertEqual(layout.windowFrame(height: 10_000).height, layout.panelFrame.height, "never taller than the box")
    }

    func testPointerInsideUnionOfZoneAndOpenPanel() {
        let zone = CGRect(x: 760, y: 1085, width: 200, height: 32)
        let panel = CGRect(x: 674, y: 900, width: 380, height: 217)
        XCTAssertTrue(NotchGeometry.isPointerInside(CGPoint(x: 860, y: 1117), activationZone: zone, openPanel: nil), "top edge counts")
        XCTAssertFalse(NotchGeometry.isPointerInside(CGPoint(x: 700, y: 1000), activationZone: zone, openPanel: nil))
        XCTAssertTrue(NotchGeometry.isPointerInside(CGPoint(x: 700, y: 1000), activationZone: zone, openPanel: panel))
        XCTAssertTrue(NotchGeometry.isPointerInside(CGPoint(x: 670, y: 895), activationZone: zone, openPanel: panel), "8 pt margin")
        XCTAssertFalse(NotchGeometry.isPointerInside(CGPoint(x: 660, y: 880), activationZone: zone, openPanel: panel))
    }
}

final class NotchContourTests: XCTestCase {
    func testLengthIsExactSumOfSidesBottomAndArcs() {
        let contour = NotchContour(width: 185, height: 32, bottomRadius: 10)
        XCTAssertEqual(contour.length, 2 * 22 + 165 + .pi * 10, accuracy: 0.0001)
    }

    func testRadiusIsClampedToShape() {
        XCTAssertEqual(NotchContour(width: 20, height: 50, bottomRadius: 30).bottomRadius, 10)
        XCTAssertEqual(NotchContour(width: 200, height: 8, bottomRadius: 30).bottomRadius, 8)
    }

    func testPathStartsTopLeftEndsTopRightAndSpansTheShape() {
        let contour = NotchContour(width: 185, height: 32, bottomRadius: 10)
        let path = contour.path(origin: CGPoint(x: 3, y: 0))
        XCTAssertEqual(path.boundingBoxOfPath.minX, 3, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.maxX, 188, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.maxY, 32, accuracy: 0.001)
        XCTAssertEqual(path.currentPoint.x, 188, accuracy: 0.001)
        XCTAssertEqual(path.currentPoint.y, 0, accuracy: 0.001)
    }
}

final class SpaceChangeCoordinatorTests: XCTestCase {
    /// Runs the same loop as the controller: hover ticks at 60 Hz, a Space switch at each time in `switches`.
    private func simulate(
        _ intent: inout HoverIntent, _ space: inout SpaceChangeCoordinator, from start: TimeInterval, to end: TimeInterval,
        switches: [TimeInterval] = [], pointerInside: (TimeInterval) -> Bool, isBusy: Bool = false
    ) -> (hover: [HoverIntent.Action], nudges: [TimeInterval]) {
        var hover: [HoverIntent.Action] = []
        var nudges: [TimeInterval] = []
        var pending = switches.sorted()
        for t in stride(from: start, through: end, by: 1.0 / 60) {
            while let next = pending.first, next <= t {
                pending.removeFirst()
                if space.spaceDidChange(panelOpen: intent.isOpen, reduceMotion: false, now: next) == .nudge { nudges.append(next) }
            }
            if let action = intent.update(pointerInside: pointerInside(t), autoOpenAllowed: true, isBusy: isBusy, now: t) {
                hover.append(action)
            }
        }
        return (hover, nudges)
    }

    private func openIntent() -> HoverIntent {
        var intent = HoverIntent()
        _ = intent.toggle(pointerInside: true, now: 0)
        return intent
    }

    func testOpenPanelStaysOpenAcrossSpaceChangeWithOneNudge() {
        var intent = openIntent()
        var space = SpaceChangeCoordinator()
        let run = simulate(&intent, &space, from: 0, to: 2, switches: [0.5], pointerInside: { _ in true })
        XCTAssertTrue(run.hover.isEmpty, "no close, no reopen")
        XCTAssertTrue(intent.isOpen)
        XCTAssertEqual(run.nudges, [0.5])
    }

    func testClosedPanelDoesNotReact() {
        var intent = HoverIntent()
        var space = SpaceChangeCoordinator()
        let run = simulate(&intent, &space, from: 0, to: 1, switches: [0.2, 0.7], pointerInside: { _ in false })
        XCTAssertTrue(run.hover.isEmpty)
        XCTAssertTrue(run.nudges.isEmpty)
        XCTAssertFalse(intent.isOpen)
    }

    func testSeriesGivesAtMostOneNudgePer300ms() {
        var space = SpaceChangeCoordinator()
        var nudges: [TimeInterval] = []
        // A burst every 100 ms for a second, a pause, then one more switch.
        for t in Array(stride(from: 0.0, through: 1.0, by: 0.1)) + [2.0] {
            if space.spaceDidChange(panelOpen: true, reduceMotion: false, now: t) != nil { nudges.append(t) }
        }
        XCTAssertEqual(nudges, [0, 2], "one per series")
        for (a, b) in zip(nudges, nudges.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 0.3) }
    }

    func testReduceMotionHasNoNudge() {
        var space = SpaceChangeCoordinator()
        XCTAssertNil(space.spaceDidChange(panelOpen: true, reduceMotion: true, now: 0))
    }

    func testBusyPanelStaysOpenWhenPointerLeavesDuringSwitch() {
        // Confirmation, undo window or progress: the caller passes isBusy and nothing closes the panel.
        var intent = openIntent()
        var space = SpaceChangeCoordinator()
        let run = simulate(&intent, &space, from: 0, to: 3, switches: [0.5, 0.6], pointerInside: { $0 < 0.5 }, isBusy: true)
        XCTAssertTrue(run.hover.isEmpty)
        XCTAssertTrue(intent.isOpen)
        XCTAssertEqual(run.nudges.count, 1)
    }

    func testPointerLeavingDuringSwitchClosesByTheNormalTimer() {
        var intent = openIntent()
        var space = SpaceChangeCoordinator()
        var closedAt: TimeInterval?
        var t = 0.0
        while t <= 3 {
            if t == 1 { _ = space.spaceDidChange(panelOpen: intent.isOpen, reduceMotion: false, now: t) }
            if intent.update(pointerInside: t < 1, autoOpenAllowed: true, isBusy: false, now: t) == .close, closedAt == nil { closedAt = t }
            t = (t * 60 + 1).rounded() / 60
        }
        XCTAssertEqual(closedAt ?? 0, 1.3, accuracy: 0.02, "the usual 0.3 s close delay")
    }

    func testHoverStillWorksAfterManySwitches() {
        var intent = HoverIntent()
        var space = SpaceChangeCoordinator()
        var now = 0.0
        for i in 0..<100 {
            if i % 2 == 0 { _ = intent.toggle(pointerInside: true, now: now) }
            _ = space.spaceDidChange(panelOpen: intent.isOpen, reduceMotion: false, now: now)
            if intent.isOpen { _ = intent.toggle(pointerInside: true, now: now + 0.1) }
            now += 0.2
        }
        // Not stuck: an ordinary hover still opens and leaving still closes.
        let opened = simulate(&intent, &space, from: now, to: now + 0.5, pointerInside: { _ in true })
        XCTAssertEqual(opened.hover, [.open])
        let closed = simulate(&intent, &space, from: now + 0.5, to: now + 1.5, pointerInside: { _ in false })
        XCTAssertEqual(closed.hover, [.close])
    }
}

final class DiskRingVisibilityTests: XCTestCase {
    private func visible(_ mode: DiskRingMode, near: Bool, expanded: Bool = false, used: Double) -> Bool {
        DiskRingVisibility.isVisible(mode: mode, pointerNearNotch: near, panelExpanded: expanded, usedFraction: used)
    }

    func testDefaultModeHiddenUntilHover() {
        XCTAssertFalse(visible(.hoverOrLowSpace, near: false, used: 0.5))
        XCTAssertTrue(visible(.hoverOrLowSpace, near: true, used: 0.5))
    }

    func testDefaultModeShowsOnLowSpaceAtNinetyPercent() {
        XCTAssertFalse(visible(.hoverOrLowSpace, near: false, used: 0.89))
        XCTAssertTrue(visible(.hoverOrLowSpace, near: false, used: 0.90))
        XCTAssertTrue(visible(.hoverOrLowSpace, near: false, used: 1.0))
    }

    func testAlwaysAndNever() {
        XCTAssertTrue(visible(.always, near: false, used: 0))
        XCTAssertFalse(visible(.never, near: true, used: 0.95))
    }

    func testHiddenWhileExpanded() {
        for mode in DiskRingMode.allCases {
            XCTAssertFalse(visible(mode, near: true, expanded: true, used: 0.95), "\(mode)")
        }
    }

    func testPulseOnlyForLowSpaceWithoutHoverOrReduceMotion() {
        func pulse(_ mode: DiskRingMode, near: Bool, used: Double, reduce: Bool = false) -> Bool {
            DiskRingVisibility.shouldPulse(mode: mode, pointerNearNotch: near, panelExpanded: false, usedFraction: used, reduceMotion: reduce)
        }
        XCTAssertTrue(pulse(.hoverOrLowSpace, near: false, used: 0.95))
        XCTAssertFalse(pulse(.hoverOrLowSpace, near: false, used: 0.89))
        XCTAssertFalse(pulse(.hoverOrLowSpace, near: true, used: 0.95), "hover shows it steadily")
        XCTAssertFalse(pulse(.hoverOrLowSpace, near: false, used: 0.95, reduce: true))
        XCTAssertTrue(pulse(.always, near: false, used: 0.95))
        XCTAssertFalse(pulse(.never, near: false, used: 0.95))
    }

    func testModeRawValuesAreStable() {
        XCTAssertEqual(DiskRingMode(rawValue: "hoverOrLowSpace"), .hoverOrLowSpace)
        XCTAssertEqual(DiskRingMode.allCases.map(\.rawValue), ["hoverOrLowSpace", "always", "never"])
    }
}
