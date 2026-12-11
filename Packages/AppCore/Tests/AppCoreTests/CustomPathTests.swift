import XCTest
@testable import AppCore

final class CustomPathNeverRunning: RunningAppChecking, @unchecked Sendable {
    func isRunning(bundleID: String) -> Bool { false }
}

/// Everything lives in a temporary folder, including the fake "home". No real user folder is read.
struct CustomPathSandbox {
    let base: URL
    let home: URL

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("CustomPathTests-\(UUID().uuidString)")
        base = tmp.resolvingSymlinksInPath()
        home = base.appendingPathComponent("Users/tester", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    func folder(_ relative: String) throws -> URL {
        let url = base.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A folder that looks like a CapCut cache: it holds one folder the provider would clean.
    func cacheFolder(_ relative: String) throws -> URL {
        let url = try folder(relative)
        try put("x", "prerender/a.bin", in: url)
        return url
    }

    func put(_ text: String, _ relative: String, in root: URL) throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: base) }
}

final class CustomPathValidatorTests: XCTestCase {
    private func sandbox() throws -> CustomPathSandbox {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        return box
    }

    private func rejection(_ url: URL, validator: CustomPathValidator) -> CustomPathRejection? {
        if case .failure(let reason) = validator.validate(url) { return reason }
        return nil
    }

    func testAcceptsFolderInsideTemporaryDirectory() throws {
        let box = try sandbox()
        let cache = try box.folder("SSD-cache/CapCut")
        let result = CustomPathValidator().validate(cache)
        XCTAssertEqual(try result.get().pathComponents, cache.pathComponents)
    }

    func testRefusesSystemDirectories() {
        let validator = CustomPathValidator()
        let paths = ["/", "/System", "/Library", "/Library/Caches", "/Applications", "/usr", "/usr/local", "/private", "/Volumes"]
        for path in paths {
            XCTAssertEqual(rejection(URL(fileURLWithPath: path), validator: validator), .systemDirectory, path)
        }
    }

    func testSystemSymlinksAreRefused() {
        for path in ["/var", "/etc", "/tmp"] {
            XCTAssertNotNil(rejection(URL(fileURLWithPath: path), validator: CustomPathValidator()), path)
        }
    }

    func testRefusesHomeAndAncestors() throws {
        let box = try sandbox()
        let validator = CustomPathValidator(home: box.home)
        XCTAssertEqual(rejection(box.home, validator: validator), .homeOrAncestor)
        XCTAssertEqual(rejection(box.home.deletingLastPathComponent(), validator: validator), .homeOrAncestor)
    }

    func testRefusesStandardUserFolders() throws {
        let box = try sandbox()
        let validator = CustomPathValidator(home: box.home)
        for name in ["Documents", "Movies", "Desktop", "Downloads", "Library", "Library/Application Support", ".ssh"] {
            let url = try box.folder("Users/tester/\(name)")
            XCTAssertEqual(rejection(url, validator: validator), .userFolder, name)
        }
        // Subfolders of a standard user folder are refused too: that is where sources live.
        XCTAssertEqual(rejection(try box.folder("Users/tester/Movies/CapCutCache"), validator: validator), .userFolder)
    }

    func testRefusesProjectNamedComponents() throws {
        let box = try sandbox()
        for name in ["CapCut/User Data/Projects", "Edits/Project.prproj/Cache", "draft_cache"] {
            XCTAssertEqual(rejection(try box.folder(name), validator: CustomPathValidator()), .projectData, name)
        }
    }

    func testRefusesMissingFileSymlinkAndRelativePaths() throws {
        let box = try sandbox()
        let validator = CustomPathValidator()
        XCTAssertEqual(rejection(box.base.appendingPathComponent("absent"), validator: validator), .doesNotExist)

        let file = box.base.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(rejection(file, validator: validator), .notDirectory)

        let target = try box.folder("real")
        let link = box.base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(rejection(link, validator: validator), .isSymlink)

        XCTAssertEqual(rejection(URL(string: "https://example.com/a")!, validator: validator), .notAbsoluteFilePath)
        XCTAssertEqual(
            rejection(URL(fileURLWithPath: box.base.path + "/real/../real"), validator: validator), .containsParentReference
        )
    }

