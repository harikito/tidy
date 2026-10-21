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
        XCTAssertEqual(layout.panelFrame, CGRect(x: 556, y: 620, width: 400, height: 362))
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

@MainActor
final class HoverIntentTests: XCTestCase {
    private func makeIntent(pinned: @escaping () -> Bool = { false }) -> (HoverIntent, Counter) {
        let intent = HoverIntent(openDelay: .milliseconds(30), closeDelay: .milliseconds(40))
        let counter = Counter()
        intent.isPinned = pinned
        intent.onOpen = { counter.opens += 1 }
        intent.onClose = { counter.closes += 1 }
        return (intent, counter)
    }

    final class Counter { var opens = 0; var closes = 0 }

    func testOpensAfterDebounce() async {
        let (intent, counter) = makeIntent()
        intent.pointerEntered(.hitZone)
        XCTAssertFalse(intent.isOpen, "not immediately")
        await intent.pendingTask?.value
        XCTAssertTrue(intent.isOpen)
        XCTAssertEqual(counter.opens, 1)
    }

    func testPassingOverDoesNotOpen() async {
        let (intent, counter) = makeIntent()
        intent.pointerEntered(.hitZone)
        let task = intent.pendingTask
        intent.pointerExited(.hitZone)
        await task?.value
        XCTAssertFalse(intent.isOpen)
        XCTAssertEqual(counter.opens, 0)
    }

    func testClosesAfterDelayOnceEveryZoneIsLeft() async {
        let (intent, counter) = makeIntent()
        intent.pointerEntered(.hitZone)
        await intent.pendingTask?.value
        intent.pointerEntered(.panel)
        intent.pointerExited(.hitZone)
        XCTAssertNil(intent.pendingTask, "still inside the panel")
        intent.pointerExited(.panel)
        XCTAssertTrue(intent.isOpen, "close is delayed")
        await intent.pendingTask?.value
        XCTAssertFalse(intent.isOpen)
        XCTAssertEqual(counter.closes, 1)
    }

    func testReenteringCancelsClose() async {
        let (intent, _) = makeIntent()
        intent.open()
        intent.pointerEntered(.panel)
        intent.pointerExited(.panel)
        let closeTask = intent.pendingTask
        intent.pointerEntered(.panel)
        await closeTask?.value
        XCTAssertTrue(intent.isOpen)
    }

    func testPinnedPanelStaysOpenUntilReleased() async throws {
        var pinned = true
        let (intent, _) = makeIntent(pinned: { pinned })
        intent.open()
        intent.pointerEntered(.panel)
        intent.pointerExited(.panel)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(intent.isOpen, "busy panel must not close")

        pinned = false
        await intent.pendingTask?.value
        XCTAssertFalse(intent.isOpen)
    }

    func testToggleOpensAndClosesImmediately() {
        let (intent, counter) = makeIntent()
        intent.toggle()
        XCTAssertTrue(intent.isOpen)
        intent.toggle()
        XCTAssertFalse(intent.isOpen)
        XCTAssertEqual(counter.opens, 1)
        XCTAssertEqual(counter.closes, 1)
    }
}
