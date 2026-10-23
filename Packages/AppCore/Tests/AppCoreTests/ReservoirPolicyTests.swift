import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

/// The undo reservoir (`.pending-<uuid>`) must never be created inside a project bundle, inside the cache
/// itself, or in a folder that is not a real directory. Everything lives under a fresh temporary folder.
final class ReservoirPolicyTests: XCTestCase {
    private var base = URL(fileURLWithPath: NSTemporaryDirectory())
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("ReservoirPolicyTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: base)
    }

    // MARK: - Helpers

    private func deleter() -> SafeDeleter {
        SafeDeleter(
            runningChecker: NothingRunning(),
            journal: DeletionJournal(fileURL: base.appendingPathComponent("logs/deletions.jsonl")),
            allowlist: .standard
        )
    }

    @discardableResult
    private func makeFolder(_ relative: String) throws -> URL {
        let url = base.appendingPathComponent(relative, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, at url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func exists(_ url: URL) -> Bool { (try? fileManager.attributesOfItem(atPath: url.path)) != nil }

    private func pendingFolders(in folder: URL) -> [URL] {
        let children = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.filter { $0.lastPathComponent.hasPrefix(UndoReservoir.prefix) }
    }

    private func location(root: URL, policy: ReservoirPolicy) -> CacheLocation {
        CacheLocation(rootURL: root, appBundleID: nil, displayName: "Fake", reservoirPolicy: policy)
    }

    private func entry(in root: URL, _ name: String) -> CacheEntry {
        CacheEntry(url: root.appendingPathComponent(name, isDirectory: true), allocatedBytes: 10, fileCount: 1)
    }

    private func rejectionReasons(root: URL, policy: ReservoirPolicy) async -> [RejectionReason] {
        let plan = await deleter().plan(entries: [entry(in: root, "render")], in: location(root: root, policy: policy))
        return plan.rejected.map(\.reason)
    }

    // MARK: - Cache inside a project bundle

    func testDefaultPolicyRefusesToPutReservoirInsideProjectBundle() async throws {
        let bundle = try makeFolder("Library.fcpbundle")
        let root = try makeFolder("Library.fcpbundle/Render Files")
        let file = root.appendingPathComponent("render/a.mov")
        try write("x", at: file)
        let location = location(root: root, policy: .siblingOfRoot)
        let deleter = deleter()

        let plan = await deleter.plan(entries: [entry(in: root, "render")], in: location)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.unsafeReservoir])

        // A hand-built plan must fail at stage time as well, and leave everything where it was.
        let forged = DeletionPlan(
            location: location, items: [PlannedItem(url: root.appendingPathComponent("render"), allocatedBytes: 10)],
            rejected: []
        )
        do {
            _ = try await deleter.stage(forged)
            XCTFail("stage must refuse a reservoir inside a project bundle")
        } catch let error as DeletionError {
            guard case .unsafeReservoirLocation = error else { return XCTFail("wrong error: \(error)") }
        }
        XCTAssertTrue(exists(file))
        XCTAssertTrue(pendingFolders(in: bundle).isEmpty)
        XCTAssertTrue(pendingFolders(in: root).isEmpty)
    }

    func testExplicitReservoirOutsideBundleStagesUndoesAndCommits() async throws {
        let bundle = try makeFolder("Library.fcpbundle")
        let root = try makeFolder("Library.fcpbundle/Render Files")
        let reservoir = try makeFolder("Reservoir")
        let file = root.appendingPathComponent("render/a.mov")
        try write("x", at: file)
        let location = location(root: root, policy: .explicit(reservoir))
        let deleter = deleter()

        let plan = await deleter.plan(entries: [entry(in: root, "render")], in: location)
        XCTAssertEqual(plan.items.count, 1)
        let receipt = try await deleter.stage(plan)
        XCTAssertFalse(exists(file))
        XCTAssertEqual(receipt.pendingURL.deletingLastPathComponent().standardizedFileURL, reservoir.standardizedFileURL)
        XCTAssertTrue(pendingFolders(in: bundle).isEmpty, "nothing may be created inside the bundle")

        try await deleter.undo(receipt)
        XCTAssertTrue(exists(file))

        let second = try await deleter.stage(await deleter.plan(entries: [entry(in: root, "render")], in: location))
        try await deleter.commit(second)
        XCTAssertFalse(exists(file))
        XCTAssertTrue(pendingFolders(in: reservoir).isEmpty)
        XCTAssertTrue(pendingFolders(in: bundle).isEmpty)
    }