    func testSymlinkedParentIsResolvedBeforeChecking() throws {
        let box = try sandbox()
        let cache = try box.folder("real/cache")
        try FileManager.default.createSymbolicLink(
            at: box.base.appendingPathComponent("alias"), withDestinationURL: box.base.appendingPathComponent("real")
        )
        let viaAlias = box.base.appendingPathComponent("alias/cache")
        XCTAssertEqual(try CustomPathValidator().validate(viaAlias).get().pathComponents, cache.pathComponents)
    }

    func testRefusesOverlapWithReservedRoots() throws {
        let box = try sandbox()
        let reserved = try box.folder("ssd/CapCut/Cache")
        let validator = CustomPathValidator(reservedRoots: [reserved])
        XCTAssertEqual(rejection(reserved, validator: validator), .overlapsExistingRoot)
        XCTAssertEqual(rejection(try box.folder("ssd/CapCut/Cache/inner"), validator: validator), .overlapsExistingRoot)
        XCTAssertEqual(rejection(try box.folder("ssd/CapCut"), validator: validator), .overlapsExistingRoot)
        XCTAssertNil(rejection(try box.folder("ssd/Other"), validator: validator))
    }
}

final class CustomCachePathTests: XCTestCase {
    private func sandbox() throws -> CustomPathSandbox {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        return box
    }

    func testProviderIsNilForRefusedPath() {
        let path = CustomCachePath(kind: .capCut, url: URL(fileURLWithPath: "/System"))
        XCTAssertNil(CustomCacheProvider(path: path, validator: CustomPathValidator()))
    }

    func testRegistryAddsAcceptedPathsAndReportsRefusedOnes() throws {
        let box = try sandbox()
        let good = CustomCachePath(kind: .capCut, url: try box.cacheFolder("ssd/capcut-cache"))
        let nested = CustomCachePath(kind: .capCut, url: try box.folder("ssd/capcut-cache/inner"))
        let system = CustomCachePath(kind: .capCut, url: URL(fileURLWithPath: "/usr"))
        let base = ProviderRegistry.builtIn(capCutUserDataURL: try box.folder("User Data"))

        let result = base.addingCustom([good, nested, system], home: box.home)

        XCTAssertEqual(result.registry.customProviders.count, 1)
        XCTAssertEqual(result.rejected.map(\.reason), [.overlapsExistingRoot, .systemDirectory])
    }

    func testScanClassifiesChildrenByKind() async throws {
        let box = try sandbox()
        let root = try box.folder("ssd/capcut-cache")
        try box.put("p", "prerender/a.bin", in: root)
        try box.put("d", "importcache3/c.json", in: root)
        try box.put("m", "mystery/m.bin", in: root)
        let path = CustomCachePath(kind: .capCut, url: root)
        let provider = try XCTUnwrap(CustomCacheProvider(path: path, validator: CustomPathValidator()))

        let scan = try await provider.scan()
        let safety = Dictionary(uniqueKeysWithValues: scan.categories.map { ($0.name, $0.safety) })

        XCTAssertEqual(safety, ["prerender": .safeToClear, "importcache3": .protected, "mystery": .unknown])
    }

    func testIdIsStableAndUniquePerFolder() throws {
        let box = try sandbox()
        let first = CustomCachePath(kind: .capCut, url: try box.cacheFolder("a/cache"))
        let second = CustomCachePath(kind: .capCut, url: try box.cacheFolder("b/cache"))
        let validator = CustomPathValidator()
        let provider = try XCTUnwrap(CustomCacheProvider(path: first, validator: validator))
        XCTAssertEqual(provider.id, CustomCacheProvider(path: first, validator: validator)?.id)
        XCTAssertNotEqual(provider.id, CustomCacheProvider(path: second, validator: validator)?.id)
    }

