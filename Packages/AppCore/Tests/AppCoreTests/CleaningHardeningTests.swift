import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

/// Error handling of the cleaning engine: locked and missing items, partial commits, the root allowlist,
/// symlink-safe moves, metadata-preserving undo and the stale reservoir purge.
/// Everything lives under a fresh temporary folder; no real user path is ever touched.
final class CleaningHardeningTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private var base = URL(fileURLWithPath: NSTemporaryDirectory())
    private var userData: URL { base.appendingPathComponent("User Data", isDirectory: true) }
    private var cache: URL { userData.appendingPathComponent("Cache", isDirectory: true) }
    private var journalURL: URL { base.appendingPathComponent("logs/deletions.jsonl") }
    private var location: CacheLocation { CacheLocation(rootURL: cache, appBundleID: "test.fake.app", displayName: "Fake") }
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("CleaningHardeningTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Clear the immutable flags the tests set, then remove only this test's temporary folder.
        if let walker = fileManager.enumerator(at: base, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { try? fileManager.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        }
        try? fileManager.removeItem(at: base)
    }

    // MARK: - Helpers

    private func deleter(allowlist: CacheRootAllowlist = .standard) -> SafeDeleter {
        SafeDeleter(runningChecker: NothingRunning(), journal: DeletionJournal(fileURL: journalURL), allowlist: allowlist)
    }

    @discardableResult
    private func write(_ text: String, at relative: String) throws -> URL {
        let url = cache.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func folder(_ name: String) -> URL { cache.appendingPathComponent(name, isDirectory: true) }

    private func entry(_ name: String, bytes: Int64) -> CacheEntry {
        CacheEntry(url: folder(name), allocatedBytes: bytes, fileCount: 1)
    }

    private func lock(_ url: URL) throws {
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: url.path)
    }

    private func exists(_ url: URL) -> Bool { (try? fileManager.attributesOfItem(atPath: url.path)) != nil }

    private func pendingFolders() -> [URL] {
        ((try? fileManager.contentsOfDirectory(atPath: userData.path)) ?? [])
            .filter { $0.hasPrefix(".pending-") }.map { userData.appendingPathComponent($0) }
    }

    /// Reservoir names are UUIDs, so names compare paths without `/private/var` vs `/var` spelling noise.
    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

    private func journal() -> [DeletionJournal.Event] { DeletionJournal(fileURL: journalURL).readEvents() }

    // MARK: - Locked and missing items at stage time

    func testLockedItemIsSkippedAndTheRestIsStaged() async throws {
        try write("a", at: "effect/a.bin")
        try write("b", at: "image/b.bin")
        try lock(folder("image"))
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 100), entry("image", bytes: 40)], in: location)
        XCTAssertEqual(plan.items.count, 2)

        let receipt = try await deleter.stage(plan)

        XCTAssertEqual(receipt.items.map(\.originalURL), [folder("effect")])
        XCTAssertEqual(receipt.skipped.map(\.url), [folder("image")])
        XCTAssertEqual(receipt.totalBytes, 100, "freed bytes count only what really moved")
        XCTAssertFalse(exists(folder("effect")))
        XCTAssertTrue(exists(folder("image").appendingPathComponent("b.bin")), "the locked item stays in place")
        XCTAssertEqual(journal().filter { $0.operation == .skip }.flatMap(\.paths), [folder("image").path])
    }

    func testItemThatVanishedAfterPlanningIsSkipped() async throws {
        try write("a", at: "effect/a.bin")
        let gone = try write("m", at: "music/m.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 10), entry("music", bytes: 30)], in: location)

        // The app clears its own cache folder between the dry run and the stage.
        try fileManager.removeItem(at: gone.deletingLastPathComponent())

        let receipt = try await deleter.stage(plan)
        XCTAssertEqual(receipt.items.map(\.originalURL), [folder("effect")])
        XCTAssertEqual(receipt.skipped.map(\.reason), [RejectionReason.missing.rawValue])
        XCTAssertEqual(receipt.totalBytes, 10)
    }

    func testStageWithEveryItemGoneChangesNothing() async throws {
        let file = try write("m", at: "music/m.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("music", bytes: 30)], in: location)
        try fileManager.removeItem(at: file.deletingLastPathComponent())

        do {
            _ = try await deleter.stage(plan)
            XCTFail("nothing could be staged")
        } catch DeletionError.nothingStaged(let skipped) {
            XCTAssertEqual(skipped.map(\.url), [folder("music")])
        }
        XCTAssertTrue(pendingFolders().isEmpty, "no reservoir is created when nothing can move")
    }

    func testUndoAfterPartialStageRestoresOnlyWhatMoved() async throws {
        try write("a", at: "effect/a.bin")
        try write("b", at: "image/b.bin")
        try lock(folder("image"))
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 1), entry("image", bytes: 1)], in: location)
        let receipt = try await deleter.stage(plan)

        try await deleter.undo(receipt)

        XCTAssertEqual(try String(contentsOf: folder("effect").appendingPathComponent("a.bin"), encoding: .utf8), "a")
        XCTAssertEqual(try String(contentsOf: folder("image").appendingPathComponent("b.bin"), encoding: .utf8), "b")
        XCTAssertTrue(pendingFolders().isEmpty)
    }

    // MARK: - Commit

    func testCommitRemovesWhatItCanAndReportsOnlyRealFreedBytes() async throws {
        try write("a", at: "effect/a.bin")
        let stuck = try write(String(repeating: "x", count: 64 * 1024), at: "image/stuck.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 100), entry("image", bytes: 70_000)], in: location)
        let receipt = try await deleter.stage(plan)
        let stagedImage = try XCTUnwrap(receipt.items.first { $0.originalURL == folder("image") }?.stagedURL)
        try lock(stagedImage.appendingPathComponent(stuck.lastPathComponent))

        do {
            try await deleter.commit(receipt)
            XCTFail("commit must report the item it could not remove")
        } catch DeletionError.commitFailed {}

        let status = await deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .failed)
        XCTAssertFalse(exists(receipt.items[0].stagedURL), "the unlocked item is gone")
        XCTAssertTrue(exists(stagedImage), "the locked item stays in the reservoir")
        XCTAssertTrue(exists(receipt.pendingURL), "the reservoir is kept for a later purge")

        let error = try XCTUnwrap(journal().last { $0.operation == .error })
        let freed = try XCTUnwrap(error.bytes)
        XCTAssertGreaterThanOrEqual(freed, 100)
        XCTAssertLessThan(freed, receipt.totalBytes, "the locked file's bytes are not counted as freed")
    }

    func testCommitOfAnItemThatVanishedCountsNoBytes() async throws {
        try write("a", at: "effect/a.bin")
        try write("b", at: "image/b.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 100), entry("image", bytes: 40)], in: location)
        let receipt = try await deleter.stage(plan)
        try fileManager.removeItem(at: receipt.items[1].stagedURL)

        try await deleter.commit(receipt)

        XCTAssertEqual(journal().last { $0.operation == .commit }?.bytes, 100)
        XCTAssertTrue(pendingFolders().isEmpty)
    }

    // MARK: - Undo keeps metadata

    func testUndoRestoresPermissionsDatesAndExtendedAttributes() async throws {
        let file = try write("payload", at: "effect/a.bin")
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try fileManager.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: file.path)
        let xattrName = "com.example.test"
        let xattrValue = Array("tag".utf8)
        XCTAssertEqual(setxattr(file.path, xattrName, xattrValue, xattrValue.count, 0, 0), 0)

        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 7)], in: location)
        let receipt = try await deleter.stage(plan)
        try await deleter.undo(receipt)

        let attributes = try fileManager.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
        XCTAssertEqual(attributes[.modificationDate] as? Date, date)
        var buffer = [UInt8](repeating: 0, count: 16)
        let length = getxattr(file.path, xattrName, &buffer, buffer.count, 0, 0)
        XCTAssertEqual(Array(buffer.prefix(max(0, length))), xattrValue)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "payload")
    }

    // MARK: - Root allowlist

    func testRootOutsideTheAllowlistIsRefusedEverywhere() async throws {
        try write("a", at: "effect/a.bin")
        let narrow = CacheRootAllowlist(rules: [.exactly(base.appendingPathComponent("Other/Cache"))])
        let deleter = deleter(allowlist: narrow)

        let plan = await deleter.plan(entries: [entry("effect", bytes: 1)], in: location)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.outsideWhitelist])

        let forged = DeletionPlan(location: location, items: [PlannedItem(url: folder("effect"), allocatedBytes: 1)], rejected: [])
        do {
            _ = try await deleter.stage(forged)
            XCTFail("a forged plan for a root off the allowlist must be refused")
        } catch DeletionError.invalidLocation {}
        XCTAssertTrue(exists(folder("effect")))
    }

    func testAllowlistRules() throws {
        let allowed = base.appendingPathComponent("Allowed", isDirectory: true)
        let target = allowed.appendingPathComponent("Cache", isDirectory: true)
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        let link = base.appendingPathComponent("link-to-cache")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertTrue(CacheRootAllowlist(rules: [.exactly(target)]).permits(target))
        XCTAssertTrue(CacheRootAllowlist(rules: [.exactly(target)]).permits(link), "checked after resolving symlinks")
        XCTAssertFalse(CacheRootAllowlist(rules: [.exactly(target)]).permits(allowed))
        XCTAssertTrue(CacheRootAllowlist(rules: [.inside(allowed)]).permits(target))
        XCTAssertFalse(CacheRootAllowlist(rules: [.inside(allowed)]).permits(allowed), "never the folder itself")
        XCTAssertFalse(CacheRootAllowlist(rules: [.inside(allowed)]).permits(target.appendingPathComponent("../../x")))
        XCTAssertFalse(CacheRootAllowlist(rules: [.inside(URL(fileURLWithPath: "/"))]).permits(target), "too broad")
        XCTAssertFalse(CacheRootAllowlist.standard.permits(fileManager.homeDirectoryForCurrentUser))
    }

    // MARK: - Symlink-safe moves

    func testSafeRenameNeverOverwrites() throws {
        let source = try write("new", at: "a.bin")
        let destination = try write("old", at: "b.bin")
        XCTAssertThrowsError(try SafeRename.move(source, to: destination))
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "old")
        XCTAssertTrue(exists(source))
    }

    func testSafeRenameMovesASymlinkItselfNotItsTarget() throws {
        let target = try write("t", at: "real/t.bin")
        let link = cache.appendingPathComponent("link")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target.deletingLastPathComponent())
        let destination = cache.appendingPathComponent("moved-link")

        try SafeRename.move(link, to: destination)

        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: destination.path), target.deletingLastPathComponent().path)
        XCTAssertTrue(exists(target), "the link target is untouched")
    }

    // MARK: - Stale reservoir purge

    private func makeReservoir(children: [String: String]) throws -> URL {
        let url = userData.appendingPathComponent(".pending-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        for (name, text) in children {
            let child = url.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: child, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: child.appendingPathComponent("f.bin"))
        }
        return url
    }

    private let later = Date().addingTimeInterval(3600)
    private let onlyCacheNames: @Sendable (String) -> Bool = { ["effect", "image"].contains($0) }

    func testOldReservoirIsPurged() async throws {
        let reservoir = try makeReservoir(children: ["0-effect": "a", "1-image": "b"])
        let report = await deleter().purgeStaleReservoirs(
            in: location, olderThan: .seconds(600), now: later, allowsItemNamed: onlyCacheNames
        )
        XCTAssertEqual(names(report.purged), [reservoir.lastPathComponent])
        XCTAssertTrue(report.kept.isEmpty)
        XCTAssertGreaterThan(report.freedBytes, 0)
        XCTAssertFalse(exists(reservoir))
        XCTAssertEqual(journal().filter { $0.operation == .purge }.count, 1)
    }

    func testRecentReservoirIsLeftForItsUndoWindow() async throws {
        let reservoir = try makeReservoir(children: ["0-effect": "a"])
        let report = await deleter().purgeStaleReservoirs(in: location, olderThan: .seconds(600), allowsItemNamed: onlyCacheNames)
        XCTAssertEqual(report, ReservoirPurgeReport())
        XCTAssertTrue(exists(reservoir))
    }

    func testReservoirWithForeignContentIsKept() async throws {
        let unknownName = try makeReservoir(children: ["0-Projects": "project"])
        let badPattern = try makeReservoir(children: ["effect": "a"])
        let report = await deleter().purgeStaleReservoirs(
            in: location, olderThan: .seconds(600), now: later, allowsItemNamed: onlyCacheNames
        )
        XCTAssertEqual(Set(names(report.kept)), [unknownName.lastPathComponent, badPattern.lastPathComponent])
        XCTAssertTrue(report.purged.isEmpty)
        XCTAssertTrue(exists(unknownName.appendingPathComponent("0-Projects/f.bin")))
        XCTAssertTrue(exists(badPattern.appendingPathComponent("effect/f.bin")))
    }

    func testSymlinkPosingAsReservoirIsNotFollowed() async throws {
        let victim = base.appendingPathComponent("victim", isDirectory: true)
        try fileManager.createDirectory(at: victim.appendingPathComponent("0-effect"), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: victim.appendingPathComponent("0-effect/f.bin"))
        let link = userData.appendingPathComponent(".pending-\(UUID().uuidString)")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: victim)

        let report = await deleter().purgeStaleReservoirs(
            in: location, olderThan: .seconds(0), now: later, allowsItemNamed: onlyCacheNames
        )
        XCTAssertEqual(names(report.kept), [link.lastPathComponent])
        XCTAssertTrue(exists(victim.appendingPathComponent("0-effect/f.bin")))
    }

    func testReservoirOfALiveReceiptIsNeverPurged() async throws {
        try write("a", at: "effect/a.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("effect", bytes: 1)], in: location)
        let receipt = try await deleter.stage(plan)

        let report = await deleter.purgeStaleReservoirs(
            in: location, olderThan: .seconds(0), now: later, allowsItemNamed: onlyCacheNames
        )
        XCTAssertTrue(report.purged.isEmpty)
        try await deleter.undo(receipt)
        XCTAssertTrue(exists(folder("effect").appendingPathComponent("a.bin")))
    }

    func testIncompleteCommitIsFinishedByALaterPurge() async throws {
        let stuck = try write("x", at: "image/stuck.bin")
        let deleter = deleter()
        let plan = await deleter.plan(entries: [entry("image", bytes: 1)], in: location)
        let receipt = try await deleter.stage(plan)
        let lockedFile = receipt.items[0].stagedURL.appendingPathComponent(stuck.lastPathComponent)
        try lock(lockedFile)
        do { try await deleter.commit(receipt) } catch DeletionError.commitFailed {}

        try fileManager.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
        let report = await deleter.purgeStaleReservoirs(
            in: location, olderThan: .seconds(600), now: later, allowsItemNamed: onlyCacheNames
        )
        XCTAssertEqual(names(report.purged), [receipt.pendingURL.lastPathComponent])
        XCTAssertTrue(pendingFolders().isEmpty)
    }

    // MARK: - Presentation

    @MainActor
    func testSkippedTextSummarisesWhatStayed() {
        XCTAssertNil(CleaningViewModel.skippedText([]))
        let text = CleaningViewModel.skippedText([SkippedItem(url: folder("image"), allocatedBytes: 0, reason: "busy")])
        XCTAssertEqual(text?.hasPrefix("Пропущено 1"), true)
    }
}
