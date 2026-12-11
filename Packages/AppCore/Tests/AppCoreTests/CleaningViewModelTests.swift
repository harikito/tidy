import XCTest
@testable import AppCore

// MARK: - Test doubles

private final class FakeApp: RunningAppChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var running: Bool
    init(running: Bool = false) { self.running = running }
    func setRunning(_ value: Bool) { lock.lock(); running = value; lock.unlock() }
    func isRunning(bundleID: String) -> Bool { lock.lock(); defer { lock.unlock() }; return running }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

private final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

/// Provider that returns a canned scan or error; never touches the disk.
private struct StubProvider: CacheProvider {
    let id = "stub"
    let displayName = "CapCut"
    let location: CacheLocation
    let counter = ScanCounter()
    let outcome: @Sendable () throws -> ProviderScan

    func scan() async throws -> ProviderScan {
        counter.increment()
        return try outcome()
    }

    func safety(ofCacheItemNamed name: String) -> CacheSafety { CapCutCachePolicy.safety(ofItemNamed: name) }
}

/// Canned scans, kept outside the main-actor test class so `@Sendable` stubs can build them.
private enum Scans {
    static func category(_ name: String, _ bytes: Int64, root: URL) -> CacheCategory {
        CacheCategory(
            url: root.appendingPathComponent(name), name: name, allocatedBytes: bytes, fileCount: 1,
            safety: CapCutCachePolicy.safety(ofItemNamed: name),
            summary: CapCutCachePolicy.summary(ofItemNamed: name),
            note: CapCutCachePolicy.note(ofItemNamed: name)
        )
    }

    static func standard(root: URL) -> ProviderScan {
        ProviderScan(
            categories: [
                category("effect", 300, root: root),
                category("prerender", 100, root: root),
                category("ressdk_db", 70, root: root),
                category("cloudDraft", 50, root: root),
                category("music", 0, root: root),
            ],
            projects: [
                ProjectInfo(
                    name: "0726", url: root.appendingPathComponent("../Projects/0726"),
                    lastModified: Date(timeIntervalSince1970: 1_800_000_000 - 10 * 86_400), allocatedBytes: 1_628_000
                ),
            ]
        )
    }
}