    func testAllowlistPermitsCustomRootOnlyAfterAdding() throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/capcut-cache")
        let path = CustomCachePath(kind: .capCut, url: root)
        let provider = try XCTUnwrap(CustomCacheProvider(path: path, validator: CustomPathValidator()))
        XCTAssertFalse(CacheRootAllowlist(rules: []).permits(root))
        XCTAssertTrue(CacheRootAllowlist(rules: []).adding(customProviders: [provider]).permits(root))
    }

    func testConfigRoundTripAndTamperedFile() throws {
        let box = try sandbox()
        let file = box.base.appendingPathComponent("cfg/custom-paths.json")
        let path = CustomCachePath(kind: .adobeMediaCache, url: try box.folder("ssd/adobe"))
        let config = CustomPathsConfig(paths: [path], exclusions: ExclusionRules(names: ["effect"]))
        try config.save(to: file)
        XCTAssertEqual(CustomPathsConfig.load(from: file), config)
        XCTAssertEqual(CustomPathsConfig.load(from: box.base.appendingPathComponent("missing.json")), CustomPathsConfig())

        // A hand-edited config pointing at the system folder produces no provider.
        let tampered = CustomPathsConfig(paths: [CustomCachePath(kind: .capCut, url: URL(fileURLWithPath: "/System"))])
        let registry = ProviderRegistry.builtIn(capCutUserDataURL: try box.folder("User Data"))
        let result = registry.addingCustom(tampered.paths, home: box.home)
        XCTAssertTrue(result.registry.customProviders.isEmpty)
        XCTAssertEqual(result.rejected.map(\.reason), [.systemDirectory])
    }

    func testConfigAddingValidatesAndDeduplicates() throws {
        let box = try sandbox()
        let path = CustomCachePath(kind: .capCut, url: try box.cacheFolder("ssd/c"))
        let once = try CustomPathsConfig().adding(path, validator: CustomPathValidator()).get()
        let twice = try once.adding(path, validator: CustomPathValidator()).get()
        XCTAssertEqual(twice.paths.count, 1)
        XCTAssertEqual(twice.removing(twice.paths[0]).paths, [])

        let root = CustomCachePath(kind: .capCut, url: URL(fileURLWithPath: "/"))
        if case .success = CustomPathsConfig().adding(root, validator: CustomPathValidator()) {
            XCTFail("filesystem root accepted")
        }
    }
}

final class ExclusionRulesTests: XCTestCase {
    private func sandbox() throws -> CustomPathSandbox {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        return box
    }

    func testMatchesByNameCaseInsensitively() {
        let rules = ExclusionRules().adding(name: " Effect ").adding(name: "effect")
        XCTAssertEqual(rules.names, ["Effect"])
        XCTAssertTrue(rules.excludes(URL(fileURLWithPath: "/x/cache/EFFECT")))
        XCTAssertFalse(rules.excludes(URL(fileURLWithPath: "/x/cache/prerender")))
    }

    func testMatchesPathItsDescendantsAndAncestors() throws {
        let box = try sandbox()
        let item = try box.folder("cache/prerender")
        let inner = try box.folder("cache/prerender/keep")
        let rules = ExclusionRules().adding(path: inner)
        XCTAssertTrue(rules.excludes(inner))
        XCTAssertTrue(rules.excludes(item), "an item containing an excluded folder must be skipped")
        XCTAssertFalse(rules.excludes(try box.folder("cache/prerender2")), "sibling with a common name prefix")
        XCTAssertFalse(ExclusionRules.none.excludes(item))
    }

    func testMatchesThroughSymlinkedParent() throws {
        let box = try sandbox()
        let item = try box.folder("real/cache/effect")
        try FileManager.default.createSymbolicLink(
            at: box.base.appendingPathComponent("alias"), withDestinationURL: box.base.appendingPathComponent("real")
        )
        let rules = ExclusionRules().adding(path: box.base.appendingPathComponent("alias/cache/effect"))
        XCTAssertTrue(rules.excludes(item))
    }

