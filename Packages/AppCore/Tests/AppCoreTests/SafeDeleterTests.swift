import XCTest
@testable import AppCore

private struct FakeRunningApps: RunningAppChecking {
    let running: Set<String>
    func isRunning(bundleID: String) -> Bool { running.contains(bundleID) }
}

/// Everything lives under a fresh temporary folder; no real user path is ever touched.
private struct Sandbox {
    let base: URL
    var userData: URL { base.appendingPathComponent("User Data", isDirectory: true) }
    var cache: URL { userData.appendingPathComponent("Cache", isDirectory: true) }
    var journalURL: URL { base.appendingPathComponent("logs/deletions.jsonl") }
    let bundleID = "test.fake.app"

    var location: CacheLocation { CacheLocation(rootURL: cache, appBundleID: bundleID, displayName: "Fake Cache") }

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SafeDeleterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    @discardableResult
    func write(_ text: String, at relative: String, under root: URL? = nil) throws -> URL {
        let url = (root ?? cache).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func entry(_ url: URL, bytes: Int64 = 10) -> CacheEntry {
        CacheEntry(url: url, allocatedBytes: bytes, fileCount: 1)
    }

    func deleter(running: Set<String> = [], journal: URL? = nil) -> SafeDeleter {
        SafeDeleter(
            runningChecker: FakeRunningApps(running: running),
            journal: DeletionJournal(fileURL: journal ?? journalURL)
        )
    }

    /// Relative path → file content for everything below `root`, for before/after comparisons.
    func snapshot(_ root: URL) -> [String: String] {
        var result: [String: String] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return result }
        for case let url as URL in walker {
            let relative = String(url.path.dropFirst(root.path.count))
            let isDirectory = (try? url.resourceValues(forKeys: Set(keys)).isDirectory) ?? false
            result[relative] = isDirectory ? "<dir>" : (try? String(contentsOf: url, encoding: .utf8)) ?? "<unreadable>"
        }
        return result
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func pendingFolders() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []
        return names.filter { $0.hasPrefix(".pending-") }.map { userData.appendingPathComponent($0) }
    }

    /// Removes only the temporary folder this sandbox created.
    func cleanUp() { try? FileManager.default.removeItem(at: base) }
}

final class SafeDeleterTests: XCTestCase {
    private func makeSandbox() throws -> Sandbox {
        let sandbox = try Sandbox()
        addTeardownBlock { sandbox.cleanUp() }
        return sandbox
    }

    private func rejectionReasons(
        _ sandbox: Sandbox, _ urls: [URL], running: Set<String> = []
    ) async -> [RejectionReason] {
        let plan = await sandbox.deleter(running: running)
            .plan(entries: urls.map { sandbox.entry($0) }, in: sandbox.location)
        return plan.rejected.map(\.reason)
    }

    // MARK: Happy path

    func testPlanDoesNotChangeFileSystem() async throws {
        let sandbox = try makeSandbox()
        try sandbox.write("a", at: "one/a.bin")
        let two = try sandbox.write("b", at: "two.bin")
        let before = sandbox.snapshot(sandbox.userData)

        let plan = await sandbox.deleter().plan(
            entries: [sandbox.entry(sandbox.cache.appendingPathComponent("one"), bytes: 5), sandbox.entry(two, bytes: 7)],
            in: sandbox.location
        )

        XCTAssertEqual(plan.items.count, 2)
        XCTAssertEqual(plan.totalBytes, 12)
        XCTAssertTrue(plan.rejected.isEmpty)
        XCTAssertEqual(before, sandbox.snapshot(sandbox.userData))
        XCTAssertTrue(sandbox.pendingFolders().isEmpty)
    }

