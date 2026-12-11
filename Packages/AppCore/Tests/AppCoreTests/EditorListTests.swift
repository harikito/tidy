import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

/// The editor list shown above the menu bar panel. Everything lives under a temporary home folder: a fake
/// CapCut `User Data` and fake Adobe folders.
@MainActor
final class EditorListTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private var home = URL(fileURLWithPath: NSTemporaryDirectory())
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("EditorListTests-\(UUID().uuidString)")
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

    private func makeCoordinator(adobe: Bool = true) -> CleaningCoordinator {
        let registry = ProviderRegistry.builtIn(capCutUserDataURL: userData, adobeHomeURL: adobe ? home : nil)
        let log = home.appendingPathComponent("log.jsonl")
        return CleaningCoordinator(registry: registry) {
            CleaningViewModel(
                provider: $0,
                service: CleaningService(deleter: SafeDeleter(runningChecker: NothingRunning(), journal: DeletionJournal(fileURL: log))),
                runningChecker: NothingRunning(), diskSpaceProvider: FakeDisk()
            )
        }
    }

    func testBuiltInAddsAdobeOnlyWhenAHomeIsGiven() throws {
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa")
        try write("Library/Caches/Adobe/After Effects/26.0/Disk Cache - Mac.noindex/f.bin")
        XCTAssertEqual(ProviderRegistry.builtIn(capCutUserDataURL: userData).providers.map(\.id), ["capcut"])
        XCTAssertEqual(
            ProviderRegistry.builtIn(capCutUserDataURL: userData, adobeHomeURL: home).providers.map(\.id),
            ["capcut", "adobe-media", "adobe-ae-26.0"]
        )
    }

    func testSingleEditorHasNoChoice() {
        let coordinator = makeCoordinator(adobe: false)
        XCTAssertFalse(coordinator.hasChoice)
        XCTAssertEqual(coordinator.editorRows.map(\.id), ["capcut"])
    }

    func testListShowsEveryEditorAndMarksTheFirstActive() throws {
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa")
        let coordinator = makeCoordinator()
        XCTAssertTrue(coordinator.hasChoice)
        XCTAssertEqual(coordinator.editorRows.map(\.id), ["capcut", "adobe-media"])
        XCTAssertEqual(coordinator.editorRows.map(\.isActive), [true, false])
        XCTAssertEqual(coordinator.editorRows.map(\.status), [.checking, .checking])
    }

    func testPrepareAllScansEditorsThatWereNotOpened() async throws {
        try write("CapCut/User Data/Cache/effect/e.bin", bytes: 8192)
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa", bytes: 20_000)
        try write("Library/Application Support/Adobe/Common/Plug-ins/p.plugin", bytes: 50_000)
        let coordinator = makeCoordinator()

        await coordinator.prepareAll()

        let rows = coordinator.editorRows
        XCTAssertEqual(rows.map(\.status), [.ready, .ready])
        XCTAssertGreaterThan(rows[1].cleanableBytes, 0)
        XCTAssertEqual(rows[1].detail, SizeFormatter.string(fromBytes: rows[1].cleanableBytes))
        // The protected plug-in folder never counts towards what can be freed.
        XCTAssertLessThan(rows[1].cleanableBytes, 50_000)
        XCTAssertEqual(coordinator.totalCleanableBytes, rows.reduce(0) { $0 + $1.cleanableBytes })
    }

    func testMissingEditorShowsNotFound() async throws {
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa")
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        let capCut = try XCTUnwrap(coordinator.editorRows.first { $0.id == "capcut" })
        XCTAssertEqual(capCut.status, .notFound)
        XCTAssertEqual(capCut.detail, "Не найден")
        XCTAssertEqual(capCut.cleanableBytes, 0)
    }

    func testSelectingAnEditorSwitchesTheActiveRow() throws {
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa")
        let coordinator = makeCoordinator()
        XCTAssertTrue(coordinator.select(providerID: "adobe-media"))
        XCTAssertEqual(coordinator.activeModel.provider.id, "adobe-media")
        XCTAssertEqual(coordinator.editorRows.map(\.isActive), [false, true])
        XCTAssertFalse(coordinator.select(providerID: "nope"))
        XCTAssertEqual(coordinator.activeModel.provider.id, "adobe-media")
    }

    func testPrepareAllDoesNotRescanWhatIsAlreadyScanned() async throws {
        try write("CapCut/User Data/Cache/effect/e.bin")
        let coordinator = makeCoordinator(adobe: false)
        await coordinator.prepareAll()
        let first = coordinator.activeModel.scanResult
        try write("CapCut/User Data/Cache/music/m.bin", bytes: 99_999)
        await coordinator.prepareAll()
        XCTAssertEqual(coordinator.activeModel.scanResult, first)
    }
}