    func testCodableRoundTrip() throws {
        let rules = ExclusionRules(paths: ["/a/b"], names: ["effect"])
        XCTAssertEqual(try JSONDecoder().decode(ExclusionRules.self, from: JSONEncoder().encode(rules)), rules)
    }
}

final class CleaningServiceExclusionTests: XCTestCase {
    private struct Rig {
        let box: CustomPathSandbox
        let cache: URL
        let provider: CapCutProvider
        let service: CleaningService

        init(exclusions: ExclusionRules) throws {
            box = try CustomPathSandbox()
            let userData = try box.folder("User Data")
            cache = try box.folder("User Data/Cache")
            provider = CapCutProvider(userDataURL: userData, bundleID: "test.fake.app")
            let deleter = SafeDeleter(
                runningChecker: CustomPathNeverRunning(),
                journal: DeletionJournal(fileURL: box.base.appendingPathComponent("logs/d.jsonl"))
            )
            service = CleaningService(deleter: deleter, exclusions: exclusions)
            try box.put("p", "prerender/a.bin", in: cache)
            try box.put("e", "effect/e.bin", in: cache)
            try box.put("a", "audioWave/w.bin", in: cache)
        }

        func categories() async throws -> [CacheCategory] {
            try await provider.scan().categories
        }
    }

    private func rig(_ exclusions: ExclusionRules) throws -> Rig {
        let rig = try Rig(exclusions: exclusions)
        addTeardownBlock { rig.box.cleanUp() }
        return rig
    }

    func testExcludedNameIsRejectedNotPlanned() async throws {
        let rig = try rig(ExclusionRules(names: ["effect"]))
        let plan = await rig.service.plan(categories: try await rig.categories(), provider: rig.provider)

        XCTAssertEqual(Set(plan.items.map(\.url.lastPathComponent)), ["prerender", "audioWave"])
        XCTAssertEqual(plan.rejected.filter { $0.reason == .excluded }.map(\.url.lastPathComponent), ["effect"])
    }

    func testExcludedPathSurvivesCleaning() async throws {
        let rig = try rig(ExclusionRules())
        let excluded = rig.cache.appendingPathComponent("prerender")
        await rig.service.setExclusions(ExclusionRules().adding(path: excluded))

        let plan = await rig.service.plan(categories: try await rig.categories(), provider: rig.provider)
        _ = try await rig.service.stage(plan: plan)

        XCTAssertTrue(FileManager.default.fileExists(atPath: excluded.appendingPathComponent("a.bin").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.cache.appendingPathComponent("effect").path))
    }

