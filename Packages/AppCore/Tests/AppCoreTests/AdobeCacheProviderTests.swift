import XCTest
@testable import AppCore

/// Reports as running every app whose bundle ID matches one of `running`, honouring `*` prefix patterns the way
/// `WorkspaceRunningAppChecker` does.
private struct FakeAdobeApps: RunningAppChecking {
    let running: Set<String>
    func isRunning(bundleID: String) -> Bool {
        running.contains { WorkspaceRunningAppChecker.matches(pattern: bundleID, bundleID: $0) }
    }
}

/// A fake home folder in a temporary directory laid out like the measured Adobe folders. Real user folders are
/// never touched.
private struct AdobeHome {
    let home: URL
    var common: URL { AdobeCacheProvider.commonURL(home: home) }
    var aeCaches: URL { AdobeCacheProvider.afterEffectsCachesURL(home: home) }
    var aeVersion: URL { aeCaches.appendingPathComponent("26.0", isDirectory: true) }
    var journalURL: URL { home.appendingPathComponent("logs/deletions.jsonl") }
    let diskCacheName = "Disk Cache - MacBook Pro \u{2014} Test.noindex"

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("AdobeProviderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        home = tmp.resolvingSymlinksInPath()
    }

    func folder(_ url: URL, file: String = "data.bin", bytes: Int = 4096) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url.appendingPathComponent(file))
    }

    /// `Common` with the measured cache folders plus user content that must never be offered.
    func makeCommon() throws {
        try folder(common.appendingPathComponent("Media Cache Files"), file: "a.cfa", bytes: 20_000)
        try folder(common.appendingPathComponent("Media Cache"), file: "db.mcdb", bytes: 2000)
        try folder(common.appendingPathComponent("Peak Files"), file: "a.pek")
        try folder(common.appendingPathComponent("Motion Graphics Templates"), file: "title.mogrt")
        try folder(common.appendingPathComponent("Plug-ins"), file: "effect.plugin")
        try folder(common.appendingPathComponent("LUTs"), file: "look.cube")
        try folder(common.appendingPathComponent("My Presets"), file: "p.prfpset")
        try folder(common.appendingPathComponent("ExportSettings"), file: "s.epr")
    }

    func makeAfterEffects() throws {
        try folder(aeVersion.appendingPathComponent(diskCacheName), file: "frame.bin", bytes: 50_000)
        try folder(aeVersion.appendingPathComponent("Typesupport"), file: "t.bin")
    }

    var allowlist: CacheRootAllowlist {
        CacheRootAllowlist(rules: [.exactly(common), .versionedChild(of: aeCaches)])
    }

    func service(running: Set<String> = []) -> (CleaningService, SafeDeleter) {
        let deleter = SafeDeleter(
            runningChecker: FakeAdobeApps(running: running), journal: DeletionJournal(fileURL: journalURL),
            allowlist: allowlist
        )
        return (CleaningService(deleter: deleter), deleter)
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}

final class AdobeCacheProviderTests: XCTestCase {
    private func makeHome() throws -> AdobeHome {
        let fixture = try AdobeHome()
        addTeardownBlock { try? FileManager.default.removeItem(at: fixture.home) }
        return fixture
    }

    private func category(_ name: String, of provider: AdobeCacheProvider) async throws -> CacheCategory {
        let scan = try await provider.scan()
        return try XCTUnwrap(scan.categories.first { $0.name == name }, name)
    }

    // MARK: Paths and discovery

