import XCTest
@testable import AppCore

final class CustomPathQAFixTests: XCTestCase {
    private func sandbox() throws -> CustomPathSandbox {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        return box
    }

    private func reason(_ url: URL, kind: CustomCacheKind = .capCut) -> CustomPathRejection? {
        if case .failure(let reason) = CustomPathValidator().validate(url, kind: kind) { return reason }
        return nil
    }

    // N1: generic folder names are no proof of a CapCut cache.
    func testFolderWithOnlyGenericNamesIsNotACache() throws {
        let box = try sandbox()
        let assets = try box.folder("Assets")
        try box.put("w", "music/song.wav", in: assets)
        try box.put("j", "image/photo.jpg", in: assets)
        XCTAssertEqual(reason(assets), .notACache)
    }

    func testAudioAndStillsDirectlyInRootAreRefused() throws {
        let box = try sandbox()
        for file in ["song.wav", "take.MP3", "shot.jpg", "logo.png", "mix.aif"] {
            let root = try box.cacheFolder("root-\(file)")
            try box.put("x", file, in: root)
            XCTAssertEqual(reason(root), .userSourceFiles, file)
        }
    }

    // N4: project and footage files directly in the root.
    func testProjectAndFootageFilesDirectlyInRootAreRefused() throws {
        let box = try sandbox()
        for file in ["Film.prproj", "A001.mov", "clip.mp4", "cut.drp"] {
            let root = try box.cacheFolder("root-\(file)")
            try box.put("x", file, in: root)
            XCTAssertEqual(reason(root), .projectData, file)
        }
    }

