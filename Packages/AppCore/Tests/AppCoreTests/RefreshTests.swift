import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

/// Lets a test hold one scan in flight until it decides to release it.
private actor Gate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?
    private var hasEntered = false
    private var isOpen = false

    func pass() async {
        hasEntered = true
        entered?.resume()
        entered = nil
        if isOpen { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func waitUntilEntered() async {
        if hasEntered { return }
        await withCheckedContinuation { entered = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

/// A provider whose next scan result is set by the test; scan number `gatedCall` waits on `gate` first.
private final class ScriptedProvider: CacheProvider, @unchecked Sendable {
    let id = "scripted"
    let displayName = "Scripted"
    let location: CacheLocation
    let gate = Gate()
    private let lock = NSLock()
    private var outcome: Result<ProviderScan, Error>
    private var calls = 0
    private let gatedCall: Int?

    init(root: URL, first: ProviderScan, gatedCall: Int? = nil) {
        location = CacheLocation(rootURL: root, appBundleID: nil, displayName: "Scripted")
        outcome = .success(first)
        self.gatedCall = gatedCall
    }

    func set(_ scan: ProviderScan) { lock.lock(); outcome = .success(scan); lock.unlock() }
    func fail(_ error: Error) { lock.lock(); outcome = .failure(error); lock.unlock() }

    func scan() async throws -> ProviderScan {
        lock.lock()
        calls += 1
        let call = calls
        let result = outcome
        lock.unlock()
        if call == gatedCall { await gate.pass() }
        return try result.get()
    }

    func safety(ofCacheItemNamed name: String) -> CacheSafety { CapCutCachePolicy.safety(ofItemNamed: name) }
}

private struct Fail: Error {}

@MainActor
final class RefreshTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/RefreshTests-never-created/Cache")
    /// Journal for the service under test: a temporary folder, never `~/Library/Logs`.
    private let journalFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("RefreshTests-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() {
        try? FileManager.default.removeItem(at: journalFolder)
        super.tearDown()
    }

    private func makeService() -> CleaningService {
        CleaningService(deleter: SafeDeleter(
            journal: DeletionJournal(fileURL: journalFolder.appendingPathComponent("deletions.jsonl"))
        ))
    }

    private func category(_ name: String, _ bytes: Int64) -> CacheCategory {
        CacheCategory(
            url: root.appendingPathComponent(name), name: name, allocatedBytes: bytes, fileCount: 1,
            safety: CapCutCachePolicy.safety(ofItemNamed: name), summary: ""
        )
    }

    private func scan(_ items: [(String, Int64)]) -> ProviderScan {
        ProviderScan(categories: items.map { category($0.0, $0.1) }, projects: [])
    }

    private func makeModel(_ provider: ScriptedProvider) -> CleaningViewModel {
        CleaningViewModel(
            provider: provider, service: makeService(), runningChecker: NothingRunning(),
            diskSpaceProvider: FakeDisk()
        )
    }

    private func names(_ categories: [CacheCategory]) -> [String] { categories.map(\.name).sorted() }

    // MARK: - Selection

    func testRefreshKeepsTheUsersCheckboxChoices() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300), ("prerender", 100), ("music", 50)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        model.toggle(try XCTUnwrap(model.cleanableCategories.first { $0.name == "effect" }))
        XCTAssertEqual(names(model.selectedCategories), ["music", "prerender"])

        provider.set(scan([("effect", 320), ("prerender", 90), ("music", 50)]))
        await model.refresh(reason: .fileSystemChange)

        XCTAssertEqual(model.cleanableCategories.first { $0.name == "prerender" }?.allocatedBytes, 90, "new sizes are shown")
        XCTAssertEqual(names(model.selectedCategories), ["music", "prerender"], "the unchecked folder stays unchecked")
        XCTAssertEqual(model.selectedBytes, 140)
    }

    func testRefreshSelectsAFolderThatAppearedButNotOneTheUserUnchecked() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300), ("prerender", 100)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        model.toggle(try XCTUnwrap(model.cleanableCategories.first { $0.name == "prerender" }))

        provider.set(scan([("effect", 300), ("prerender", 100), ("music", 40)]))
        await model.refresh(reason: .fileSystemChange)

        XCTAssertEqual(names(model.selectedCategories), ["effect", "music"])
    }

    func testRefreshDropsSelectionOfAFolderThatDisappearedAndKeepsItGoneIfItReturnsUnchecked() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300), ("music", 40)]))
        let model = makeModel(provider)
        await model.panelDidAppear()

        provider.set(scan([("effect", 300)]))
        await model.refresh(reason: .fileSystemChange)
        XCTAssertEqual(names(model.selectedCategories), ["effect"])

        provider.set(scan([("effect", 300), ("music", 40)]))
        await model.refresh(reason: .fileSystemChange)
        XCTAssertEqual(names(model.selectedCategories), ["effect", "music"], "a returning folder counts as new")
    }

    func testRescanStillResetsSelectionToEverythingSafe() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300), ("prerender", 100)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        model.toggle(try XCTUnwrap(model.cleanableCategories.first { $0.name == "effect" }))

        await model.rescan()

        XCTAssertEqual(names(model.selectedCategories), ["effect", "prerender"])
    }

    // MARK: - UI state

    func testRefreshKeepsAnOpenConfirmationAndPreview() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300), ("prerender", 100)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        await model.showPreview()
        model.requestClean()
        XCTAssertNotNil(model.preview)
        XCTAssertTrue(model.isConfirming)

        provider.set(scan([("effect", 310), ("prerender", 100)]))
        await model.refresh(reason: .fileSystemChange)

        XCTAssertTrue(model.isConfirming)
        XCTAssertNotNil(model.preview)
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.state, .ready)
    }

    func testAFolderThatAppearsUnderAnOpenConfirmationIsNotSelected() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        model.requestClean()
        XCTAssertTrue(model.isConfirming)
        let confirmedBytes = model.selectedBytes

        provider.set(scan([("effect", 300), ("music", 700)]))
        await model.refresh(reason: .fileSystemChange)

        XCTAssertTrue(model.isConfirming)
        XCTAssertEqual(model.selectedBytes, confirmedBytes, "the confirmed amount never grows by itself")
        XCTAssertEqual(names(model.cleanableCategories), ["effect", "music"], "the new folder is listed, unchecked")
    }

    func testRefreshOfAnUnchangedScanDoesNotReplaceTheResult() async throws {
        let same = scan([("effect", 300)])
        let provider = ScriptedProvider(root: root, first: same)
        let model = makeModel(provider)
        await model.panelDidAppear()
        let selectionBefore = model.selection

        await model.refresh(reason: .manual)

        XCTAssertEqual(model.scanResult, same)
        XCTAssertEqual(model.selection, selectionBefore)
    }

    func testRefreshMovesBetweenReadyAndEmpty() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]))
        let model = makeModel(provider)
        await model.panelDidAppear()
        XCTAssertEqual(model.state, .ready)

        provider.set(scan([("effect", 0)]))
        await model.refresh(reason: .fileSystemChange)
        XCTAssertEqual(model.state, .empty)

        provider.set(scan([("effect", 20)]))
        await model.refresh(reason: .fileSystemChange)
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(names(model.selectedCategories), ["effect"])
    }

    // MARK: - Errors

    func testRefreshKeepsTheScreenOnATransientError() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]))
        let model = makeModel(provider)
        await model.panelDidAppear()

        provider.fail(Fail())
        await model.refresh(reason: .fileSystemChange)

        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(names(model.selectedCategories), ["effect"])
    }

    func testRefreshShowsNotFoundWhenTheCacheFolderIsGone() async throws {
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]))
        let model = makeModel(provider)
        await model.panelDidAppear()

        provider.fail(CapCutScannerError.cacheDirectoryNotFound(root))
        await model.refresh(reason: .fileSystemChange)

        XCTAssertEqual(model.state, .notFound)
        XCTAssertNil(model.scanResult)
        XCTAssertTrue(model.selection.isEmpty)
    }

    // MARK: - Races

    func testAResultOvertakenByARescanIsDropped() async throws {
        // Call 1 = panelDidAppear's scan, call 2 = the refresh (held), call 3 = the rescan.
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]), gatedCall: 2)
        let model = makeModel(provider)
        await model.panelDidAppear()

        let refresh = Task { await model.refresh(reason: .fileSystemChange) }
        await provider.gate.waitUntilEntered()
        provider.set(scan([("effect", 999)]))
        await model.rescan()
        XCTAssertEqual(model.cleanableBytes, 999)

        provider.set(scan([("effect", 1)]))
        await provider.gate.open()
        await refresh.value

        XCTAssertEqual(model.cleanableBytes, 999, "the older refresh must not overwrite the newer rescan")
    }

    func testRefreshIsSkippedWhileARescanRuns() async throws {
        // Call 1 = panelDidAppear's scan, held; a refresh requested meanwhile must not start another scan.
        let provider = ScriptedProvider(root: root, first: scan([("effect", 300)]), gatedCall: 1)
        let model = makeModel(provider)

        let appear = Task { await model.panelDidAppear() }
        await provider.gate.waitUntilEntered()
        XCTAssertTrue(model.isScanning)
        await model.refresh(reason: .manual)
        await provider.gate.open()
        await appear.value

        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.cleanableBytes, 300)
    }
}
