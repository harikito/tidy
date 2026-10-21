import XCTest
@testable import AppCore

/// Running-state switch the test can flip while a service is alive.
private final class FakeApp: RunningAppChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    func setRunning(_ value: Bool) { lock.lock(); running = value; lock.unlock() }
    func isRunning(bundleID: String) -> Bool { lock.lock(); defer { lock.unlock() }; return running }
}

private struct Fixture {
    let base: URL
    let userData: URL
    let cache: URL
    let journalURL: URL
    let app = FakeApp()
    let provider: CapCutProvider
    let deleter: SafeDeleter
    let service: CleaningService

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("CleaningServiceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
        userData = base.appendingPathComponent("User Data", isDirectory: true)
        cache = userData.appendingPathComponent("Cache", isDirectory: true)
        journalURL = base.appendingPathComponent("logs/deletions.jsonl")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        provider = CapCutProvider(userDataURL: userData, bundleID: "test.fake.app")
        deleter = SafeDeleter(runningChecker: app, journal: DeletionJournal(fileURL: journalURL))
        service = CleaningService(deleter: deleter)

        try put(String(repeating: "p", count: 4000), "prerender/a.bin")
        try put(String(repeating: "e", count: 9000), "effect/pack/e.bin")
        try put("cloud", "cloudDraft/c.json")
        try put("imp", "importcache3/i.bin")
        try put("mystery", "ressdk_db/db.sqlite")
        try put("{}", "Projects/com.lveditor.draft/ProjA/draft_info.json", under: userData)
    }

    func put(_ text: String, _ relative: String, under root: URL? = nil) throws {
        let url = (root ?? cache).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func exists(_ relative: String, under root: URL? = nil) -> Bool {
        FileManager.default.fileExists(atPath: (root ?? cache).appendingPathComponent(relative).path)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: base) }
}

final class CleaningServiceTests: XCTestCase {
    private func makeFixture() throws -> Fixture {
        let fixture = try Fixture()
        addTeardownBlock { fixture.cleanUp() }
        return fixture
    }

    private func category(_ f: Fixture, _ name: String, safety: CacheSafety) -> CacheCategory {
        CacheCategory(url: f.cache.appendingPathComponent(name), name: name, allocatedBytes: 100, fileCount: 1, safety: safety, summary: "")
    }

    // MARK: Full flow

    func testScanPlanCleanUndoRoundTrip() async throws {
        let f = try makeFixture()
        let scan = try await f.service.scan(f.provider)
        let plan = await f.service.plan(categories: scan.categories, provider: f.provider)

        XCTAssertEqual(Set(plan.items.map(\.url.lastPathComponent)), ["prerender", "effect"])
        XCTAssertEqual(plan.totalBytes, scan.safeToClearBytes)
        XCTAssertGreaterThan(plan.totalBytes, 0)
        let rejected = Dictionary(uniqueKeysWithValues: plan.rejected.map { ($0.url.lastPathComponent, $0.reason) })
        XCTAssertEqual(rejected["cloudDraft"], .protectedName)
        XCTAssertEqual(rejected["importcache3"], .protectedName)
        XCTAssertEqual(rejected["ressdk_db"], .unknownCategory)

        let receipt = try await f.service.clean(plan: plan, undoWindow: .seconds(60))
        XCTAssertEqual(receipt.totalBytes, plan.totalBytes, "freed space equals the planned total")
        XCTAssertFalse(f.exists("prerender"))
        XCTAssertFalse(f.exists("effect"))
        XCTAssertTrue(f.exists("cloudDraft/c.json") && f.exists("importcache3/i.bin") && f.exists("ressdk_db/db.sqlite"))
        XCTAssertTrue(f.exists("Projects/com.lveditor.draft/ProjA/draft_info.json", under: f.userData))

        try await f.service.undo(receipt)
        XCTAssertEqual(try String(contentsOf: f.cache.appendingPathComponent("effect/pack/e.bin"), encoding: .utf8).count, 9000)
        XCTAssertTrue(f.exists("prerender/a.bin"))

        let operations = DeletionJournal(fileURL: f.journalURL).readEvents().map(\.operation)
        XCTAssertEqual(operations.filter { $0 == .plan }.count, 1)
        XCTAssertTrue(operations.contains(.stage))
        XCTAssertTrue(operations.contains(.undo))
    }