    func testRealCacheWithDownloadedMediaInsideSafeFoldersIsAccepted() throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        try box.put("m", "music/preview.mp3", in: root)
        try box.put("i", "image/sticker.png", in: root)
        XCTAssertNil(reason(root))
    }

    // F1: generic CapCut folders are never cleaned in a custom root.
    func testGenericFoldersAreUnknownAndNeverPlanned() async throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        for name in ["music", "Image", "effect", "onlineMaterial"] { try box.put("u", "\(name)/mine.wav", in: root) }
        let provider = try XCTUnwrap(
            CustomCacheProvider(path: CustomCachePath(kind: .capCut, url: root), validator: CustomPathValidator())
        )
        let categories = try await provider.scan().categories
        for name in ["music", "Image", "effect", "onlineMaterial"] {
            XCTAssertEqual(categories.first { $0.name == name }?.safety, .unknown, name)
        }
        let deleter = SafeDeleter(
            runningChecker: CustomPathNeverRunning(),
            journal: DeletionJournal(fileURL: box.base.appendingPathComponent("l.jsonl")),
            allowlist: CacheRootAllowlist(rules: []).adding(customProviders: [provider])
        )
        let plan = await CleaningService(deleter: deleter).plan(categories: categories, provider: provider)
        XCTAssertEqual(plan.items.map(\.url.lastPathComponent), ["prerender"])
        XCTAssertEqual(provider.safety(ofCacheItemNamed: "MUSIC"), .unknown)
    }

    // F2 / rule 9: projects are listed by name and date only, never measured.
    func testProjectReaderDoesNotMeasureProjectContents() throws {
        let box = try sandbox()
        let drafts = try box.folder("drafts")
        try box.put(String(repeating: "d", count: 50_000), "Alpha/draft_content.json", in: drafts)
        let projects = ProjectReader(projectsURL: drafts).projects()
        XCTAssertEqual(projects.map(\.name), ["Alpha"])
        XCTAssertEqual(projects.map(\.allocatedBytes), [0])
    }

    // F6: an unknown location on stage is journaled.
    func testInvalidLocationOnStageIsJournaled() async throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        let journal = DeletionJournal(fileURL: box.base.appendingPathComponent("log/j.jsonl"))
        let service = CleaningService(deleter: SafeDeleter(runningChecker: CustomPathNeverRunning(), journal: journal))
        let location = CacheLocation(rootURL: root, appBundleID: nil, displayName: "Never planned")
        do {
            _ = try await service.stage(plan: DeletionPlan(location: location, items: [], rejected: []))
            XCTFail("stage must refuse")
        } catch DeletionError.invalidLocation {}
        XCTAssertTrue(journal.readEvents().contains { $0.operation == .reject && $0.detail == "stage: invalidLocation" })
    }

    // N5: a symlink with a safe name is never followed or counted.
    func testSymlinkedSafeFolderIsNeitherReadNorCounted() throws {
        let box = try sandbox()
        let outside = try box.folder("outside")
        try box.put("x", "Edit.prproj/data", in: outside)
        let root = try box.folder("ssd/cache")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("prerender"), withDestinationURL: outside
        )
        XCTAssertEqual(reason(root), .notACache)

        let real = try box.cacheFolder("ssd/real")
        try FileManager.default.createSymbolicLink(
            at: real.appendingPathComponent("frameThumbnail"), withDestinationURL: outside
        )
        XCTAssertNil(reason(real), "the symlink is skipped, not followed into the project container")
    }

    // N7: the exact reason, not .overlapsExistingRoot.
    func testConfigReportsExactContentReason() throws {
        let box = try sandbox()
        let media = try box.folder("media")
        try box.put("w", "music/a.wav", in: media)
        let drafts = try box.cacheFolder("drafts")
        try box.put("x", "Film.prproj", in: drafts)
        let paths = [CustomCachePath(kind: .capCut, url: media), CustomCachePath(kind: .capCut, url: drafts)]

        let result = ProviderRegistry.builtIn(capCutUserDataURL: try box.folder("User Data")).addingCustom(paths, home: box.home)

        XCTAssertEqual(result.rejected.map(\.reason), [.notACache, .projectData])
        if case .success = CustomPathsConfig().adding(paths[0], validator: CustomPathValidator()) { XCTFail("accepted") }
    }

    // N2: every refusal is journaled.
    func testServiceRefusalsAreJournaled() async throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        try box.put("e", "audioWave/e.bin", in: root)
        try box.put("c", "importcache3/c.bin", in: root)
        try box.put("m", "mystery/m.bin", in: root)
        let provider = try XCTUnwrap(
            CustomCacheProvider(path: CustomCachePath(kind: .capCut, url: root), validator: CustomPathValidator())
        )
        let journal = DeletionJournal(fileURL: box.base.appendingPathComponent("log/j.jsonl"))
        let deleter = SafeDeleter(
            runningChecker: CustomPathNeverRunning(), journal: journal,
            allowlist: CacheRootAllowlist(rules: []).adding(customProviders: [provider])
        )
        let service = CleaningService(deleter: deleter, exclusions: ExclusionRules(names: ["audioWave"]))
        let categories = try await provider.scan().categories

        let plan = await service.plan(categories: categories, provider: provider)
        let details = Dictionary(uniqueKeysWithValues: journal.readEvents().filter { $0.operation == .reject }
            .map { ($0.paths[0].components(separatedBy: "/").last ?? "", $0.detail ?? "") })
        XCTAssertEqual(details["audioWave"], "excluded")
        XCTAssertEqual(details["importcache3"], "protectedName")
        XCTAssertEqual(details["mystery"], "unknownCategory")

        // Swapping the root for a symlink: stage refuses and says why.
        let elsewhere = try box.cacheFolder("elsewhere")
        try FileManager.default.moveItem(at: root, to: box.base.appendingPathComponent("moved"))
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: elsewhere)
        do {
            _ = try await service.stage(plan: plan)
            XCTFail("stage must refuse")
        } catch DeletionError.planRejected {}
        XCTAssertTrue(journal.readEvents().contains { $0.operation == .reject && $0.detail == "stage: untrusted_root" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("prerender/a.bin").path))
    }
}

@MainActor
final class ProjectRowTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    func testZeroSizedProjectIsShownAsUntouchable() throws {
        XCTAssertEqual(CleaningViewModel.projectSizeText(allocatedBytes: 0), "Не трогаем")
        XCTAssertNotEqual(CleaningViewModel.projectSizeText(allocatedBytes: 2_000_000), "Не трогаем")
    }
}
