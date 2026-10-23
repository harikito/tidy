import XCTest
@testable import AppCore

final class RefreshSchedulerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private func dirty(_ names: String...) -> CacheEventMapper.Impact { .init(dirtyCategories: Set(names)) }

    func testNothingIsDueWithoutEvents() {
        XCTAssertNil(RefreshScheduler().nextFireDate(editorRunning: false, panelVisible: true))
    }

    func testTrailingDebounceWaitsForQuiet() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("effect"), at: at(0))
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: false, panelVisible: true), at(3))
        scheduler.record(dirty("effect"), at: at(2))
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: false, panelVisible: true), at(5))
    }

    func testMaxWaitCapsAContinuousStreamOfEvents() {
        var scheduler = RefreshScheduler()
        for second in stride(from: 0.0, through: 40, by: 2) { scheduler.record(dirty("effect"), at: at(second)) }
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: false, panelVisible: true), at(30))
    }

    func testClosedPanelKeepsFlagsAndFiresWhenItOpens() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("effect"), at: at(0))
        XCTAssertNil(scheduler.nextFireDate(editorRunning: false, panelVisible: false))
        XCTAssertTrue(scheduler.hasPendingChanges)
        XCTAssertNotNil(scheduler.nextFireDate(editorRunning: false, panelVisible: true))
    }

    func testRunningEditorLimitsRefreshRate() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("a"), at: at(0))
        _ = scheduler.take(at: at(3))
        scheduler.record(dirty("a"), at: at(4))
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: false, panelVisible: true), at(7))
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: true, panelVisible: true), at(18), "3 + 15 s")
    }

    func testSlowdownStretchesIntervals() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("a"), at: at(0))
        XCTAssertEqual(scheduler.nextFireDate(editorRunning: false, panelVisible: true, slowdown: 4), at(12))
    }

    func testTakeMergesCategoriesAndResets() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("a"), at: at(0))
        scheduler.record(dirty("b"), at: at(1))
        scheduler.record(.init(needsFullRescan: true), at: at(1))
        XCTAssertEqual(scheduler.take(at: at(5)), .init(dirtyCategories: ["a", "b"], needsFullRescan: true))
        XCTAssertNil(scheduler.take(at: at(6)))
        XCTAssertFalse(scheduler.hasPendingChanges)
    }

    func testEmptyImpactIsIgnored() {
        var scheduler = RefreshScheduler()
        scheduler.record(.init(), at: at(0))
        XCTAssertFalse(scheduler.hasPendingChanges)
    }

    func testDiscardPendingDropsChanges() {
        var scheduler = RefreshScheduler()
        scheduler.record(dirty("a"), at: at(0))
        scheduler.discardPending()
        XCTAssertNil(scheduler.take(at: at(1)))
        XCTAssertNil(scheduler.nextFireDate(editorRunning: false, panelVisible: true))
    }
}

final class CacheEventMapperTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/MapperTests-never-created/Cache")

    func testNestedPathMapsToTopLevelCategory() {
        let event = WatchEvent.changed([root.appendingPathComponent("effect/deep/file.bin")])
        XCTAssertEqual(CacheEventMapper.impact(of: event, root: root).dirtyCategories, ["effect"])
    }

    func testRootAndItsParentsNeedFullRescan() {
        XCTAssertTrue(CacheEventMapper.impact(of: .changed([root]), root: root).needsFullRescan)
        XCTAssertTrue(CacheEventMapper.impact(of: .changed([root.deletingLastPathComponent()]), root: root).needsFullRescan)
    }

    func testUnrelatedAndSiblingPathsAreIgnored() {
        let sibling = URL(fileURLWithPath: "/tmp/MapperTests-never-created/Cache2/effect")
        let other = URL(fileURLWithPath: "/tmp/MapperTests-never-created/Other")
        XCTAssertTrue(CacheEventMapper.impact(of: .changed([sibling, other]), root: root).isEmpty)
    }

    func testFullRescanEventPropagates() {
        XCTAssertTrue(CacheEventMapper.impact(of: .fullRescan, root: root).needsFullRescan)
    }
}