    func testStageRejectsPlanBuiltBeforeExclusionWasAdded() async throws {
        let rig = try rig(ExclusionRules())
        let plan = await rig.service.plan(categories: try await rig.categories(), provider: rig.provider)
        XCTAssertEqual(plan.items.count, 3)

        await rig.service.setExclusions(ExclusionRules(names: ["audioWave"]))

        do {
            _ = try await rig.service.stage(plan: plan)
            XCTFail("stage must refuse a plan containing an excluded item")
        } catch DeletionError.planRejected(_, let reason) {
            XCTAssertEqual(reason, .excluded)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: rig.cache.appendingPathComponent("audioWave/w.bin").path))
    }

    func testNoExclusionsLeavesPlanUnchanged() async throws {
        let rig = try rig(.none)
        let plan = await rig.service.plan(categories: try await rig.categories(), provider: rig.provider)
        XCTAssertEqual(plan.items.count, 3)
        XCTAssertTrue(plan.rejected.isEmpty)
    }

    func testExcludedCompanionKeepsAdobeMediaCachePairTogether() async throws {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        let root = try box.folder("ssd/adobe")
        try box.put("f", "Media Cache Files/f.bin", in: root)
        try box.put("d", "Media Cache/db.bin", in: root)
        let path = CustomCachePath(kind: .adobeMediaCache, url: root)
        let provider = try XCTUnwrap(CustomCacheProvider(path: path, validator: CustomPathValidator()))
        let deleter = SafeDeleter(
            runningChecker: CustomPathNeverRunning(), journal: DeletionJournal(fileURL: box.base.appendingPathComponent("l.jsonl")),
            allowlist: CacheRootAllowlist(rules: []).adding(customProviders: [provider])
        )
        let service = CleaningService(deleter: deleter, exclusions: ExclusionRules(names: ["Media Cache"]))

        let plan = await service.plan(categories: try await provider.scan().categories, provider: provider)

        XCTAssertTrue(plan.items.isEmpty, "files must not be removed while their database is excluded")
        XCTAssertEqual(plan.rejected.map(\.reason), [.excluded])
    }

    func testCustomRootCleansSafeFoldersOnly() async throws {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        let root = try box.folder("ssd/capcut")
        try box.put("p", "prerender/a.bin", in: root)
        try box.put("c", "importcache3/c.json", in: root)
        let path = CustomCachePath(kind: .capCut, url: root)
        let provider = try XCTUnwrap(CustomCacheProvider(path: path, validator: CustomPathValidator()))
        let deleter = SafeDeleter(
            runningChecker: CustomPathNeverRunning(), journal: DeletionJournal(fileURL: box.base.appendingPathComponent("l.jsonl")),
            allowlist: CacheRootAllowlist(rules: []).adding(customProviders: [provider])
        )
        let service = CleaningService(deleter: deleter)

        let plan = await service.plan(categories: try await provider.scan().categories, provider: provider)
        _ = try await service.stage(plan: plan)

        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("prerender").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("importcache3/c.json").path))
    }
}

@MainActor
final class CoordinatorCustomPathsTests: XCTestCase {
    func testStandardCoordinatorAddsValidCustomPathsAndReportsRefusedOnes() throws {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        let good = CustomCachePath(kind: .capCut, url: try box.cacheFolder("ssd/capcut-cache"))
        let bad = CustomCachePath(kind: .capCut, url: URL(fileURLWithPath: "/System"))
        let config = CustomPathsConfig(paths: [good, bad], exclusions: ExclusionRules(names: ["effect"]))

        let coordinator = CleaningCoordinator.standard(
            capCutUserDataURL: try box.folder("User Data"), customPaths: config, confirmsGestureWithTwoClicks: false
        )

        XCTAssertEqual(coordinator.models.count, 2)
        XCTAssertTrue(coordinator.models[1].provider is CustomCacheProvider)
        XCTAssertEqual(coordinator.rejectedCustomPaths.map(\.reason), [.systemDirectory])
    }

    func testStandardCoordinatorTakesTheTwoClickSettingAtCreation() throws {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }

        let confirming = CleaningCoordinator.standard(
            capCutUserDataURL: try box.folder("User Data"), confirmsGestureWithTwoClicks: true
        )
        let direct = CleaningCoordinator.standard(
            capCutUserDataURL: try box.folder("User Data"), confirmsGestureWithTwoClicks: false
        )

        XCTAssertTrue(confirming.confirmsGestureWithTwoClicks, "a swipe asks first right from the start")
        XCTAssertFalse(direct.confirmsGestureWithTwoClicks)
    }
}

final class CustomPathHardeningTests: XCTestCase {
    private func sandbox() throws -> CustomPathSandbox {
        let box = try CustomPathSandbox()
        addTeardownBlock { box.cleanUp() }
        return box
    }

    private func rejection(_ url: URL, kind: CustomCacheKind? = nil, validator: CustomPathValidator = CustomPathValidator())
        -> CustomPathRejection? {
        if case .failure(let reason) = validator.validate(url, kind: kind) { return reason }
        return nil
    }

