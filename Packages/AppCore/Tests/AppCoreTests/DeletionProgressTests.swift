import XCTest
@testable import AppCore

final class DeletionProgressModelTests: XCTestCase {
    func testTrackerIsMonotonicAndGoesFromZeroToOne() {
        var tracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: 4, totalBytes: 1_000)
        var fractions = [tracker.progress.fraction]
        for bytes: Int64 in [100, 0, 600, 300] { fractions.append(tracker.advance(bytes: bytes).fraction) }
        fractions.append(tracker.finish(.staged).fraction)
        XCTAssertEqual(fractions.first, 0)
        XCTAssertEqual(fractions.last, 1)
        XCTAssertEqual(fractions, fractions.sorted(), "never decreases")
    }

    func testTrackerNeverOvershootsTotals() {
        var tracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: 2, totalBytes: 100)
        _ = tracker.advance(bytes: 90)
        _ = tracker.advance(bytes: 90)
        let extra = tracker.advance(bytes: -50)
        XCTAssertEqual(extra.completedBytes, 100)
        XCTAssertEqual(extra.completedItems, 2)
        XCTAssertEqual(extra.fraction, 1)
    }

    func testZeroSizeUsesItemCountAndEmptyBatchDoesNotDivideByZero() {
        var tracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: 4, totalBytes: 0)
        XCTAssertEqual(tracker.advance(bytes: 0).fraction, 0.25)
        let empty = DeletionProgress(receiptID: UUID(), phase: .staging, completedItems: 0, totalItems: 0, completedBytes: 0, totalBytes: 0)
        XCTAssertEqual(empty.fraction, 0)
        XCTAssertFalse(empty.fraction.isNaN)
        var emptyTracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: 0, totalBytes: 0)
        XCTAssertEqual(emptyTracker.finish(.staged).fraction, 1)
    }

    func testPartialFailureKeepsRealCountsAndIsNotSuccess() {
        var tracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: 3, totalBytes: 300)
        _ = tracker.advance(bytes: 100)
        let failed = tracker.finish(.failed("disk error"))
        XCTAssertTrue(failed.isFailure)
        XCTAssertEqual(failed.fraction, 1.0 / 3, accuracy: 0.0001)
        let cancelled = tracker.finish(.cancelled)
        XCTAssertLessThan(cancelled.fraction, 1)
    }

    func testLargeNumberOfItems() {
        let count = 100_000
        var tracker = DeletionProgressTracker(receiptID: UUID(), phase: .staging, totalItems: count, totalBytes: Int64(count) * 4_096)
        var last = 0.0
        for _ in 0..<count {
            let fraction = tracker.advance(bytes: 4_096).fraction
            XCTAssertGreaterThanOrEqual(fraction, last)
            last = fraction
        }
        XCTAssertEqual(last, 1)
    }
}