    func testLocationsPointAtTheMeasuredFolders() throws {
        let fixture = try makeHome()
        let media = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let aeProvider = AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: fixture.home)
        XCTAssertEqual(media.location.rootURL.path, fixture.home.path + "/Library/Application Support/Adobe/Common")
        XCTAssertEqual(aeProvider.location.rootURL.path, fixture.home.path + "/Library/Caches/Adobe/After Effects/26.0")
        XCTAssertEqual(media.id, "adobe-media")
        XCTAssertEqual(aeProvider.id, "adobe-ae-26.0")
        XCTAssertNotEqual(media.location.rootURL, aeProvider.location.rootURL)
    }

    func testDiscoverFindsOnlyWhatExists() throws {
        let fixture = try makeHome()
        XCTAssertTrue(AdobeCacheProvider.discover(homeURL: fixture.home).isEmpty)

        try fixture.makeCommon()
        try fixture.makeAfterEffects()
        try fixture.folder(fixture.aeCaches.appendingPathComponent("25.2"))
        let found = AdobeCacheProvider.discover(homeURL: fixture.home)
        XCTAssertEqual(found.map(\.id), ["adobe-media", "adobe-ae-25.2", "adobe-ae-26.0"])
    }

    func testDiscoverIgnoresNonVersionFoldersAndSymlinks() throws {
        let fixture = try makeHome()
        try fixture.folder(fixture.aeCaches.appendingPathComponent("Shared"))
        try fixture.folder(fixture.aeCaches.appendingPathComponent("26.0.bak"))
        try fixture.folder(fixture.home.appendingPathComponent("elsewhere/real"))
        try FileManager.default.createSymbolicLink(
            at: fixture.aeCaches.appendingPathComponent("27.0"),
            withDestinationURL: fixture.home.appendingPathComponent("elsewhere")
        )
        XCTAssertTrue(AdobeCacheProvider.discover(homeURL: fixture.home).isEmpty)
    }

    func testVersionNames() {
        for valid in ["26", "26.0", "25.2.1", "2026.10"] { XCTAssertTrue(CacheRootAllowlist.isVersionName(valid), valid) }
        for invalid in ["", ".", "..", "26.", ".26", "26..0", "v26", "26.0-beta", "Disk Cache", "26 0", "\u{0662}6"] {
            XCTAssertFalse(CacheRootAllowlist.isVersionName(invalid), invalid)
        }
    }

    // MARK: Wildcard disk cache name

    func testDiskCacheNameMatchesAnyComputerName() {
        for name in [
            "Disk Cache - MacBook Pro \u{2014} User.noindex", "Disk Cache.noindex", "disk cache - \u{041C}\u{0430}\u{043A}.NOINDEX",
            "Disk Cache - \u{1F4BB}.noindex",
        ] {
            XCTAssertTrue(AdobeCachePolicy.isAfterEffectsDiskCacheName(name), name)
        }
    }

    func testDiskCacheNameRejectsLookalikes() {
        for name in [
            "Disk Cache - Mac", "Disk Cache - Mac.noindex.bak", "My Disk Cache.noindex", "Typesupport",
            "SentryIO-db", "Disk Cache/../x.noindex", ".noindex", "",
        ] {
            XCTAssertFalse(AdobeCachePolicy.isAfterEffectsDiskCacheName(name), name)
        }
    }

    // MARK: Classification

    func testMediaCacheClassification() {
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: URL(fileURLWithPath: "/tmp/none"))
        for name in ["Media Cache Files", "Media Cache", "media cache files"] {
            XCTAssertEqual(provider.safety(ofCacheItemNamed: name), .safeToClear, name)
        }
        for name in [
            "Motion Graphics Templates", "Plug-ins", "LUTs", "ExportSettings", "Team Projects Local Hub",
            "My Presets", "User Templates", "Workspaces", "Media Cache Files Presets", "Custom Plugins",
        ] {
            XCTAssertEqual(provider.safety(ofCacheItemNamed: name), .protected, name)
        }
        for name in ["Peak Files", "Metadata Cache", "Analyzer Cache Files", "Media Cache Files 2", "Random"] {
            XCTAssertEqual(provider.safety(ofCacheItemNamed: name), .unknown, name)
        }
    }

    func testAfterEffectsClassificationIsDiskCacheOnly() {
        let provider = AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: URL(fileURLWithPath: "/tmp/none"))
        XCTAssertEqual(provider.safety(ofCacheItemNamed: "Disk Cache - Mac.noindex"), .safeToClear)
        // A computer named "Template Mac" must not turn its own disk cache into "protected".
        XCTAssertEqual(provider.safety(ofCacheItemNamed: "Disk Cache - Template Mac.noindex"), .safeToClear)
        for name in ["Typesupport", "SentryIO-db", "Media Cache Files", "Media Cache"] {
            XCTAssertEqual(provider.safety(ofCacheItemNamed: name), .unknown, name)
        }
    }

    // MARK: Allowlist

    func testStandardAllowlistComesFromDeclarations() {
        XCTAssertTrue(ProviderRegistry.builtInDeclarations.contains { $0 == AdobeCacheProvider.self })
        let home = CacheRootAllowlist.accountHomeDirectory
        let standard = CacheRootAllowlist.standard
        XCTAssertTrue(standard.permits(AdobeCacheProvider.commonURL(home: home)))
        XCTAssertTrue(standard.permits(AdobeCacheProvider.afterEffectsCachesURL(home: home).appendingPathComponent("26.0")))
    }

    func testAllowlistAcceptsOnlyTheDeclaredRoots() throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        try fixture.makeAfterEffects()
        let list = fixture.allowlist
        XCTAssertTrue(list.permits(fixture.common))
        XCTAssertTrue(list.permits(fixture.aeVersion))
        XCTAssertTrue(list.permits(fixture.aeCaches.appendingPathComponent("26.5.1")))

        XCTAssertFalse(list.permits(fixture.aeCaches), "the folder holding the versions")
        XCTAssertFalse(list.permits(fixture.aeVersion.appendingPathComponent(fixture.diskCacheName)), "a folder inside a version")
        XCTAssertFalse(list.permits(fixture.aeCaches.appendingPathComponent("latest")))
        XCTAssertFalse(list.permits(fixture.aeCaches.appendingPathComponent("26.0.bak")))
        XCTAssertFalse(list.permits(fixture.common.appendingPathComponent("Media Cache Files")), "inside Common")
        XCTAssertFalse(list.permits(fixture.common.deletingLastPathComponent()), "Adobe folder itself")
        XCTAssertFalse(list.permits(fixture.home.appendingPathComponent("Documents/Adobe")))
    }

    func testAllowlistDoesNotFollowASymlinkedVersionOutOfTheCacheFolder() throws {
        let fixture = try makeHome()
        let outside = fixture.home.appendingPathComponent("Movies/Important")
        try fixture.folder(outside)
        try FileManager.default.createDirectory(at: fixture.aeCaches, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.aeCaches.appendingPathComponent("28.0"), withDestinationURL: outside
        )
        XCTAssertFalse(fixture.allowlist.permits(fixture.aeCaches.appendingPathComponent("28.0")))
    }

    // MARK: Scan

    func testMediaScanClassifiesEverythingAndHidesTheDatabase() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        let scan = try await AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home).scan()
        let byName = Dictionary(uniqueKeysWithValues: scan.categories.map { ($0.name, $0) })

        XCTAssertNil(byName["Media Cache"], "the database is only cleaned together with the files")
        XCTAssertEqual(byName["Media Cache Files"]?.safety, .safeToClear)
        XCTAssertGreaterThan(byName["Media Cache Files"]?.allocatedBytes ?? 0, 0)
        for name in ["Motion Graphics Templates", "Plug-ins", "LUTs", "My Presets", "ExportSettings"] {
            XCTAssertEqual(byName[name]?.safety, .protected, name)
        }
        XCTAssertEqual(byName["Peak Files"]?.safety, .unknown)
        XCTAssertEqual(scan.categories.filter { $0.safety == .safeToClear }.map(\.name), ["Media Cache Files"])
        XCTAssertTrue(scan.projects.isEmpty)
        XCTAssertEqual(scan.categories.map(\.allocatedBytes), scan.categories.map(\.allocatedBytes).sorted(by: >))
    }

    func testAfterEffectsScanOffersTheDiskCacheOnly() async throws {
        let fixture = try makeHome()
        try fixture.makeAfterEffects()
        let scan = try await AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: fixture.home).scan()
        XCTAssertEqual(scan.categories.filter { $0.safety == .safeToClear }.map(\.name), [fixture.diskCacheName])
        XCTAssertEqual(scan.categories.first { $0.name == "Typesupport" }?.safety, .unknown)
    }

    func testScanThrowsWhenTheFolderIsMissing() async throws {
        let fixture = try makeHome()
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        do {
            _ = try await provider.scan()
            XCTFail("expected an error")
        } catch let error as AdobeProviderError {
            XCTAssertEqual(error, .cacheDirectoryNotFound(provider.location.rootURL))
            let state = await MainActor.run { CleaningViewModel.state(for: error) }
            XCTAssertEqual(state, .notFound)
        }
    }

    func testScanRefusesARootThatIsASymlink() async throws {
        let fixture = try makeHome()
        let elsewhere = fixture.home.appendingPathComponent("Elsewhere")
        try fixture.folder(elsewhere.appendingPathComponent("Media Cache Files"))
        try FileManager.default.createDirectory(at: fixture.common.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.common, withDestinationURL: elsewhere)
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        do {
            _ = try await provider.scan()
            XCTFail("expected an error")
        } catch let error as AdobeProviderError {
            XCTAssertEqual(error, .unsafeCacheLocation(provider.location.rootURL))
        }
    }

    // MARK: Planning and cleaning

    func testMediaCacheFilesAndDatabaseAreCleanedTogether() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let (service, _) = fixture.service()
        let scan = try await provider.scan()
        let files = try XCTUnwrap(scan.categories.first { $0.name == "Media Cache Files" })

        let plan = await service.plan(categories: [files], provider: provider)
        XCTAssertEqual(Set(plan.items.map(\.url.lastPathComponent)), ["Media Cache Files", "Media Cache"])
        XCTAssertTrue(plan.rejected.isEmpty)
        XCTAssertGreaterThan(plan.totalBytes, files.allocatedBytes, "database bytes are counted too")

        let receipt = try await service.stage(plan: plan)
        XCTAssertFalse(fixture.exists(fixture.common.appendingPathComponent("Media Cache Files")))
        XCTAssertFalse(fixture.exists(fixture.common.appendingPathComponent("Media Cache")))
        for kept in ["Motion Graphics Templates", "Plug-ins", "LUTs", "My Presets", "ExportSettings", "Peak Files"] {
            XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent(kept)), kept)
        }

        try await service.undo(receipt)
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Media Cache Files/a.cfa")))
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Media Cache/db.mcdb")))
    }

    func testCommitRemovesCacheAndLeavesUserContent() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let (service, deleter) = fixture.service()
        let files = try await category("Media Cache Files", of: provider)
        let receipt = try await service.stage(plan: await service.plan(categories: [files], provider: provider))
        try await deleter.commit(receipt)

        XCTAssertFalse(fixture.exists(fixture.common.appendingPathComponent("Media Cache Files")))
        XCTAssertFalse(fixture.exists(receipt.pendingURL))
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Plug-ins/effect.plugin")))
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Motion Graphics Templates/title.mogrt")))
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("My Presets/p.prfpset")))
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("LUTs/look.cube")))
    }

    func testPresetsAndPluginsAreRejectedEvenWhenLabelledSafe() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        let provider = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let (service, _) = fixture.service()
        // A caller that wrongly marks user content as safe: the service re-classifies by name.
        let forged = ["Plug-ins", "LUTs", "My Presets", "Motion Graphics Templates", "ExportSettings", "Peak Files"].map {
            CacheCategory(
                url: fixture.common.appendingPathComponent($0), name: $0, allocatedBytes: 1, fileCount: 1,
                safety: .safeToClear, summary: ""
            )
        }
        let plan = await service.plan(categories: forged, provider: provider)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.count, forged.count)
        XCTAssertEqual(Set(plan.rejected.map(\.reason)), [.protectedName, .unknownCategory])

        // A hand-built plan is re-checked at stage time as well.
        let handBuilt = DeletionPlan(
            location: provider.location,
            items: [PlannedItem(url: fixture.common.appendingPathComponent("Plug-ins"), allocatedBytes: 1)],
            rejected: []
        )
        do {
            _ = try await service.stage(plan: handBuilt)
            XCTFail("expected a rejection")
        } catch let error as DeletionError {
            XCTAssertEqual(error, .planRejected(fixture.common.appendingPathComponent("Plug-ins"), .protectedName))
        }
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Plug-ins/effect.plugin")))
    }

    func testAfterEffectsDiskCacheIsCleanedAndNothingElse() async throws {
        let fixture = try makeHome()
        try fixture.makeAfterEffects()
        let provider = AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: fixture.home)
        let (service, deleter) = fixture.service()
        let scan = try await provider.scan()
        let plan = await service.plan(categories: scan.categories, provider: provider)
        XCTAssertEqual(plan.items.map(\.url.lastPathComponent), [fixture.diskCacheName])
        XCTAssertEqual(plan.rejected.map(\.url.lastPathComponent), ["Typesupport"])

        let receipt = try await service.stage(plan: plan)
        try await deleter.commit(receipt)
        XCTAssertFalse(fixture.exists(fixture.aeVersion.appendingPathComponent(fixture.diskCacheName)))
        XCTAssertTrue(fixture.exists(fixture.aeVersion.appendingPathComponent("Typesupport/t.bin")))
    }

    func testNothingIsCleanedWhileAnAdobeAppRuns() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        try fixture.makeAfterEffects()
        let media = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let aeProvider = AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: fixture.home)
        let files = try await category("Media Cache Files", of: media)
        let disk = try await category(fixture.diskCacheName, of: aeProvider)

        for running in ["com.adobe.PremierePro.26", "com.adobe.AfterEffects", "com.adobe.ame.application.26"] {
            let (service, _) = fixture.service(running: [running])
            let mediaPlan = await service.plan(categories: [files], provider: media)
            XCTAssertTrue(mediaPlan.items.isEmpty, running)
            XCTAssertEqual(Set(mediaPlan.rejected.map(\.reason)), [.appRunning], running)
        }
        let (aeService, _) = fixture.service(running: ["com.adobe.AfterEffects"])
        let diskPlan = await aeService.plan(categories: [disk], provider: aeProvider)
        XCTAssertTrue(diskPlan.items.isEmpty)
        XCTAssertTrue(fixture.exists(fixture.common.appendingPathComponent("Media Cache Files")))
    }

    func testUnrelatedAdobeAppsDoNotBlockCleaning() async throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        let media = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let files = try await category("Media Cache Files", of: media)
        let (service, _) = fixture.service(running: ["com.adobe.acc.AdobeCreativeCloud", "com.adobe.ccd.helper", "com.apple.finder"])
        let plan = await service.plan(categories: [files], provider: media)
        XCTAssertFalse(plan.items.isEmpty)
    }

    // MARK: Running-app patterns

    func testBundleIDPatternMatching() {
        typealias Checker = WorkspaceRunningAppChecker
        XCTAssertTrue(Checker.matches(pattern: "com.adobe.PremierePro.*", bundleID: "com.adobe.PremierePro.26"))
        XCTAssertTrue(Checker.matches(pattern: "com.adobe.PremierePro.*", bundleID: "com.adobe.PremierePro.30"))
        XCTAssertFalse(Checker.matches(pattern: "com.adobe.PremierePro.*", bundleID: "com.adobe.PremierePro"))
        XCTAssertFalse(Checker.matches(pattern: "com.adobe.PremierePro.*", bundleID: "com.adobe.AfterEffects"))
        XCTAssertTrue(Checker.matches(pattern: "com.adobe.AfterEffects*", bundleID: "com.adobe.AfterEffects"))
        XCTAssertTrue(Checker.matches(pattern: "com.lemon.lvoverseas", bundleID: "com.lemon.lvoverseas"))
        XCTAssertFalse(Checker.matches(pattern: "com.lemon.lvoverseas", bundleID: "com.lemon.lvoverseas2"))
        XCTAssertFalse(Checker.matches(pattern: "com.adobe.*", bundleID: nil))
    }

    func testCacheLocationCollectsAllBundleIDs() {
        let location = CacheLocation(
            rootURL: URL(fileURLWithPath: "/tmp/x/y"), appBundleID: "a", displayName: "n", additionalBundleIDs: ["b*", "c"]
        )
        XCTAssertEqual(location.allBundleIDs, ["a", "b*", "c"])
        XCTAssertEqual(CacheLocation(rootURL: location.rootURL, appBundleID: nil, displayName: "n").allBundleIDs, [])
    }

    // MARK: Registry

    func testRegistryAddsDiscoveredAdobeProviders() throws {
        let fixture = try makeHome()
        try fixture.makeCommon()
        try fixture.makeAfterEffects()
        let registry = ProviderRegistry(CapCutProvider(userDataURL: fixture.home.appendingPathComponent("CapCut/User Data")))
            .addingAdobe(homeURL: fixture.home)
        XCTAssertEqual(registry.providers.map(\.id), ["capcut", "adobe-media", "adobe-ae-26.0"])
        XCTAssertNotNil(registry.provider(id: "adobe-media"))
    }

    func testRegistryWithoutAdobeFoldersIsUnchanged() throws {
        let fixture = try makeHome()
        let base = ProviderRegistry(CapCutProvider(userDataURL: fixture.home.appendingPathComponent("CapCut/User Data")))
        XCTAssertEqual(base.addingAdobe(homeURL: fixture.home).providers.map(\.id), ["capcut"])
    }

    func testRegistryRejectsAnAdobeProviderTwice() throws {
        let fixture = try makeHome()
        let media = AdobeCacheProvider(kind: .mediaCache, homeURL: fixture.home)
        let registry = try ProviderRegistry(media)
            .adding(AdobeCacheProvider(kind: .afterEffectsDiskCache(version: "26.0"), homeURL: fixture.home))
        XCTAssertThrowsError(try registry.adding(media))
    }
}