    func testRootWithoutRecognisedFoldersIsNotACache() throws {
        let box = try sandbox()
        let wedding = try box.folder("Wedding")
        try box.put("x", "Footage/a.mov", in: wedding)
        XCTAssertEqual(rejection(wedding, kind: .capCut), .notACache)
    }

    func testRootNextToProjectsOrDraftsIsRefused() throws {
        let box = try sandbox()
        let userData = try box.cacheFolder("CapCut/User Data")
        try box.put("x", "Projects/com.lveditor.draft/p/draft_info.json", in: userData)
        XCTAssertEqual(rejection(userData, kind: .capCut), .projectData)
        XCTAssertEqual(rejection(try box.folder("CapCut Drafts"), kind: .capCut), .projectData)
    }

    func testSafeFolderHoldingProjectFilesIsRefused() throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        try box.put("x", "frameThumbnail/Edit.prproj/data", in: root)
        XCTAssertEqual(rejection(root, kind: .capCut), .projectData)
    }

    func testOddTopLevelPrefixesAreRefused() {
        for path in ["/.nofollow/Users", "/.vol/1/2", "/Network/x", "/Users/someoneelse/stuff"] {
            XCTAssertNotNil(rejection(URL(fileURLWithPath: path)), path)
        }
    }

    func testStandardUserFolderIsRefusedAtAnyDepthAndAnyCase() throws {
        let box = try sandbox()
        let validator = CustomPathValidator(home: box.home)
        XCTAssertEqual(rejection(try box.folder("Users/tester/Movies/CapCutCache"), validator: validator), .userFolder)
        XCTAssertEqual(rejection(try box.folder("Users/tester/Documents/a/b"), validator: validator), .userFolder)
        let upper = URL(fileURLWithPath: box.home.path.uppercased() + "/MOVIES")
        XCTAssertNotNil(rejection(upper, validator: validator))
        XCTAssertNil(rejection(try box.folder("Users/tester/CacheOnSSD"), validator: validator))
    }

    func testSwappedRootIsNotTrustedAndNothingIsPlanned() async throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        let elsewhere = try box.cacheFolder("elsewhere")
        let path = CustomCachePath(kind: .capCut, url: root)
        let provider = try XCTUnwrap(CustomCacheProvider(path: path, validator: CustomPathValidator()))
        let categories = try await provider.scan().categories
        let deleter = SafeDeleter(
            runningChecker: CustomPathNeverRunning(), journal: DeletionJournal(fileURL: box.base.appendingPathComponent("l.jsonl")),
            allowlist: CacheRootAllowlist(rules: []).adding(customProviders: [provider])
        )
        let service = CleaningService(deleter: deleter)

        try FileManager.default.moveItem(at: root, to: box.base.appendingPathComponent("moved"))
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: elsewhere)

        XCTAssertFalse(provider.isRootStillTrusted)
        let plan = await service.plan(categories: categories, provider: provider)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("prerender/a.bin").path))
    }

    func testScanDoesNotMeasureUnsafeFolders() async throws {
        let box = try sandbox()
        let root = try box.cacheFolder("ssd/cache")
        try box.put(String(repeating: "m", count: 5000), "mystery/big.bin", in: root)
        let provider = try XCTUnwrap(
            CustomCacheProvider(path: CustomCachePath(kind: .capCut, url: root), validator: CustomPathValidator())
        )
        let mystery = try await provider.scan().categories.first { $0.name == "mystery" }
        XCTAssertEqual(mystery?.allocatedBytes, 0)
        XCTAssertEqual(mystery?.safety, .unknown)
    }

    func testExclusionMatchesDecomposedUnicodeName() {
        let decomposed = "e\u{0301}ffect"  // e + combining acute
        let rules = ExclusionRules(names: [decomposed])
        XCTAssertTrue(rules.excludes(URL(fileURLWithPath: "/x/cache/\u{00E9}ffect")))
    }
}