    // MARK: - Unusable explicit folders

    func testExplicitReservoirInsideProjectBundleIsRefused() async throws {
        let root = try makeFolder("Cache")
        let bundleFolder = try makeFolder("Library.fcpbundle/Scratch")
        try write("x", at: root.appendingPathComponent("render/a.bin"))

        let reasons = await rejectionReasons(root: root, policy: .explicit(bundleFolder))
        XCTAssertEqual(reasons, [.unsafeReservoir])
    }

    func testExplicitReservoirInsideProjectNamedFolderIsRefused() async throws {
        let root = try makeFolder("Cache")
        let project = try makeFolder("Edit.prproj/Previews")
        try write("x", at: root.appendingPathComponent("render/a.bin"))

        let reasons = await rejectionReasons(root: root, policy: .explicit(project))
        XCTAssertEqual(reasons, [.unsafeReservoir])
    }

    func testExplicitReservoirMustExist() async throws {
        let root = try makeFolder("Cache")
        try write("x", at: root.appendingPathComponent("render/a.bin"))

        let reasons = await rejectionReasons(root: root, policy: .explicit(base.appendingPathComponent("DoesNotExist")))
        XCTAssertEqual(reasons, [.unsafeReservoir])
    }

    func testExplicitReservoirThroughASymlinkResolvesToTheRealFolder() async throws {
        let root = try makeFolder("Cache")
        let realFolder = try makeFolder("Real")
        let link = base.appendingPathComponent("Link")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: realFolder)
        try write("x", at: root.appendingPathComponent("render/a.bin"))

        let plan = await deleter().plan(
            entries: [entry(in: root, "render")], in: location(root: root, policy: .explicit(link))
        )
        XCTAssertEqual(plan.items.count, 1)
    }

    func testExplicitReservoirInsideTheCacheRootIsRefused() async throws {
        let root = try makeFolder("Cache")
        let inside = try makeFolder("Cache/Holding")
        try write("x", at: root.appendingPathComponent("render/a.bin"))

        let atRoot = await rejectionReasons(root: root, policy: .explicit(root))
        let belowRoot = await rejectionReasons(root: root, policy: .explicit(inside))
        XCTAssertEqual(atRoot, [.unsafeReservoir])
        XCTAssertEqual(belowRoot, [.unsafeReservoir])
    }

    // MARK: - Recovery and purge never look inside a bundle

    func testRecoverAndPurgeIgnoreReservoirsInsideProjectBundle() async throws {
        let bundle = try makeFolder("Library.fcpbundle")
        let root = try makeFolder("Library.fcpbundle/Render Files")
        let stray = try makeFolder("Library.fcpbundle/\(UndoReservoir.prefix)\(UUID().uuidString)")
        try write("x", at: stray.appendingPathComponent("0-render"))
        let location = location(root: root, policy: .siblingOfRoot)
        let deleter = deleter()

        let orphans = await deleter.recoverPending(in: [location])
        XCTAssertTrue(orphans.isEmpty)
        let report = await deleter.purgeStaleReservoirs(
            in: location, olderThan: .seconds(0), now: Date().addingTimeInterval(3600)
        ) { _ in true }
        XCTAssertTrue(report.purged.isEmpty)
        XCTAssertTrue(exists(stray), "a folder inside a project bundle is never touched")
        XCTAssertTrue(exists(bundle))
    }

    // MARK: - Plain caches keep working

    func testSiblingPolicyStillUsesTheParentOfTheRoot() async throws {
        let userData = try makeFolder("User Data")
        let root = try makeFolder("User Data/Cache")
        try write("x", at: root.appendingPathComponent("effect/a.bin"))
        let location = location(root: root, policy: .siblingOfRoot)
        let deleter = deleter()

        let plan = await deleter.plan(entries: [entry(in: root, "effect")], in: location)
        let receipt = try await deleter.stage(plan)
        XCTAssertEqual(receipt.pendingURL.deletingLastPathComponent().standardizedFileURL, userData.standardizedFileURL)
        try await deleter.undo(receipt)
    }
}