final class ProgressSmootherTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private func run(_ smoother: inout ProgressSmoother, target: (Double) -> Double, until end: Double) -> [(Double, Double)] {
        stride(from: 0, through: end, by: 1.0 / 120).map { t in (t, smoother.step(target: target(t), now: t)) }
    }

    func testNeverAheadOfRealProgressAndNeverDecreases() {
        var smoother = ProgressSmoother(minimumDuration: 0)
        let real: (Double) -> Double = { t in t < 0.2 ? 0.1 : (t < 0.5 ? 0.4 : (t < 0.6 ? 0.3 : 0.9)) }
        let frames = run(&smoother, target: real, until: 1)
        var previous = 0.0
        for (t, shown) in frames {
            XCTAssertLessThanOrEqual(shown, max(real(t), previous) + 1e-9, "t=\(t)")
            XCTAssertGreaterThanOrEqual(shown, previous, "t=\(t)")
            previous = shown
        }
    }

    func testInstantOperationStillTakesMinimumDuration() {
        var smoother = ProgressSmoother(minimumDuration: 0.7)
        let frames = run(&smoother, target: { _ in 1 }, until: 1.2)
        for (t, shown) in frames { XCTAssertLessThanOrEqual(shown, ProgressSmoother.ease(t / 0.7) + 1e-9, "time cap at t=\(t)") }
        let done = frames.first { $0.1 >= 1 }
        XCTAssertNotNil(done)
        XCTAssertGreaterThanOrEqual(done?.0 ?? 0, 0.7)
        XCTAssertLessThan(done?.0 ?? 99, 1.0, "completes shortly after the minimum")
    }

    func testEaseInOutCapIsSlowAtBothEndsAndFastInTheMiddle() {
        XCTAssertEqual(ProgressSmoother.ease(0), 0)
        XCTAssertEqual(ProgressSmoother.ease(1), 1)
        XCTAssertEqual(ProgressSmoother.ease(0.5), 0.5, accuracy: 1e-9)
        XCTAssertLessThan(ProgressSmoother.ease(0.1), 0.1)
        XCTAssertGreaterThan(ProgressSmoother.ease(0.9), 0.9)
        XCTAssertGreaterThan(ProgressSmoother.ease(0.55) - ProgressSmoother.ease(0.45), 0.1)
    }

    func testLargeInstantCleaningNeverBeatsTheEasedMinimumAndReachesOne() {
        var smoother = ProgressSmoother(minimumDuration: 1.1)
        let frames = run(&smoother, target: { _ in 1 }, until: 2.5)
        for (t, shown) in frames {
            XCTAssertLessThanOrEqual(shown, ProgressSmoother.ease(t / 1.1) + 1e-9, "t=\(t)")
        }
        let done = frames.first { $0.1 >= 1 }
        XCTAssertGreaterThanOrEqual(done?.0 ?? 0, 1.1)
        XCTAssertLessThan(done?.0 ?? 99, 1.5)
    }

    func testRealProgressSlowerThanMinimumIsFollowedStrictly() {
        var smoother = ProgressSmoother(minimumDuration: 1.1)
        let real: (Double) -> Double = { min(1, $0 / 4) }
        let frames = run(&smoother, target: real, until: 4.5)
        for (t, shown) in frames { XCTAssertLessThanOrEqual(shown, real(t) + 1e-9, "t=\(t)") }
        XCTAssertEqual(frames.last?.1 ?? 0, 1, accuracy: 1e-9)
    }

    func testSmallCleaningUsesShortMinimum() {
        XCTAssertEqual(ProgressSmoother.minimumDuration(base: 1.1, totalBytes: 5_000_000), 0.7)
        XCTAssertEqual(ProgressSmoother.minimumDuration(base: 1.1, totalBytes: 20_000_000), 1.1)
        XCTAssertEqual(ProgressSmoother.minimumDuration(base: 1.1, totalBytes: 729_000_000), 1.1)
        XCTAssertEqual(ProgressSmoother.minimumDuration(base: 0.01, totalBytes: 1), 0.01, "tests keep their tiny value")
    }

    func testFreedAmountKeepsTheTotalsUnit() {
        XCTAssertEqual(SizeFormatter.string(fromBytes: 312_000_000, matching: 729_000_000), "312 МБ")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 729_000_000, matching: 729_000_000), SizeFormatter.string(fromBytes: 729_000_000))
        XCTAssertEqual(SizeFormatter.string(fromBytes: 120_000_000, matching: 2_400_000_000), "0,1 ГБ")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 2_400_000_000, matching: 2_400_000_000), "2,4 ГБ")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 0, matching: 729_000_000), "0 МБ")
        XCTAssertEqual(PanelText.cleaningOutOf(total: 729_000_000), "из 729 МБ")
    }

    func testStopsWhereRealProgressStops() {
        var smoother = ProgressSmoother(minimumDuration: 0.2)
        let frames = run(&smoother, target: { _ in 0.35 }, until: 2)
        XCTAssertEqual(frames.last?.1 ?? 0, 0.35, accuracy: 0.0001)
        XCTAssertFalse(smoother.isComplete)
    }

    func testBadInputIsClamped() {
        var smoother = ProgressSmoother(minimumDuration: 0)
        XCTAssertEqual(smoother.step(target: .nan, now: 0), 0)
        _ = smoother.step(target: 7, now: 0)
        XCTAssertLessThanOrEqual(smoother.step(target: 7, now: 5), 1)
    }
}