    func testCleanCommitsAfterUndoWindowAndKeepsEverythingElse() async throws {
        let f = try makeFixture()
        let scan = try await f.service.scan(f.provider)
        let plan = await f.service.plan(categories: scan.categories, provider: f.provider)

        let receipt = try await f.service.clean(plan: plan, undoWindow: .milliseconds(100))
        await f.deleter.awaitScheduledCommit(of: receipt)

        let status = await f.deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .committed)
        XCTAssertFalse(f.exists("prerender") || f.exists("effect"))
        XCTAssertTrue(f.exists("cloudDraft/c.json") && f.exists("ressdk_db/db.sqlite"))
        XCTAssertTrue(f.exists("Projects/com.lveditor.draft/ProjA/draft_info.json", under: f.userData))
    }

    // MARK: unknown / protected never planned

    func testHonestlyLabelledUnsafeCategoriesAreRejected() async throws {
        let f = try makeFixture()
        let plan = await f.service.plan(
            categories: [category(f, "cloudDraft", safety: .protected), category(f, "ressdk_db", safety: .unknown)],
            provider: f.provider
        )
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.protectedName, .unknownCategory])
    }

    func testForgedSafetyLabelIsNotTrusted() async throws {
        let f = try makeFixture()
        let plan = await f.service.plan(
            categories: [
                category(f, "cloudDraft", safety: .safeToClear),
                category(f, "importcache3", safety: .safeToClear),
                category(f, "ressdk_db", safety: .safeToClear),
            ],
            provider: f.provider
        )
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.protectedName, .protectedName, .unknownCategory])
    }

    func testNestedPathLabelledSafeIsRejected() async throws {
        let f = try makeFixture()
        let nested = CacheCategory(
            url: f.cache.appendingPathComponent("cloudDraft/prerender"), name: "prerender",
            allocatedBytes: 1, fileCount: 1, safety: .safeToClear, summary: ""
        )
        try f.put("x", "cloudDraft/prerender/n.bin")
        let plan = await f.service.plan(categories: [nested], provider: f.provider)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.outsideWhitelist])
    }

    func testCleanRefusesHandBuiltPlanWithUnsafeItems() async throws {
        let f = try makeFixture()
        _ = await f.service.plan(categories: [], provider: f.provider) // registers the provider
        for name in ["cloudDraft", "ressdk_db"] {
            let forged = DeletionPlan(
                location: f.provider.location,
                items: [PlannedItem(url: f.cache.appendingPathComponent(name), allocatedBytes: 1)],
                rejected: []
            )
            do {
                _ = try await f.service.clean(plan: forged, undoWindow: .seconds(60))
                XCTFail("expected planRejected for \(name)")
            } catch let error as DeletionError {
                let expected: RejectionReason = name == "cloudDraft" ? .protectedName : .unknownCategory
                XCTAssertEqual(error, .planRejected(f.cache.appendingPathComponent(name), expected))
            }
        }
        XCTAssertTrue(f.exists("cloudDraft/c.json") && f.exists("ressdk_db/db.sqlite"))
    }

    func testCleanRefusesPlanForUnknownLocation() async throws {
        let f = try makeFixture()
        let forged = DeletionPlan(
            location: f.provider.location,
            items: [PlannedItem(url: f.cache.appendingPathComponent("prerender"), allocatedBytes: 1)],
            rejected: []
        )
        do {
            _ = try await f.service.clean(plan: forged)
            XCTFail("expected invalidLocation")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .invalidLocation(f.provider.location.rootURL))
        }
        XCTAssertTrue(f.exists("prerender/a.bin"))
    }

    // MARK: running app

    func testRunningAppBlocksPlanAndClean() async throws {
        let f = try makeFixture()
        let scan = try await f.service.scan(f.provider)
        let idlePlan = await f.service.plan(categories: scan.categories, provider: f.provider)
        XCTAssertFalse(idlePlan.items.isEmpty)

        f.app.setRunning(true)
        let busyPlan = await f.service.plan(categories: scan.categories, provider: f.provider)
        XCTAssertTrue(busyPlan.items.isEmpty)
        XCTAssertTrue(busyPlan.rejected.contains { $0.reason == .appRunning })

        do {
            _ = try await f.service.clean(plan: idlePlan, undoWindow: .seconds(60))
            XCTFail("clean must be blocked while the app runs")
        } catch let error as DeletionError {
            guard case .planRejected(_, .appRunning) = error else { return XCTFail("unexpected \(error)") }
        }
        XCTAssertTrue(f.exists("prerender/a.bin") && f.exists("effect/pack/e.bin"))
    }

    func testRunningAppBlocksUndoUntilItQuits() async throws {
        let f = try makeFixture()
        let scan = try await f.service.scan(f.provider)
        let plan = await f.service.plan(categories: scan.categories, provider: f.provider)
        let receipt = try await f.service.clean(plan: plan, undoWindow: .seconds(60))

        f.app.setRunning(true)
        do {
            try await f.service.undo(receipt)
            XCTFail("undo must be blocked while the app runs")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .appRunning)
        }
        XCTAssertFalse(f.exists("prerender"), "nothing was restored")
        let stillPending = await f.deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(stillPending, .pending)

        f.app.setRunning(false)
        try await f.service.undo(receipt)
        XCTAssertTrue(f.exists("prerender/a.bin"))
    }
}
