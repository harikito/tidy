import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 1, totalBytes: 2) }
}

private final class CountingProvider: CacheProvider, @unchecked Sendable {
    let id = "counting"
    let displayName = "Counting"
    let location: CacheLocation
    private let lock = NSLock()
    private var count = 0

    init(root: URL) { location = CacheLocation(rootURL: root, appBundleID: nil, displayName: "Counting") }

    var scans: Int { lock.lock(); defer { lock.unlock() }; return count }

    func scan() async throws -> ProviderScan {
        lock.lock(); count += 1; lock.unlock()
        return ProviderScan(categories: [], projects: [])
    }

    func safety(ofCacheItemNamed name: String) -> CacheSafety { .unknown }
}

private struct FakeWatcher: CacheWatching {
    let stream: AsyncStream<WatchEvent>
    func events(watching root: URL) -> AsyncStream<WatchEvent> { stream }
}

@MainActor
final class CacheWatchControllerTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/WatchTests-never-created/Cache")
    /// Journal for the service under test: a temporary folder, never `~/Library/Logs`.
    private let journalFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("CacheWatchTests-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() {
        try? FileManager.default.removeItem(at: journalFolder)
        super.tearDown()
    }

    private func makeService() -> CleaningService {
        CleaningService(deleter: SafeDeleter(
            journal: DeletionJournal(fileURL: journalFolder.appendingPathComponent("deletions.jsonl"))
        ))
    }

    private struct Rig {
        let controller: CacheWatchController
        let provider: CountingProvider
        let events: AsyncStream<WatchEvent>.Continuation
    }

    private func make() -> Rig {
        let provider = CountingProvider(root: root)
        let model = CleaningViewModel(
            provider: provider, service: makeService(), runningChecker: NothingRunning(), diskSpaceProvider: FakeDisk()
        )
        let (stream, continuation) = AsyncStream<WatchEvent>.makeStream()
        let controller = CacheWatchController(
            model: model, watcher: FakeWatcher(stream: stream), observesWorkspace: false,
            sleep: { _ in }, slowdown: { 1 }
        )
        return Rig(controller: controller, provider: provider, events: continuation)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testEventRefreshesOnceWhenPanelIsVisible() async {
        let rig = make()
        let (controller, provider, events) = (rig.controller, rig.provider, rig.events)
        controller.setPanelVisible(true)
        controller.start()
        events.yield(.changed([root.appendingPathComponent("effect/a.bin")]))
        await waitUntil { provider.scans == 1 }
        XCTAssertEqual(provider.scans, 1)
        controller.stop()
    }

    func testClosedPanelDefersRefreshUntilItOpens() async {
        let rig = make()
        let (controller, provider, events) = (rig.controller, rig.provider, rig.events)
        controller.start()
        events.yield(.changed([root.appendingPathComponent("effect/a.bin")]))
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(provider.scans, 0, "panel closed: only dirty flags are kept")
        controller.setPanelVisible(true)
        await waitUntil { provider.scans == 1 }
        XCTAssertEqual(provider.scans, 1)
        controller.stop()
    }

    func testUnrelatedPathDoesNotRefresh() async {
        let rig = make()
        let (controller, provider, events) = (rig.controller, rig.provider, rig.events)
        controller.setPanelVisible(true)
        controller.start()
        events.yield(.changed([URL(fileURLWithPath: "/tmp/WatchTests-never-created/Elsewhere/x")]))
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(provider.scans, 0)
        controller.stop()
    }
}

final class FSEventsCacheWatcherTests: XCTestCase {
    func testReportsAFileCreatedInsideAWatchedFolder() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("effect"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let stream = FSEventsCacheWatcher(latency: 0.1).events(watching: root)
        let received = Task { () -> Set<String> in
            for await event in stream {
                let impact = CacheEventMapper.impact(of: event, root: root)
                if !impact.dirtyCategories.isEmpty { return impact.dirtyCategories }
            }
            return []
        }
        try await Task.sleep(for: .milliseconds(500))
        try Data("x".utf8).write(to: root.appendingPathComponent("effect/file.bin"))

        let timeout = Task { try await Task.sleep(for: .seconds(8)); received.cancel() }
        let categories = await received.value
        timeout.cancel()
        XCTAssertEqual(categories, ["effect"])
    }
}
