import XCTest
@testable import AppCore

/// Builds a fake `User Data` tree in a temporary folder; real CapCut folders are never touched.
final class CapCutProviderTests: XCTestCase {
    private func makeUserData() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapCutProviderTests-\(UUID().uuidString)", isDirectory: true)
        let userData = base.appendingPathComponent("User Data", isDirectory: true)
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        return userData.resolvingSymlinksInPath()
    }

    @discardableResult
    private func write(_ text: String, _ relative: String, under root: URL) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    // MARK: Classification

    func testClassificationOfKnownFolders() {
        let safe = [
            "prerender", "segmentPrerenderCache", "frameThumbnail", "audioWave", "RemuxCache", "MotionBlurCache",
            "effect", "image", "music", "onlineMaterial", "mediaSearch", "ttsTemp", "VENetworkPlayer",
        ]
        XCTAssertEqual(CapCutCachePolicy.safeToClear.map(\.name), safe)
        for name in safe { XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: name), .safeToClear, name) }
        for name in ["cloudDraft", "importcache3"] { XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: name), .protected, name) }
        for name in ["ressdk_db", "GeckoCpp", "recognize", "fontImage", "AIAvatarCache", "FeedbackOtherInfo.json", ".0a60950"] {
            XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: name), .unknown, name)
        }
    }

    func testClassificationIgnoresCase() {
        XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: "PRERENDER"), .safeToClear)
        XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: "Effect"), .safeToClear)
        XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: "CLOUDDRAFT"), .protected)
        XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: "ImportCache3"), .protected)
    }

    func testAnythingContainingDraftIsProtected() {
        for name in ["draft", "Draft", "myDRAFTcache", "com.lveditor.draft", "cloudDraft2", "draft_content.json"] {
            XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: name), .protected, name)
        }
    }

    func testProtectedWinsOverSafeList() {
        // Even if a safe name ever gained "draft", the protected rule is checked first.
        XCTAssertEqual(CapCutCachePolicy.safety(ofItemNamed: "prerender_draft"), .protected)
    }

    func testEverySafeFolderHasAReason() {
        for rule in CapCutCachePolicy.safeToClear {
            XCTAssertFalse(rule.reason.isEmpty, rule.name)
            XCTAssertEqual(CapCutCachePolicy.summary(ofItemNamed: rule.name), rule.reason)
        }
    }

    // MARK: Provider

    func testScanClassifiesCategoriesAndListsProjects() async throws {
        let userData = try makeUserData()
        let cache = userData.appendingPathComponent("Cache")
        try write(String(repeating: "x", count: 5000), "prerender/a.bin", under: cache)
        try write("y", "cloudDraft/c.json", under: cache)
        try write("z", "mystery/m.bin", under: cache)
        try write("{}", "ProjA/draft_info.json", under: userData.appendingPathComponent("Projects/com.lveditor.draft"))

        let provider = CapCutProvider(userDataURL: userData, bundleID: "test.fake.app")
        let scan = try await provider.scan()

        XCTAssertEqual(provider.location.rootURL.path, cache.path)
        XCTAssertEqual(provider.location.appBundleID, "test.fake.app")
        let byName = Dictionary(uniqueKeysWithValues: scan.categories.map { ($0.name, $0) })
        XCTAssertEqual(byName["prerender"]?.safety, .safeToClear)
        XCTAssertEqual(byName["cloudDraft"]?.safety, .protected)
        XCTAssertEqual(byName["mystery"]?.safety, .unknown)
        XCTAssertEqual(scan.safeToClearBytes, byName["prerender"]?.allocatedBytes)
        XCTAssertEqual(scan.projects.map(\.name), ["ProjA"])
    }

    func testDefaultsMatchKnownCapCutFacts() {
        XCTAssertEqual(CapCutCachePolicy.bundleID, "com.lemon.lvoverseas")
        XCTAssertTrue(CapCutScanner.defaultUserDataURL.path.hasSuffix("Movies/CapCut/User Data"))
    }

    // MARK: ProjectReader

    func testProjectReaderReturnsEmptyWhenFolderMissing() throws {
        let userData = try makeUserData()
        XCTAssertEqual(ProjectReader(projectsURL: userData.appendingPathComponent("nope")).projects(), [])
    }

    func testProjectReaderListsOnlyVisibleRealFolders() throws {
        let userData = try makeUserData()
        let drafts = userData.appendingPathComponent("Projects/com.lveditor.draft")
        try write(String(repeating: "a", count: 3000), "Alpha/draft_info.json", under: drafts)
        try write("b", "Beta/draft_info.json", under: drafts)
        try write("{}", "root_meta_info.json", under: drafts)
        try write("", ".recycle_bin/.keep", under: drafts)
        let outside = userData.deletingLastPathComponent().appendingPathComponent("Outside", isDirectory: true)
        try write("secret", "s.bin", under: outside)
        try FileManager.default.createSymbolicLink(at: drafts.appendingPathComponent("Linked"), withDestinationURL: outside)

        let projects = ProjectReader(projectsURL: drafts).projects()

        XCTAssertEqual(Set(projects.map(\.name)), ["Alpha", "Beta"])
        let alpha = try XCTUnwrap(projects.first { $0.name == "Alpha" })
        XCTAssertEqual(alpha.allocatedBytes, 0, "project contents are never measured (rule 9)")
        XCTAssertEqual(alpha.url.resolvingSymlinksInPath().path, drafts.appendingPathComponent("Alpha").resolvingSymlinksInPath().path)
    }

    func testProjectReaderReportsFileSystemModificationDate() throws {
        let userData = try makeUserData()
        let drafts = userData.appendingPathComponent("Projects/com.lveditor.draft")
        try write("a", "Old/f.json", under: drafts)
        try write("b", "New/f.json", under: drafts)
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newDate = Date(timeIntervalSince1970: 1_800_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: drafts.appendingPathComponent("Old").path)
        try FileManager.default.setAttributes([.modificationDate: newDate], ofItemAtPath: drafts.appendingPathComponent("New").path)

        let projects = ProjectReader(projectsURL: drafts).projects()

        XCTAssertEqual(projects.map(\.name), ["New", "Old"], "newest first")
        XCTAssertEqual(projects.first?.lastModified, newDate)
        XCTAssertEqual(projects.last?.lastModified, oldDate)
    }

    func testProjectReaderDoesNotModifyAnything() throws {
        let userData = try makeUserData()
        let drafts = userData.appendingPathComponent("Projects/com.lveditor.draft")
        let file = try write("keep", "Alpha/draft_info.json", under: drafts)
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date

        _ = ProjectReader(projectsURL: drafts).projects()

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, before)
    }

    // MARK: Real data (opt-in, read-only)

    func testRealCapCutScanIsReadOnlyAndSane() async throws {
        guard ProcessInfo.processInfo.environment["RUN_REAL_CAPCUT_TESTS"] == "1" else {
            throw XCTSkip("Set RUN_REAL_CAPCUT_TESTS=1 to scan the real CapCut folder (read-only).")
        }
        let provider = CapCutProvider()
        let scan = try await provider.scan()
        XCTAssertFalse(scan.categories.isEmpty)
        for category in scan.categories {
            XCTAssertEqual(category.url.deletingLastPathComponent().path, provider.location.rootURL.resolvingSymlinksInPath().path)
            XCTAssertEqual(category.safety, provider.safety(ofCacheItemNamed: category.name))
        }
    }
}