@MainActor
final class CleaningViewModelTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CleaningViewModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.resolvingSymlinksInPath()
    }

    private func category(_ name: String, _ bytes: Int64, root: URL) -> CacheCategory {
        Scans.category(name, bytes, root: root)
    }

    private func makeStubModel(
        app: FakeApp = FakeApp(), outcome: @escaping @Sendable (URL) throws -> ProviderScan
    ) throws -> (CleaningViewModel, StubProvider) {
        let base = try tempFolder()
        let root = base.appendingPathComponent("Cache")
        let location = CacheLocation(rootURL: root, appBundleID: "test.fake.app", displayName: "CapCut")
        let provider = StubProvider(location: location) { try outcome(root) }
        let deleter = SafeDeleter(runningChecker: app, journal: DeletionJournal(fileURL: base.appendingPathComponent("log.jsonl")))
        let fixedNow = now
        let model = CleaningViewModel(
            provider: provider, service: CleaningService(deleter: deleter), runningChecker: app,
            diskSpaceProvider: FakeDisk(), now: { fixedNow }
        )
        return (model, provider)
    }

    // MARK: Selection and totals

    func testInitialSelectionChecksOnlyNonEmptySafeCategories() async throws {
        let (model, _) = try makeStubModel { Scans.standard(root: $0) }
        await model.panelDidAppear()

        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.cleanableCategories.map(\.name), ["effect", "prerender"])
        XCTAssertEqual(model.selectedCategories.map(\.name), ["effect", "prerender"])
        XCTAssertEqual(model.selectedBytes, 400)
        XCTAssertEqual(model.cleanableText, "Можно освободить 400 Б")
        XCTAssertEqual(model.selectedSizeText, "400 Б")
        XCTAssertEqual(model.confirmShortText, "Удалить 400 Б?")
        XCTAssertEqual(model.untouchedCategories.map(\.name), ["ressdk_db", "cloudDraft"])
        XCTAssertEqual(model.untouchedTitle, "Не трогаем: 2 · 120 Б")
        XCTAssertEqual(model.hiddenEmptyCount, 1)
        XCTAssertEqual(model.cleanableCategories.first?.note, "будет скачано заново")
        XCTAssertTrue(model.canClean)
    }

    func testUncheckingRecalculatesTotalAndUnsafeCannotBeSelected() async throws {
        let (model, _) = try makeStubModel { Scans.standard(root: $0) }
        await model.panelDidAppear()
        let effect = try XCTUnwrap(model.cleanableCategories.first { $0.name == "effect" })
        let cloudDraft = try XCTUnwrap(model.untouchedCategories.first { $0.name == "cloudDraft" })

        model.toggle(effect)
        XCTAssertEqual(model.selectedBytes, 100)
        XCTAssertEqual(model.selectedText, "Выбрано 100 Б")

        model.toggle(cloudDraft)
        XCTAssertFalse(model.isSelected(cloudDraft))
        XCTAssertEqual(model.selectedBytes, 100)

        model.toggle(effect)
        XCTAssertEqual(model.selectedBytes, 400)
    }

    func testToggleSelectAllClearsThenChecksEveryCleanableCategory() async throws {
        let (model, _) = try makeStubModel { Scans.standard(root: $0) }
        await model.panelDidAppear()
        let all = model.cleanableBytes
        XCTAssertTrue(model.areAllCleanableSelected)

        model.toggleSelectAll()
        XCTAssertEqual(model.selectedBytes, 0)
        XCTAssertFalse(model.areAllCleanableSelected)

        model.toggle(try XCTUnwrap(model.cleanableCategories.first))
        model.toggleSelectAll()
        XCTAssertEqual(model.selectedBytes, all)
        XCTAssertTrue(model.untouchedCategories.allSatisfy { !model.isSelected($0) })
    }

    func testCleanDisabledWithEmptySelection() async throws {
        let (model, _) = try makeStubModel { Scans.standard(root: $0) }
        await model.panelDidAppear()
        model.cleanableCategories.forEach { model.toggle($0) }

        XCTAssertFalse(model.canClean)
        XCTAssertFalse(model.canPreview)
        XCTAssertEqual(model.cleanDisabledReason, "Выберите, что очистить")
        model.requestClean()
        XCTAssertFalse(model.isConfirming)
    }

    func testCleanDisabledWhileAppRunningAndRecheckedOnPanelOpen() async throws {
        let app = FakeApp(running: true)
        let (model, _) = try makeStubModel(app: app) { Scans.standard(root: $0) }
        await model.panelDidAppear()

        XCTAssertTrue(model.isAppRunning)
        XCTAssertFalse(model.canClean)
        XCTAssertEqual(model.cleanDisabledReason, "Закройте CapCut, чтобы очистить кеш")
        model.requestClean()
        XCTAssertFalse(model.isConfirming)

        app.setRunning(false)
        await model.panelDidAppear()
        XCTAssertFalse(model.isAppRunning)
        XCTAssertTrue(model.canClean)
    }

    // MARK: Scan lifecycle and states

    func testScanRunsOnceAndRefreshRescans() async throws {
        let (model, provider) = try makeStubModel { Scans.standard(root: $0) }
        XCTAssertEqual(model.state, .loading)
        await model.panelDidAppear()
        await model.panelDidAppear()
        XCTAssertEqual(provider.counter.count, 1, "result is cached for the app's lifetime")

        await model.rescan()
        XCTAssertEqual(provider.counter.count, 2)
    }

    func testRescanRequestedDuringScanRunsAgain() async throws {
        // Undo right after a clean: its rescan arrives while the post-clean scan is still running.
        let (model, provider) = try makeStubModel { root in
            Thread.sleep(forTimeInterval: 0.1)
            return Scans.standard(root: root)
        }
        async let first: Void = model.rescan()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(model.isScanning)
        await model.rescan()
        await first
        XCTAssertEqual(provider.counter.count, 2, "the late request is not dropped")
        XCTAssertFalse(model.isScanning)
    }

    func testPermissionErrorsShowNoAccess() async throws {
        let errors: [Error] = [
            CocoaError(.fileReadNoPermission),
            NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
            NSError(domain: NSCocoaErrorDomain, code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]),
        ]
        for error in errors {
            let (model, _) = try makeStubModel { _ in throw error }
            await model.panelDidAppear()
            XCTAssertEqual(model.state, .noAccess, "\(error)")
            XCTAssertFalse(model.canClean)
        }
    }

    func testMissingCacheShowsNotFoundAndOtherErrorsShowFailure() async throws {
        let (missing, _) = try makeStubModel { throw CapCutScannerError.cacheDirectoryNotFound($0) }
        await missing.panelDidAppear()
        XCTAssertEqual(missing.state, .notFound)

        let (broken, _) = try makeStubModel { _ in throw CapCutScannerError.unsafeCacheLocation(URL(fileURLWithPath: "/x")) }
        await broken.panelDidAppear()
        guard case .failed = broken.state else { return XCTFail("expected failed, got \(broken.state)") }
    }

    func testAllEmptyCategoriesShowEmptyState() async throws {
        let (model, _) = try makeStubModel { root in
            ProviderScan(categories: [Scans.category("prerender", 0, root: root)], projects: [])
        }
        await model.panelDidAppear()
        XCTAssertEqual(model.state, .empty)
        XCTAssertFalse(model.canClean)
    }

    func testDiskSpaceAndProjectRows() async throws {
        let (model, _) = try makeStubModel { Scans.standard(root: $0) }
        await model.panelDidAppear()
        XCTAssertEqual(model.diskSpace?.text, "Свободно 250,0 ГБ из 1,0 ТБ")
        XCTAssertEqual(model.projectRows.map(\.name), ["0726"])
        XCTAssertEqual(model.projectRows.first?.ageText, "не открывался 10 дней")
        XCTAssertEqual(model.projectRows.first?.sizeText, "1,6 МБ")
    }

    // MARK: Disk-backed flow (temporary fixture only)

    private struct Fixture {
        let model: CleaningViewModel
        let deleter: SafeDeleter
        let app: FakeApp
        let cache: URL
        let userData: URL

        func exists(_ relative: String) -> Bool {
            FileManager.default.fileExists(atPath: cache.appendingPathComponent(relative).path)
        }

        func pendingFolders() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []).filter { $0.hasPrefix(".pending-") }
        }
    }

    private func makeFixture(
        undoWindow: Duration, tick: Duration = .milliseconds(100), freedNotice: Duration = .seconds(4),
        restoredNotice: Duration = .milliseconds(1500), rewind: Duration = .milliseconds(5)
    ) throws -> Fixture {
        let base = try tempFolder()
        let userData = base.appendingPathComponent("User Data", isDirectory: true)
        let cache = userData.appendingPathComponent("Cache", isDirectory: true)
        for (relative, size) in [("prerender/a.bin", 4_000), ("effect/pack/e.bin", 9_000), ("cloudDraft/c.json", 10)] {
            let url = cache.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: size).write(to: url)
        }
        let project = userData.appendingPathComponent("Projects/com.lveditor.draft/ProjA/draft_info.json")
        try FileManager.default.createDirectory(at: project.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project)

        let app = FakeApp()
        let deleter = SafeDeleter(runningChecker: app, journal: DeletionJournal(fileURL: base.appendingPathComponent("log.jsonl")))
        let model = CleaningViewModel(
            provider: CapCutProvider(userDataURL: userData, bundleID: "test.fake.app"),
            service: CleaningService(deleter: deleter),
            runningChecker: app,
            diskSpaceProvider: FakeDisk(),
            undoWindow: undoWindow,
            tickInterval: tick,
            progressMinimumDuration: 0.05,
            freedNoticeDuration: freedNotice,
            restoredNoticeDuration: restoredNotice,
            undoRewindDuration: rewind
        )
        return Fixture(model: model, deleter: deleter, app: app, cache: cache, userData: userData)
    }

    func testPreviewListsPlanAndChangesNothing() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()

        await f.model.showPreview()

        let preview = try XCTUnwrap(f.model.preview)
        XCTAssertEqual(Set(preview.items.map(\.url.lastPathComponent)), ["prerender", "effect"])
        XCTAssertNotNil(f.model.previewTitle)
        XCTAssertTrue(f.exists("prerender/a.bin") && f.exists("effect/pack/e.bin") && f.exists("cloudDraft/c.json"))
        XCTAssertTrue(f.pendingFolders().isEmpty)
        f.model.hidePreview()
        XCTAssertNil(f.model.preview)
    }

    func testConfirmWithoutRequestDoesNothing() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()

        await f.model.confirmClean()

        XCTAssertNil(f.model.undoBanner)
        XCTAssertTrue(f.exists("prerender/a.bin"))
        XCTAssertTrue(f.pendingFolders().isEmpty)
    }

    func testCleanShowsBannerAndUndoRestoresEverything() async throws {
        let f = try makeFixture(undoWindow: .seconds(3))
        await f.model.panelDidAppear()
        let selected = f.model.selectedBytes

        f.model.requestClean()
        XCTAssertTrue(f.model.isConfirming)
        await f.model.confirmClean()

        let banner = try XCTUnwrap(f.model.undoBanner)
        XCTAssertEqual(banner.freedBytes, selected)
        XCTAssertEqual(f.model.cleaningProgress?.stage, .done, "bar filled before the undo window starts")
        XCTAssertEqual(f.model.cleaningProgress?.fraction, 1)
        XCTAssertEqual(banner.secondsRemaining, 3)
        XCTAssertFalse(f.exists("prerender") || f.exists("effect"))
        XCTAssertTrue(f.exists("cloudDraft/c.json"))
        XCTAssertFalse(f.model.canClean, "no second clean during the undo window")
        XCTAssertTrue(f.model.isBusy, "panels must stay open during the undo window")

        await f.model.undo()
        XCTAssertFalse(f.model.isBusy)
        XCTAssertNil(f.model.cleaningProgress)

        XCTAssertNil(f.model.undoBanner)
        XCTAssertNil(f.model.undoTask)
        XCTAssertEqual(f.model.restoredNotice?.bytes, selected)
        XCTAssertNil(f.model.message)
        XCTAssertEqual(try Data(contentsOf: f.cache.appendingPathComponent("effect/pack/e.bin")).count, 9_000)
        XCTAssertTrue(f.exists("prerender/a.bin"))
        XCTAssertTrue(f.pendingFolders().isEmpty)
        XCTAssertEqual(f.model.selectedBytes, selected, "rescanned after undo")
    }

    func testUndoWindowExpiresThenCommits() async throws {
        let f = try makeFixture(undoWindow: .milliseconds(300))
        await f.model.panelDidAppear()
        f.model.requestClean()
        await f.model.confirmClean()
        let receipt = try XCTUnwrap(f.model.activeReceipt)
        XCTAssertEqual(f.model.undoBanner?.secondsRemaining, 1)

        await f.model.undoTask?.value
        await f.deleter.awaitScheduledCommit(of: receipt)

        XCTAssertNil(f.model.undoBanner)
        XCTAssertNil(f.model.activeReceipt)
        let status = await f.deleter.receipt(for: receipt.id)?.status
        XCTAssertEqual(status, .committed)
        XCTAssertTrue(f.pendingFolders().isEmpty)
        XCTAssertFalse(f.exists("prerender") || f.exists("effect"))
        XCTAssertTrue(f.exists("cloudDraft/c.json"))
    }

    func testFreedAmountShownAfterFinalDeletionThenHidden() async throws {
        let f = try makeFixture(undoWindow: .milliseconds(200), freedNotice: .milliseconds(300))
        await f.model.panelDidAppear()
        let selected = f.model.selectedBytes
        f.model.requestClean()
        await f.model.confirmClean()
        XCTAssertNil(f.model.freedNotice, "nothing shown during the undo window")
        let receipt = try XCTUnwrap(f.model.activeReceipt)
        await f.model.undoTask?.value
        await f.deleter.awaitScheduledCommit(of: receipt)

        let notice = try await waitFor { f.model.freedNotice }
        XCTAssertEqual(notice.bytes, selected)
        XCTAssertEqual(notice.text, SizeFormatter.freedString(fromBytes: selected))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(f.model.freedNotice, "hidden again after a few seconds")
    }

    func testUndoneCleanShowsNoFreedAmount() async throws {
        let f = try makeFixture(undoWindow: .seconds(5), freedNotice: .milliseconds(300))
        await f.model.panelDidAppear()
        f.model.requestClean()
        await f.model.confirmClean()
        await f.model.undo()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(f.model.freedNotice)
    }

    /// Polls the main actor until `value` is non-nil (events arrive through an async stream).
    private func waitFor<T>(_ value: () -> T?, timeout: Duration = .seconds(2)) async throws -> T {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if let found = value() { return found }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try XCTUnwrap(value())
    }

    // MARK: Gesture path

    func testGestureCleanStillGoesThroughUndoWindow() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        XCTAssertTrue(f.model.canCleanByGesture)
        await f.model.cleanFromGesture()
        XCTAssertNotNil(f.model.undoBanner, "staged, not deleted: the undo window is open")
        XCTAssertEqual(f.pendingFolders().count, 1)
        XCTAssertFalse(f.model.canCleanByGesture, "no second gesture during the undo window")
        await f.model.undo()
        XCTAssertTrue(f.exists("prerender/a.bin") && f.exists("effect/pack/e.bin"))
        XCTAssertTrue(f.pendingFolders().isEmpty)
    }

    func testRowGestureCleansOnlyThatCategory() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        let prerender = try XCTUnwrap(f.model.selectedCategories.first { $0.name == "prerender" })
        await f.model.cleanFromGesture(only: prerender)
        XCTAssertFalse(f.exists("prerender"))
        XCTAssertTrue(f.exists("effect/pack/e.bin"), "other selected categories stay")
        XCTAssertEqual(f.model.undoBanner?.freedBytes, prerender.allocatedBytes)
        await f.model.undo()
        XCTAssertTrue(f.exists("prerender/a.bin"))
    }

    func testRowGestureRefusesProtectedAndUnselectedCategories() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        let cloudDraft = try XCTUnwrap(f.model.untouchedCategories.first { $0.name == "cloudDraft" })
        await f.model.cleanFromGesture(only: cloudDraft)
        XCTAssertNil(f.model.undoBanner)
        XCTAssertTrue(f.exists("cloudDraft/c.json"))

        let effect = try XCTUnwrap(f.model.selectedCategories.first { $0.name == "effect" })
        f.model.toggle(effect)
        await f.model.cleanFromGesture(only: effect)
        XCTAssertNil(f.model.undoBanner, "unchecked categories are not cleaned by a gesture either")
        XCTAssertTrue(f.exists("effect/pack/e.bin"))
        XCTAssertTrue(f.pendingFolders().isEmpty)
    }

    func testGestureBlockedWhileAppRunning() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        f.app.setRunning(true)
        await f.model.panelDidAppear()
        XCTAssertFalse(f.model.canCleanByGesture)
        await f.model.cleanFromGesture()
        XCTAssertNil(f.model.undoBanner)
        XCTAssertEqual(f.model.message, "Закройте CapCut, чтобы очистить кеш")
        XCTAssertTrue(f.exists("prerender/a.bin"))
    }

    // MARK: Undo window as the single source of truth

    func testStageFollowsTheCleanFromCardToSuccessAndBack() async throws {
        let f = try makeFixture(undoWindow: .seconds(5), restoredNotice: .milliseconds(120))
        await f.model.panelDidAppear()
        XCTAssertEqual(f.model.cleaningStage.stage, .card)
        await f.model.cleanFromGesture()
        XCTAssertEqual(f.model.cleaningStage.stage, .success)
        XCTAssertTrue(f.model.canUndo)
        await f.model.undo()
        XCTAssertEqual(f.model.cleaningStage.stage, .restored)
        XCTAssertEqual(f.model.restoredNotice?.text, "Возвращено \(SizeFormatter.string(fromBytes: f.model.selectedBytes))")
        let back = try await waitFor { f.model.restoredNotice == nil ? true : nil }
        XCTAssertTrue(back)
        XCTAssertEqual(f.model.cleaningStage.stage, .card)
    }

    func testCountdownComesFromTheRealDeadline() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        XCTAssertNil(f.model.undoRemaining)
        await f.model.cleanFromGesture()
        let first = try XCTUnwrap(f.model.undoRemaining)
        XCTAssertEqual(f.model.undoCountdown?.total, 5)
        XCTAssertLessThanOrEqual(first, 5)
        XCTAssertGreaterThan(first, 4.5)
        try await Task.sleep(for: .milliseconds(300))
        let second = try XCTUnwrap(f.model.undoRemaining)
        XCTAssertLessThan(second, first - 0.25, "it really counts down")
        await f.model.undo()
        XCTAssertNil(f.model.undoRemaining)
    }

    func testSecondUndoPressIsIgnored() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        await f.model.cleanFromGesture()
        async let first: Void = f.model.undo()
        async let second: Void = f.model.undo()
        _ = await (first, second)
        XCTAssertEqual(f.model.cleaningStage.stage, .restored)
        XCTAssertTrue(f.pendingFolders().isEmpty)
        XCTAssertTrue(f.exists("prerender/a.bin") && f.exists("effect/pack/e.bin"))
        await f.model.undo()
        XCTAssertEqual(f.model.cleaningStage.stage, .restored, "nothing left to undo")
    }

    func testUndoAfterTheWindowClosedIsIgnored() async throws {
        let f = try makeFixture(undoWindow: .milliseconds(200))
        await f.model.panelDidAppear()
        await f.model.cleanFromGesture()
        let receipt = try XCTUnwrap(f.model.activeReceipt)
        await f.model.undoTask?.value
        await f.deleter.awaitScheduledCommit(of: receipt)
        XCTAssertFalse(f.model.canUndo)
        XCTAssertEqual(f.model.cleaningStage.stage, .card)
        await f.model.undo()
        XCTAssertFalse(f.exists("prerender"), "the commit stays committed")
        XCTAssertNil(f.model.restoredNotice)
    }

    func testClosingAndReopeningThePanelMidUndoWindowKeepsTheStage() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        await f.model.cleanFromGesture()
        f.model.panelDidClose()
        f.model.spaceDidChange()
        XCTAssertEqual(f.model.cleaningStage.stage, .success)
        XCTAssertTrue(f.model.canUndo)
        await f.model.undo()
        XCTAssertEqual(f.model.cleaningStage.stage, .restored)
    }

    func testDragStagesAreDroppedWhenThePanelCloses() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        f.model.gestureDragBegan()
        XCTAssertEqual(f.model.cleaningStage.stage, .dragging)
        f.model.panelDidClose()
        XCTAssertEqual(f.model.cleaningStage.stage, .card)
    }

    func testUndoRefusedWhileAppRunning() async throws {
        let f = try makeFixture(undoWindow: .seconds(30))
        await f.model.panelDidAppear()
        f.model.requestClean()
        await f.model.confirmClean()

        f.app.setRunning(true)
        await f.model.undo()

        XCTAssertEqual(f.model.message, "Закройте CapCut, чтобы отменить")
        XCTAssertNotNil(f.model.undoBanner)
        XCTAssertFalse(f.exists("prerender"))

        f.app.setRunning(false)
        await f.model.undo()
        XCTAssertTrue(f.exists("prerender/a.bin"))
    }

    func testRunningAppDetectedBetweenRequestAndConfirmBlocksClean() async throws {
        let f = try makeFixture(undoWindow: .seconds(5))
        await f.model.panelDidAppear()
        f.model.requestClean()
        f.app.setRunning(true)

        await f.model.confirmClean()

        XCTAssertNil(f.model.undoBanner)
        XCTAssertEqual(f.model.message, "Закройте CapCut, чтобы очистить кеш")
        XCTAssertTrue(f.exists("prerender/a.bin") && f.exists("effect/pack/e.bin"))
    }
}

final class CleaningProgressTextTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    func testTexts() {
        XCTAssertEqual(CleaningProgress(stage: .freeing, fraction: 0.35, totalBytes: 432_000_000).text, "Освобождено 151 МБ из 432 МБ")
        XCTAssertEqual(CleaningProgress(stage: .done, fraction: 1, totalBytes: 432_000_000).text, "Готово: освобождено 432 МБ")
        XCTAssertEqual(CleaningProgress(stage: .cancelled, fraction: 0.2, totalBytes: 10).text, "Отменено, всё на месте")
        let failed = CleaningProgress(stage: .failed("Закройте CapCut"), fraction: 0.4, totalBytes: 10)
        XCTAssertTrue(failed.isFailure)
        XCTAssertEqual(failed.text, "Закройте CapCut")
    }

    func testClampsAndZeroTotal() {
        XCTAssertEqual(CleaningProgress(stage: .freeing, fraction: 3, totalBytes: 100).fraction, 1)
        XCTAssertEqual(CleaningProgress(stage: .freeing, fraction: 0.5, totalBytes: 0).freedBytes, 0)
    }
}