final class SafeDeleterProgressTests: XCTestCase {
    private struct NotRunning: RunningAppChecking {
        func isRunning(bundleID: String) -> Bool { false }
    }

    private func makeCache(items: Int) throws -> (base: URL, location: CacheLocation, entries: [CacheEntry]) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ProgressTests-\(UUID().uuidString)")
        let cache = base.appendingPathComponent("User Data/Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let resolved = cache.resolvingSymlinksInPath()
        let entries = try (0..<items).map { index -> CacheEntry in
            let url = resolved.appendingPathComponent("item\(index).bin")
            try Data(repeating: 1, count: 1_000).write(to: url)
            return CacheEntry(url: url, allocatedBytes: 1_000, fileCount: 1)
        }
        return (base, CacheLocation(rootURL: resolved, appBundleID: "test.fake.app", displayName: "Fake"), entries)
    }

    private func makeDeleter(_ base: URL) -> SafeDeleter {
        SafeDeleter(runningChecker: NotRunning(), journal: DeletionJournal(fileURL: base.appendingPathComponent("log.jsonl")))
    }

    func testStageAndCommitPublishRealMonotonicProgress() async throws {
        let (base, location, entries) = try makeCache(items: 5)
        let deleter = makeDeleter(base)
        let collector = Task { () -> [DeletionProgress] in
            var events: [DeletionProgress] = []
            for await event in deleter.progressUpdates {
                events.append(event)
                if event.phase == .committed { break }
            }
            return events
        }
        let plan = await deleter.plan(entries: entries, in: location)
        let receipt = try await deleter.stage(plan)
        try await deleter.commit(receipt)
        let events = await collector.value

        let staging = events.filter { $0.phase == .staging }.map(\.fraction)
        XCTAssertEqual(staging, [0, 0.2, 0.4, 0.6, 0.8, 1.0], "one event per moved item")
        XCTAssertTrue(events.contains { $0.phase == .staged && $0.fraction == 1 })
        let committing = events.filter { $0.phase == .committing }.map(\.fraction)
        XCTAssertEqual(committing, committing.sorted())
        XCTAssertEqual(events.last?.phase, .committed)
        XCTAssertEqual(events.last?.completedBytes, 5_000)
    }

    func testCancelDuringStagingPutsEverythingBack() async throws {
        let (base, location, entries) = try makeCache(items: 40)
        let deleter = makeDeleter(base)
        let plan = await deleter.plan(entries: entries, in: location)
        let canceller = Task {
            for await event in deleter.progressUpdates where event.phase == .staging && event.completedItems == 3 {
                await deleter.cancelStaging()
                break
            }
        }
        do {
            _ = try await deleter.stage(plan)
            XCTFail("expected cancellation")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .cancelled)
        }
        _ = await canceller.value
        for entry in entries { XCTAssertTrue(FileManager.default.fileExists(atPath: entry.url.path), entry.name) }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: location.rootURL.deletingLastPathComponent().path)
            .filter { $0.hasPrefix(".pending-") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testUndoPublishesRestored() async throws {
        let (base, location, entries) = try makeCache(items: 2)
        let deleter = makeDeleter(base)
        let plan = await deleter.plan(entries: entries, in: location)
        let receipt = try await deleter.stage(plan)
        let collector = Task { () -> DeletionProgress? in
            for await event in deleter.progressUpdates where event.phase == .restored { return event }
            return nil
        }
        try await deleter.undo(receipt)
        let restored = await collector.value
        XCTAssertEqual(restored?.receiptID, receipt.id)
    }
}
