import XCTest
@testable import AppCore

private struct FakeApps: RunningAppChecking {
    let running: Set<String>
    func isRunning(bundleID: String) -> Bool {
        running.contains { WorkspaceRunningAppChecker.matches(pattern: bundleID, bundleID: $0) }
    }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

/// "Очистить всё безопасное" over a fake CapCut and fake Adobe folders in a temporary home. Undo windows are
/// shortened to a fraction of a second; real user folders are never touched.
@MainActor
final class CleanAllTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private var home = URL(fileURLWithPath: NSTemporaryDirectory())
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("CleanAllTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        home = tmp.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: home)
    }

    private var userData: URL { home.appendingPathComponent("CapCut/User Data", isDirectory: true) }

    private func write(_ relative: String, bytes: Int = 4096) throws {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
    }

    private func makeFixtures() throws {
        try write("CapCut/User Data/Cache/effect/e.bin", bytes: 8192)
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa", bytes: 20_000)
        try write("Library/Application Support/Adobe/Common/Media Cache/db.mcdb", bytes: 2000)
        try write("Library/Application Support/Adobe/Common/Plug-ins/p.plugin", bytes: 3000)
        try write("Library/Caches/Adobe/After Effects/26.0/Disk Cache - Mac.noindex/f.bin", bytes: 30_000)
    }

    private func makeCoordinator(running: Set<String> = []) -> CleaningCoordinator {
        let registry = ProviderRegistry.builtIn(capCutUserDataURL: userData, adobeHomeURL: home)
        let log = home.appendingPathComponent("log.jsonl")
        return CleaningCoordinator(registry: registry) {
            CleaningViewModel(
                provider: $0,
                service: CleaningService(deleter: SafeDeleter(runningChecker: FakeApps(running: running), journal: DeletionJournal(fileURL: log))),
                runningChecker: FakeApps(running: running), diskSpaceProvider: FakeDisk(),
                undoWindow: .milliseconds(150), tickInterval: .milliseconds(30), progressMinimumDuration: 0.01
            )
        }
    }

    private func exists(_ relative: String) -> Bool { fileManager.fileExists(atPath: home.appendingPathComponent(relative).path) }

    func testRequestListsEveryEditorWithSomethingToClear() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.requestCleanAll()

        guard case .confirming(let plan) = coordinator.cleanAllState else { return XCTFail("expected a confirmation") }
        XCTAssertEqual(plan.entries.map(\.id), ["capcut", "adobe-media", "adobe-ae-26.0"])
        XCTAssertEqual(plan.totalBytes, coordinator.totalCleanableBytes)
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"), "a request alone deletes nothing")
    }

    func testNothingToCleanKeepsTheStateIdle() async {
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        XCTAssertFalse(coordinator.canRequestCleanAll)
        coordinator.requestCleanAll()
        XCTAssertEqual(coordinator.cleanAllState, .idle)
    }

    func testCancellingTheConfirmationTouchesNothing() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.requestCleanAll()
        coordinator.cancelCleanAll()
        XCTAssertEqual(coordinator.cleanAllState, .idle)
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"))
        // Confirming without a request is ignored.
        await coordinator.confirmCleanAll()
        XCTAssertEqual(coordinator.cleanAllState, .idle)
    }

    func testCleansEachEditorInOrderAndLeavesUserData() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.requestCleanAll()
        await coordinator.confirmCleanAll()

        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertEqual(summary.items.map(\.id), ["capcut", "adobe-media", "adobe-ae-26.0"])
        XCTAssertTrue(summary.items.allSatisfy { if case .cleaned = $0.outcome { true } else { false } }, "\(summary.items)")
        XCTAssertGreaterThan(summary.freedBytes, 0)
        XCTAssertFalse(summary.stoppedEarly)

        XCTAssertFalse(exists("CapCut/User Data/Cache/effect"))
        XCTAssertFalse(exists("Library/Application Support/Adobe/Common/Media Cache Files"))
        XCTAssertFalse(exists("Library/Application Support/Adobe/Common/Media Cache"), "the database goes with its files")
        XCTAssertFalse(exists("Library/Caches/Adobe/After Effects/26.0/Disk Cache - Mac.noindex"))
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Plug-ins/p.plugin"))
        XCTAssertFalse(coordinator.isAnyBusy)

        coordinator.dismissCleanAllResult()
        XCTAssertEqual(coordinator.cleanAllState, .idle)
    }

    func testARunningEditorIsSkippedAndItsCacheStays() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator(running: ["com.adobe.PremierePro.26"])
        await coordinator.prepareAll()
        coordinator.requestCleanAll()

        guard case .confirming(let plan) = coordinator.cleanAllState else { return XCTFail("expected a confirmation") }
        // Premiere blocks the shared Media Cache only; CapCut and the After Effects disk cache are still offered.
        XCTAssertEqual(plan.entries.map(\.id), ["capcut", "adobe-ae-26.0"])
        XCTAssertEqual(plan.skipped.map(\.id), ["adobe-media"])

        await coordinator.confirmCleanAll()
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"))
        XCTAssertFalse(exists("CapCut/User Data/Cache/effect"))
        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertEqual(summary.skipped.map(\.id), ["adobe-media"])
    }

    func testEverythingRunningEndsWithAnExplanationAndNoCleaning() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator(running: ["com.lemon.lvoverseas", "com.adobe.PremierePro.26", "com.adobe.AfterEffects"])
        await coordinator.prepareAll()
        coordinator.requestCleanAll()
        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertTrue(summary.items.isEmpty)
        XCTAssertEqual(Set(summary.skipped.map(\.id)), ["capcut", "adobe-media", "adobe-ae-26.0"])
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"))
    }

    func testStoppingDuringARunLeavesTheRestUntouched() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.requestCleanAll()

        let run = Task { await coordinator.confirmCleanAll() }
        while !coordinator.isCleaningAll { await Task.yield() }
        XCTAssertFalse(coordinator.canRequestCleanAll)
        coordinator.cancelCleanAll()
        await run.value

        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertTrue(summary.stoppedEarly)
        XCTAssertEqual(summary.items.map(\.id), ["capcut"])
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"))
        XCTAssertTrue(exists("Library/Caches/Adobe/After Effects/26.0/Disk Cache - Mac.noindex/f.bin"))
    }

    func testOtherEditorsAreBlockedWhileARunIsInProgress() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.requestCleanAll()
        let run = Task { await coordinator.confirmCleanAll() }
        while !coordinator.isCleaningAll { await Task.yield() }

        let other = try XCTUnwrap(coordinator.models.first { $0.provider.id == "adobe-media" })
        XCTAssertEqual(other.cleanDisabledReason, "Идёт очистка всех редакторов")
        coordinator.cancelCleanAll()
        await run.value
    }
}
