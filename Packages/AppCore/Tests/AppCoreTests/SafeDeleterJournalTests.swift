import XCTest
@testable import AppCore

private struct SwitchableRunningApps: RunningAppChecking {
    let running: @Sendable () -> Bool
    func isRunning(bundleID: String) -> Bool { running() }
}

private final class RunningFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Every refusal from `stage` / `undo` / `commit` lands in the journal exactly once.
/// All files, the journal included, live in a fresh temporary folder.
final class SafeDeleterJournalTests: XCTestCase {
    private var base: URL!
    private var cache: URL { base.appendingPathComponent("User Data/Cache", isDirectory: true) }
    private var journalURL: URL { base.appendingPathComponent("logs/deletions.jsonl") }
    private let bundleID = "test.fake.app"
    private var location: CacheLocation { CacheLocation(rootURL: cache, appBundleID: bundleID, displayName: "Fake Cache") }

    override func setUpWithError() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SafeDeleterJournalTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Removes only the temporary folder this test created.
        try? FileManager.default.removeItem(at: base)
    }

    private func deleter(running flag: RunningFlag = RunningFlag()) -> SafeDeleter {
        SafeDeleter(
            runningChecker: SwitchableRunningApps { flag.isOn },
            journal: DeletionJournal(fileURL: journalURL)
        )
    }

    private func rejects(_ prefix: String) -> [DeletionJournal.Event] {
        DeletionJournal(fileURL: journalURL).readEvents().filter {
            $0.operation == .reject && ($0.detail ?? "").hasPrefix(prefix)
        }
    }

    private func stagedReceipt(_ deleter: SafeDeleter) async throws -> DeletionReceipt {
        let file = cache.appendingPathComponent("one/a.bin")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: file)
        let plan = await deleter.plan(
            entries: [CacheEntry(url: file.deletingLastPathComponent(), allocatedBytes: 7, fileCount: 1)], in: location
        )
        return try await deleter.stage(plan)
    }

    func testNothingToDeleteIsJournaled() async throws {
        do {
            _ = try await deleter().stage(DeletionPlan(location: location, items: [], rejected: []))
            XCTFail("stage must refuse an empty plan")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .nothingToDelete)
        }
        let events = rejects("stage: nothingToDelete")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.location, "Fake Cache")
    }

    func testInvalidLocationIsJournaled() async throws {
        let missing = base.appendingPathComponent("User Data/Gone", isDirectory: true)
        let gone = CacheLocation(rootURL: missing, appBundleID: bundleID, displayName: "Gone Cache")
        let plan = DeletionPlan(
            location: gone, items: [PlannedItem(url: missing.appendingPathComponent("x"), allocatedBytes: 1)], rejected: []
        )
        do {
            _ = try await deleter().stage(plan)
            XCTFail("stage must refuse an unusable root")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .invalidLocation(missing))
        }
        let events = rejects("stage: invalidLocation")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.location, "Gone Cache")
        XCTAssertEqual(events.first?.paths, [missing.path])
    }

    func testAppRunningOnUndoIsJournaled() async throws {
        let flag = RunningFlag()
        let deleter = deleter(running: flag)
        let receipt = try await stagedReceipt(deleter)
        flag.isOn = true

        do {
            try await deleter.undo(receipt)
            XCTFail("undo must refuse while the app runs")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .appRunning)
        }
        let events = rejects("undo: appRunning")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.receiptID, receipt.id)
        XCTAssertEqual(events.first?.location, "Fake Cache")
    }

    func testInvalidStateOnCommitIsJournaled() async throws {
        let deleter = deleter()
        let receipt = try await stagedReceipt(deleter)
        try await deleter.undo(receipt)

        do {
            try await deleter.commit(receipt)
            XCTFail("commit of a restored receipt must refuse")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .invalidState(receipt.id, .restored))
        }
        XCTAssertEqual(rejects("commit: invalidState").count, 1)
    }

    /// Refusals already journaled where they happen (stale plan at stage time) are not written twice.
    func testAlreadyJournaledRefusalIsNotDuplicated() async throws {
        let flag = RunningFlag()
        let deleter = deleter(running: flag)
        let file = cache.appendingPathComponent("a.bin")
        try Data("a".utf8).write(to: file)
        let plan = await deleter.plan(entries: [CacheEntry(url: file, allocatedBytes: 1, fileCount: 1)], in: location)
        flag.isOn = true

        do {
            _ = try await deleter.stage(plan)
            XCTFail("stage must refuse while the app runs")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .planRejected(file, .appRunning))
        }
        let events = DeletionJournal(fileURL: journalURL).readEvents().filter { $0.operation == .reject }
        XCTAssertEqual(events.map(\.detail), [RejectionReason.appRunning.rawValue])
        XCTAssertTrue(rejects("stage:").isEmpty)
    }
}
