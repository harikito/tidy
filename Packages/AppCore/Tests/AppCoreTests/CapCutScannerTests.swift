import XCTest
@testable import AppCore

/// All tests build fixtures inside a unique temporary directory; real user folders are never touched.
final class CapCutScannerTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("capcut-scanner-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let sandbox { try? FileManager.default.removeItem(at: sandbox) }
    }

    // MARK: - Helpers

    private var userData: URL { sandbox.appendingPathComponent("User Data", isDirectory: true) }
    private var cache: URL { userData.appendingPathComponent("Cache", isDirectory: true) }
    private var projects: URL { userData.appendingPathComponent("Projects", isDirectory: true) }

    @discardableResult
    private func write(_ relativePath: String, bytes: Int, under root: URL) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        return url
    }

    private func makeScanner(concurrency: Int = 4) -> CapCutScanner {
        CapCutScanner(userDataURL: userData, maxConcurrentTasks: concurrency)
    }

    // MARK: - Tests

    func testCountsFilesAndAllocatedSizeAtLeastLogicalSize() async throws {
        try write("effect/a/one.bin", bytes: 10_000, under: cache)
        try write("effect/a/deep/two.bin", bytes: 20_000, under: cache)
        try write("template/three.bin", bytes: 5_000, under: cache)

        let result = try await makeScanner().scan()

        XCTAssertEqual(result.entries.map(\.name).sorted(), ["effect", "template"])
        XCTAssertEqual(result.totalFileCount, 3)
        // Allocated size includes block rounding, so it can never be smaller than the logical size.
        XCTAssertGreaterThanOrEqual(result.totalAllocatedBytes, 35_000)
        let effect = try XCTUnwrap(result.entries.first { $0.name == "effect" })
        XCTAssertEqual(effect.fileCount, 2)
        XCTAssertGreaterThanOrEqual(effect.allocatedBytes, 30_000)
    }

    func testResultsAreSortedLargestFirst() async throws {
        try write("small/f.bin", bytes: 1_000, under: cache)
        try write("big/f.bin", bytes: 300_000, under: cache)
        try write("medium/f.bin", bytes: 50_000, under: cache)

        let result = try await makeScanner().scan()

        XCTAssertEqual(result.entries.map(\.name), ["big", "medium", "small"])
    }

    func testProjectsFolderIsNeverScannedOrCounted() async throws {
        try write("effect/f.bin", bytes: 10_000, under: cache)
        try write("p1/draft_content.json", bytes: 2_000_000, under: projects)

        let result = try await makeScanner().scan()

        XCTAssertEqual(result.totalFileCount, 1)
        XCTAssertLessThan(result.totalAllocatedBytes, 1_000_000)
        XCTAssertFalse(result.entries.contains { $0.url.path.contains("/Projects") })
    }

    func testRootLevelFilesAndHiddenFilesAreReported() async throws {
        try write("loose.bin", bytes: 4_000, under: cache)
        try write(".hidden/f.bin", bytes: 4_000, under: cache)

        let result = try await makeScanner().scan()

        XCTAssertEqual(result.entries.map(\.name).sorted(), [".hidden", "loose.bin"])
        XCTAssertEqual(result.totalFileCount, 2)
    }

    func testSymlinksAreNotFollowedOrCounted() async throws {
        try write("effect/f.bin", bytes: 10_000, under: cache)
        let projectFile = try write("p1/draft_content.json", bytes: 2_000_000, under: projects)
        try FileManager.default.createSymbolicLink(
            at: cache.appendingPathComponent("link-to-projects"), withDestinationURL: projects)
        try FileManager.default.createSymbolicLink(
            at: cache.appendingPathComponent("effect/link-to-file"), withDestinationURL: projectFile)

        let result = try await makeScanner().scan()

        XCTAssertEqual(result.totalFileCount, 1)
        XCTAssertLessThan(result.totalAllocatedBytes, 1_000_000)
        let link = try XCTUnwrap(result.entries.first { $0.name == "link-to-projects" })
        XCTAssertEqual(link.allocatedBytes, 0)
        XCTAssertEqual(link.skippedCount, 1)
    }

    func testEmptyCacheReturnsNoEntries() async throws {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)

        let result = try await makeScanner().scan()

        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(result.totalAllocatedBytes, 0)
    }

    func testMissingCacheThrows() async {
        do {
            _ = try await makeScanner().scan()
            XCTFail("Expected cacheDirectoryNotFound")
        } catch let error as CapCutScannerError {
            XCTAssertEqual(error, .cacheDirectoryNotFound(cache))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCacheSymlinkedIntoProjectsIsRejected() async throws {
        try write("p1/draft_content.json", bytes: 1_000, under: projects)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: projects)

        do {
            _ = try await makeScanner().scan()
            XCTFail("Expected unsafeCacheLocation")
        } catch let error as CapCutScannerError {
            XCTAssertEqual(error, .unsafeCacheLocation(cache))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCacheSymlinkedOutsideUserDataIsRejected() async throws {
        let outside = sandbox.appendingPathComponent("elsewhere", isDirectory: true)
        try write("f.bin", bytes: 1_000, under: outside)
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: outside)

        do {
            _ = try await makeScanner().scan()
            XCTFail("Expected unsafeCacheLocation")
        } catch let error as CapCutScannerError {
            XCTAssertEqual(error, .unsafeCacheLocation(cache))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testStreamYieldsEveryEntryWithLimitedConcurrency() async throws {
        for index in 0..<12 {
            try write("dir\(index)/f.bin", bytes: 2_000, under: cache)
        }

        var names: [String] = []
        for try await entry in makeScanner(concurrency: 2).entries() {
            names.append(entry.name)
        }

        XCTAssertEqual(names.sorted(), (0..<12).map { "dir\($0)" }.sorted())
    }

    func testScannerDoesNotModifyAnything() async throws {
        let file = try write("effect/f.bin", bytes: 3_000, under: cache)
        let project = try write("p1/draft_content.json", bytes: 3_000, under: projects)

        _ = try await makeScanner().scan()

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.path))
    }
}