    func testStageMovesItemsIntoPendingNextToRoot() async throws {
        let sandbox = try makeSandbox()
        let file = try sandbox.write("payload", at: "one/a.bin")
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(file.deletingLastPathComponent())], in: sandbox.location)

        let receipt = try await deleter.stage(plan)

        XCTAssertFalse(sandbox.exists(file.deletingLastPathComponent()))
        XCTAssertEqual(receipt.status, .pending)
        XCTAssertEqual(receipt.pendingURL.deletingLastPathComponent().path, sandbox.userData.path)
        XCTAssertTrue(receipt.pendingURL.lastPathComponent.hasPrefix(".pending-"))
        let staged = try XCTUnwrap(receipt.items.first)
        XCTAssertEqual(try String(contentsOf: staged.stagedURL.appendingPathComponent("a.bin"), encoding: .utf8), "payload")
        XCTAssertTrue(sandbox.exists(sandbox.cache), "cache root must survive")
    }

    func testUndoRestoresEverythingWithContents() async throws {
        let sandbox = try makeSandbox()
        try sandbox.write("alpha", at: "one/a.bin")
        try sandbox.write("beta", at: "one/deep/b.bin")
        try sandbox.write("gamma", at: "two.bin")
        let before = sandbox.snapshot(sandbox.cache)
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(
            entries: [
                sandbox.entry(sandbox.cache.appendingPathComponent("one")),
                sandbox.entry(sandbox.cache.appendingPathComponent("two.bin")),
            ],
            in: sandbox.location
        )
        let receipt = try await deleter.stage(plan)
        XCTAssertNotEqual(sandbox.snapshot(sandbox.cache), before)

        try await deleter.undo(receipt)

        XCTAssertEqual(sandbox.snapshot(sandbox.cache), before)
        XCTAssertTrue(sandbox.pendingFolders().isEmpty)
        let status = await deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .restored)
    }

    func testUndoRefusesToOverwriteNewData() async throws {
        let sandbox = try makeSandbox()
        let file = try sandbox.write("old", at: "a.bin")
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(file)], in: sandbox.location)
        let receipt = try await deleter.stage(plan)
        try sandbox.write("new", at: "a.bin")

        do {
            try await deleter.undo(receipt)
            XCTFail("expected restoreConflict")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .restoreConflict(file))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new")
    }

    func testCommitDeletesOnlyPendingAndLeavesRest() async throws {
        let sandbox = try makeSandbox()
        let doomed = try sandbox.write("x", at: "doomed/x.bin")
        let kept = try sandbox.write("keep", at: "kept/k.bin")
        let projectsFile = try sandbox.write("meta", at: "Projects/p.json", under: sandbox.userData)
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(doomed.deletingLastPathComponent())], in: sandbox.location)
        let receipt = try await deleter.stage(plan)

        try await deleter.commit(receipt)

        XCTAssertFalse(sandbox.exists(receipt.pendingURL))
        XCTAssertFalse(sandbox.exists(doomed.deletingLastPathComponent()))
        XCTAssertTrue(sandbox.exists(kept))
        XCTAssertTrue(sandbox.exists(projectsFile))
        XCTAssertTrue(sandbox.exists(sandbox.cache))
        let status = await deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .committed)
        do {
            try await deleter.undo(receipt)
            XCTFail("undo after commit must fail")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .invalidState(receipt.id, .committed))
        }
    }

    func testCommitIgnoresForgedReceipt() async throws {
        let sandbox = try makeSandbox()
        let victim = try sandbox.write("precious", at: "Projects/p.json", under: sandbox.userData)
        let forged = DeletionReceipt(
            id: UUID(), date: Date(), location: sandbox.location, items: [],
            pendingURL: victim.deletingLastPathComponent(), status: .pending
        )
        let deleter = sandbox.deleter()

        do {
            try await deleter.commit(forged)
            XCTFail("expected unknownReceipt")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .unknownReceipt(forged.id))
        }
        XCTAssertTrue(sandbox.exists(victim))
    }

    // MARK: Rejections (rules 1-5)

    func testRejectsPathOutsideRoot() async throws {
        let sandbox = try makeSandbox()
        let outside = try sandbox.write("x", at: "Other/o.bin", under: sandbox.base)
        let reasons = await rejectionReasons(sandbox, [outside])
        XCTAssertEqual(reasons, [.outsideWhitelist])
        XCTAssertTrue(sandbox.exists(outside))
    }

    func testRejectsRootItself() async throws {
        let sandbox = try makeSandbox()
        try sandbox.write("x", at: "a.bin")
        let reasons = await rejectionReasons(sandbox, [sandbox.cache])
        XCTAssertEqual(reasons, [.isRoot])
    }

    func testSiblingWithSharedStringPrefixIsOutside() async throws {
        let sandbox = try makeSandbox()
        let sibling = try sandbox.write("x", at: "Cache2/a.bin", under: sandbox.userData)
        let reasons = await rejectionReasons(sandbox, [sibling, sibling.deletingLastPathComponent()])
        XCTAssertEqual(reasons, [.outsideWhitelist, .outsideWhitelist])
        XCTAssertTrue(sandbox.exists(sibling))
    }

    func testRejectsSymlinkItemAndNeverTouchesTarget() async throws {
        let sandbox = try makeSandbox()
        let target = try sandbox.write("precious", at: "Elsewhere/t.bin", under: sandbox.base)
        let link = sandbox.cache.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target.deletingLastPathComponent())
        let deleter = sandbox.deleter()

        let plan = await deleter.plan(entries: [sandbox.entry(link)], in: sandbox.location)
        XCTAssertEqual(plan.rejected.map(\.reason), [.isSymlink])
        XCTAssertTrue(plan.items.isEmpty)

        // A forged plan must be refused at stage time too.
        let forged = DeletionPlan(location: sandbox.location, items: [PlannedItem(url: link, allocatedBytes: 1)], rejected: [])
        do {
            _ = try await deleter.stage(forged)
            XCTFail("expected planRejected")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .planRejected(link, .isSymlink))
        }
        XCTAssertTrue(sandbox.exists(target))
    }

    func testRejectsItemReachedThroughSymlinkedDirectoryOutsideRoot() async throws {
        let sandbox = try makeSandbox()
        let target = try sandbox.write("precious", at: "Elsewhere/t.bin", under: sandbox.base)
        let linkedDir = sandbox.cache.appendingPathComponent("dirlink")
        try FileManager.default.createSymbolicLink(at: linkedDir, withDestinationURL: target.deletingLastPathComponent())

        let reasons = await rejectionReasons(sandbox, [linkedDir.appendingPathComponent("t.bin")])
        XCTAssertEqual(reasons, [.outsideWhitelist])
        XCTAssertTrue(sandbox.exists(target))
    }

    func testRejectsProjectsFolder() async throws {
        let sandbox = try makeSandbox()
        let inCache = try sandbox.write("{}", at: "Projects/p.json")
        let reasons = await rejectionReasons(sandbox, [inCache.deletingLastPathComponent(), inCache])
        XCTAssertEqual(reasons, [.protectedName, .protectedName])
        XCTAssertTrue(sandbox.exists(inCache))
    }

    func testRejectsProjectAndSourceFilesInsideCache() async throws {
        let sandbox = try makeSandbox()
        let names = ["clip.mov", "CLIP.MP4", "take.mkv", "edit.prproj", "grade.drp", "timeline.draft", "draft_content.json"]
        let urls = try names.map { try sandbox.write("x", at: "sub/\($0)") }
        let reasons = await rejectionReasons(sandbox, urls)
        XCTAssertEqual(reasons, Array(repeating: .protectedName, count: names.count))
        urls.forEach { XCTAssertTrue(sandbox.exists($0)) }
    }

    func testRejectsMissingItem() async throws {
        let sandbox = try makeSandbox()
        let reasons = await rejectionReasons(sandbox, [sandbox.cache.appendingPathComponent("ghost")])
        XCTAssertEqual(reasons, [.missing])
    }

    func testRejectsDotDotInPath() async throws {
        let sandbox = try makeSandbox()
        let outside = try sandbox.write("x", at: "Other/o.bin", under: sandbox.base)
        try sandbox.write("y", at: "sub/s.bin")
        let traversal = sandbox.cache.appendingPathComponent("../../Other/o.bin")
        let sneaky = sandbox.cache.appendingPathComponent("sub/../sub/s.bin")

        let reasons = await rejectionReasons(sandbox, [traversal, sneaky])

        XCTAssertEqual(reasons, [.outsideWhitelist, .outsideWhitelist])
        XCTAssertTrue(sandbox.exists(outside))
    }

    func testRunningAppRejectsEverythingAndBlocksStage() async throws {
        let sandbox = try makeSandbox()
        let a = try sandbox.write("a", at: "a.bin")
        let b = try sandbox.write("b", at: "b.bin")
        let idle = sandbox.deleter()
        let validPlan = await idle.plan(entries: [sandbox.entry(a)], in: sandbox.location)
        let busy = sandbox.deleter(running: [sandbox.bundleID])

        let plan = await busy.plan(entries: [sandbox.entry(a), sandbox.entry(b)], in: sandbox.location)
        XCTAssertEqual(plan.rejected.map(\.reason), [.appRunning, .appRunning])
        XCTAssertTrue(plan.items.isEmpty)

        do {
            _ = try await busy.stage(validPlan)
            XCTFail("stage must refuse while the app runs")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .planRejected(a, .appRunning))
        }
        XCTAssertTrue(sandbox.exists(a) && sandbox.exists(b))
        XCTAssertTrue(sandbox.pendingFolders().isEmpty)
    }

    /// Documented alpha behaviour: a cache folder the user cannot write to is left exactly as it was.
    func testReadOnlyCacheFailsToStageAndLeavesEverythingInPlace() async throws {
        let sandbox = try makeSandbox()
        let file = try sandbox.write("keep", at: "one/a.bin")
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(file.deletingLastPathComponent())], in: sandbox.location)
        let before = sandbox.snapshot(sandbox.cache)

        // A folder without write permission cannot have entries renamed out of it.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sandbox.cache.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sandbox.cache.path) }

        do {
            _ = try await deleter.stage(plan)
            XCTFail("stage must fail on a read-only cache")
        } catch let error as DeletionError {
            // Every item was skipped, so nothing at all was staged.
            guard case .nothingStaged(let skipped) = error else { return XCTFail("unexpected \(error)") }
            XCTAssertEqual(skipped.map(\.url), [file.deletingLastPathComponent()])
        }
        XCTAssertEqual(sandbox.snapshot(sandbox.cache), before, "nothing may be lost or moved")
        XCTAssertTrue(sandbox.pendingFolders().isEmpty, "no empty .pending folder left behind")
        let errors = DeletionJournal(fileURL: sandbox.journalURL).readEvents().filter { $0.operation == .error }
        XCTAssertEqual(errors.count, 1)
    }

    func testNestedAndDuplicateEntriesCollapseToOutermost() async throws {
        let sandbox = try makeSandbox()
        let inner = try sandbox.write("x", at: "outer/inner/x.bin")
        let outer = sandbox.cache.appendingPathComponent("outer")
        let plan = await sandbox.deleter().plan(
            entries: [sandbox.entry(inner), sandbox.entry(outer), sandbox.entry(outer)], in: sandbox.location
        )
        XCTAssertEqual(plan.items.map(\.url), [outer])
    }

    // MARK: Auto-commit

    func testScheduledCommitFiresAfterWindow() async throws {
        let sandbox = try makeSandbox()
        let file = try sandbox.write("x", at: "a.bin")
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(file)], in: sandbox.location)

        let receipt = try await deleter.stageAndScheduleCommit(plan: plan, undoWindow: .milliseconds(100))
        XCTAssertTrue(sandbox.exists(receipt.pendingURL), "still undoable inside the window")
        await deleter.awaitScheduledCommit(of: receipt)

        XCTAssertFalse(sandbox.exists(receipt.pendingURL))
        XCTAssertFalse(sandbox.exists(file))
        let status = await deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .committed)
    }

    func testUndoCancelsScheduledCommit() async throws {
        let sandbox = try makeSandbox()
        let file = try sandbox.write("keep me", at: "a.bin")
        let deleter = sandbox.deleter()
        let plan = await deleter.plan(entries: [sandbox.entry(file)], in: sandbox.location)

        let receipt = try await deleter.stageAndScheduleCommit(plan: plan, undoWindow: .milliseconds(100))
        try await deleter.undo(receipt)
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep me")
        let status = await deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .restored)
    }

    // MARK: Journal

    func testJournalRecordsEveryOperation() async throws {
        let sandbox = try makeSandbox()
        let a = try sandbox.write("a", at: "a.bin")
        let b = try sandbox.write("b", at: "b.bin")
        let video = try sandbox.write("v", at: "v.mov")
        let deleter = sandbox.deleter()

        let plan = await deleter.plan(entries: [sandbox.entry(a), sandbox.entry(b), sandbox.entry(video)], in: sandbox.location)
        let undone = try await deleter.stage(plan)
        try await deleter.undo(undone)
        let committed = try await deleter.stage(plan)
        try await deleter.commit(committed)

        let events = DeletionJournal(fileURL: sandbox.journalURL).readEvents()
        XCTAssertEqual(events.map(\.operation), [.plan, .reject, .stage, .undo, .stage, .commit])
        XCTAssertEqual(events[1].detail, RejectionReason.protectedName.rawValue)
        XCTAssertEqual(events[1].paths, [video.path])
        XCTAssertEqual(events[2].receiptID, undone.id)
        XCTAssertEqual(Set(events[2].paths), [a.path, b.path])
        XCTAssertEqual(events[5].receiptID, committed.id)
        XCTAssertTrue(events.allSatisfy { $0.location == "Fake Cache" })
    }

    func testJournalWriteFailureDoesNotBreakDeletion() async throws {
        let sandbox = try makeSandbox()
        // A regular file where the journal's parent folder should be makes every write fail.
        let blocker = try sandbox.write("not a folder", at: "blocker", under: sandbox.base)
        let brokenJournal = blocker.appendingPathComponent("deletions.jsonl")
        let file = try sandbox.write("x", at: "a.bin")
        let deleter = sandbox.deleter(journal: brokenJournal)

        let plan = await deleter.plan(entries: [sandbox.entry(file)], in: sandbox.location)
        let receipt = try await deleter.stage(plan)
        try await deleter.commit(receipt)

        XCTAssertFalse(sandbox.exists(file))
        XCTAssertFalse(sandbox.exists(receipt.pendingURL))
        XCTAssertTrue(DeletionJournal(fileURL: brokenJournal).readEvents().isEmpty)
    }

    // MARK: Recovery

    func testRecoverPendingFindsOrphanedFolderWithoutDeletingIt() async throws {
        let sandbox = try makeSandbox()
        let orphan = sandbox.userData.appendingPathComponent(".pending-\(UUID().uuidString)", isDirectory: true)
        let leftover = try sandbox.write("left", at: "0-old/x.bin", under: orphan)
        let unrelated = try sandbox.write("n", at: ".pending-notes.txt", under: sandbox.userData)
        let deleter = sandbox.deleter()

        let liveFile = try sandbox.write("y", at: "live.bin")
        let plan = await deleter.plan(entries: [sandbox.entry(liveFile)], in: sandbox.location)
        let live = try await deleter.stage(plan)
        let orphans = await deleter.recoverPending(in: [sandbox.location])

        // Compare real paths: the temp folder may be reached via /var or /private/var.
        XCTAssertEqual(orphans.map { $0.pendingURL.resolvingSymlinksInPath().path }, [orphan.resolvingSymlinksInPath().path])
        XCTAssertEqual(orphans.first?.items.map(\.lastPathComponent), ["0-old"])
        XCTAssertTrue(sandbox.exists(leftover), "recovery reports, it never deletes")
        XCTAssertTrue(sandbox.exists(unrelated))
        XCTAssertTrue(sandbox.exists(live.pendingURL), "folders owned by a live receipt are not orphans")
    }
}
