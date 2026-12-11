import XCTest
@testable import AppCore

private struct NothingRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

/// Lists the direct children of a temporary folder as cache categories, classified by CapCut's policy.
private struct TempProvider: CacheProvider {
    let id: String
    let displayName: String
    let location: CacheLocation

    init(id: String, displayName: String, root: URL) {
        self.id = id
        self.displayName = displayName
        location = CacheLocation(rootURL: root, appBundleID: nil, displayName: displayName)
    }

    func scan() async throws -> ProviderScan {
        let children = try FileManager.default.contentsOfDirectory(at: location.rootURL, includingPropertiesForKeys: nil)
        let categories = children.map { url -> CacheCategory in
            let size = DirectorySizer.measure(url)
            let name = url.lastPathComponent
            return CacheCategory(
                url: url, name: name, allocatedBytes: size.allocatedBytes, fileCount: size.fileCount,
                safety: CapCutCachePolicy.safety(ofItemNamed: name), summary: ""
            )
        }
        return ProviderScan(categories: categories, projects: [])
    }

    func safety(ofCacheItemNamed name: String) -> CacheSafety { CapCutCachePolicy.safety(ofItemNamed: name) }
}

private struct Providers {
    let alpha: TempProvider
    let beta: TempProvider
}

/// A provider type that declares one root, to test the allowlist built from declarations.
private enum DeclaredOnly: CacheRootDeclaring {
    static var allowlistRules: [CacheRootAllowlist.Rule] {
        [.exactly(FileManager.default.temporaryDirectory.appendingPathComponent("DeclaredOnly-root/Cache"))]
    }
}

/// Providers must not see or change each other's folders, selection or state, and the allowlist must come
/// from static declarations, not from whatever a provider instance reports. Temporary folders only.
@MainActor
final class ProviderIsolationTests: XCTestCase {
    /// Expected text below is Russian: look it up in `ru` whatever the language of this Mac.
    override func setUp() {
        super.setUp()
        L10n.pinLanguage("ru")
    }

    private var base = URL(fileURLWithPath: NSTemporaryDirectory())
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("ProviderIsolationTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        base = tmp.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: base)
    }

    // MARK: - Helpers

    private func makeCache(_ owner: String, folders: [String]) throws -> URL {
        let root = base.appendingPathComponent("\(owner)/Cache", isDirectory: true)
        for name in folders {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 4096).write(to: folder.appendingPathComponent("data.bin"))
        }
        return root
    }

    private func exists(_ url: URL) -> Bool { (try? fileManager.attributesOfItem(atPath: url.path)) != nil }

    private func makeModel(_ provider: any CacheProvider) -> CleaningViewModel {
        let deleter = SafeDeleter(
            runningChecker: NothingRunning(),
            journal: DeletionJournal(fileURL: base.appendingPathComponent("\(provider.id)-log.jsonl")),
            allowlist: .standard
        )
        return CleaningViewModel(
            provider: provider, service: CleaningService(deleter: deleter), runningChecker: NothingRunning(),
            diskSpaceProvider: FakeDisk(), undoWindow: .seconds(30), progressMinimumDuration: 0.01
        )
    }

    private func makeCoordinator() throws -> (coordinator: CleaningCoordinator, providers: Providers) {
        let alpha = TempProvider(id: "alpha", displayName: "Alpha", root: try makeCache("alpha", folders: ["effect", "music"]))
        let beta = TempProvider(id: "beta", displayName: "Beta", root: try makeCache("beta", folders: ["effect", "music"]))
        let registry = try ProviderRegistry(alpha).adding(beta)
        return (CleaningCoordinator(registry: registry) { self.makeModel($0) }, Providers(alpha: alpha, beta: beta))
    }

    // MARK: - Registry

    func testRegistryRejectsDuplicateIDsAndOverlappingRoots() throws {
        let one = TempProvider(id: "one", displayName: "One", root: try makeCache("one", folders: ["effect"]))
        let sameID = TempProvider(id: "one", displayName: "Other", root: try makeCache("other", folders: ["effect"]))
        let sameRoot = TempProvider(id: "two", displayName: "Two", root: one.location.rootURL)
        let nested = TempProvider(
            id: "three", displayName: "Three", root: one.location.rootURL.appendingPathComponent("effect")
        )
        let parent = TempProvider(id: "four", displayName: "Four", root: one.location.rootURL.deletingLastPathComponent())
        let registry = ProviderRegistry(one)

        XCTAssertThrowsError(try registry.adding(sameID)) { XCTAssertEqual($0 as? ProviderRegistryError, .duplicateID("one")) }
        for clash in [sameRoot, nested, parent] {
            XCTAssertThrowsError(try registry.adding(clash)) {
                XCTAssertEqual($0 as? ProviderRegistryError, .overlappingRoots("one", clash.id))
            }
        }
        let sibling = TempProvider(id: "five", displayName: "Five", root: try makeCache("five", folders: ["effect"]))
        XCTAssertEqual(try registry.adding(sibling).providers.map(\.id), ["one", "five"])
    }

    func testRegistryFindsProvidersByIDAndLocation() throws {
        let (coordinator, providers) = try makeCoordinator()
        let (alpha, beta) = (providers.alpha, providers.beta)
        let registry = coordinator.registry
        XCTAssertEqual(registry.provider(id: "beta")?.id, "beta")
        XCTAssertNil(registry.provider(id: "missing"))
        XCTAssertEqual(registry.provider(owning: alpha.location)?.id, "alpha")
        XCTAssertEqual(registry.provider(owning: beta.location)?.id, "beta")
    }

    // MARK: - Allowlist from declarations

    func testAllowlistContainsOnlyDeclaredRootsUnlessTemporaryFolderIsRequested() {
        let declared = CacheRootAllowlist(declaring: [DeclaredOnly.self])
        XCTAssertTrue(declared.permits(FileManager.default.temporaryDirectory.appendingPathComponent("DeclaredOnly-root/Cache")))
        XCTAssertFalse(declared.permits(base.appendingPathComponent("alpha/Cache")))
        XCTAssertTrue(
            CacheRootAllowlist(declaring: [DeclaredOnly.self], includingTemporaryDirectory: true)
                .permits(base.appendingPathComponent("alpha/Cache"))
        )
    }

    func testStandardAllowlistIsBuiltFromBuiltInDeclarations() {
        let standard = CacheRootAllowlist.standard
        for rule in CapCutProvider.allowlistRules {
            guard case .exactly(let root) = rule else { return XCTFail("CapCut declares exact roots") }
            XCTAssertTrue(standard.permits(root))
        }
        let home = CacheRootAllowlist.accountHomeDirectory
        XCTAssertFalse(standard.permits(home.appendingPathComponent("Movies/Other/Cache")))
        XCTAssertFalse(standard.permits(home))
        XCTAssertEqual(ProviderRegistry.builtInDeclarations.count, 2)
    }

    /// `swift test` always builds with `DEBUG`, so the Release branch of `standard` cannot run here. `release` is
    /// what that branch returns; `Scripts/build.sh` also checks the Release binary for the sandbox path.
    func testReleaseAllowlistHasNoTemporaryOrSandboxRoot() {
        let release = CacheRootAllowlist.release
        let temporaryFixture = FileManager.default.temporaryDirectory.appendingPathComponent("Fixture/Cache")
        let sandbox = CacheRootAllowlist.accountHomeDirectory
            .appendingPathComponent("capcut-sandbox-data/Cache", isDirectory: true)

        XCTAssertFalse(release.permits(temporaryFixture))
        XCTAssertFalse(release.permits(base.appendingPathComponent("alpha/Cache")))
        XCTAssertFalse(release.permits(sandbox))
        for rule in CacheRootAllowlist.developmentRules {
            XCTAssertFalse(release.rules.contains(rule), "\(rule)")
        }
        let capCut = CacheRootAllowlist.accountHomeDirectory
            .appendingPathComponent("Movies/CapCut/User Data/Cache", isDirectory: true)
        XCTAssertTrue(release.permits(capCut))
    }

    func testDebugAllowlistAddsTemporaryAndSandboxRoots() {
        let standard = CacheRootAllowlist.standard
        XCTAssertEqual(standard.rules, CacheRootAllowlist.release.rules + CacheRootAllowlist.developmentRules)
        XCTAssertTrue(standard.permits(FileManager.default.temporaryDirectory.appendingPathComponent("Fixture/Cache")))
        XCTAssertTrue(standard.permits(
            CacheRootAllowlist.accountHomeDirectory.appendingPathComponent("capcut-sandbox-data/Cache", isDirectory: true)
        ))
    }

    func testDeleterRefusesALocationThatNoDeclarationNames() async throws {
        let rogue = TempProvider(id: "rogue", displayName: "Rogue", root: try makeCache("rogue", folders: ["effect"]))
        let narrow = CacheRootAllowlist(declaring: [DeclaredOnly.self])
        let deleter = SafeDeleter(
            runningChecker: NothingRunning(),
            journal: DeletionJournal(fileURL: base.appendingPathComponent("log.jsonl")), allowlist: narrow
        )
        let entry = CacheEntry(url: rogue.location.rootURL.appendingPathComponent("effect"), allocatedBytes: 1, fileCount: 1)

        let plan = await deleter.plan(entries: [entry], in: rogue.location)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.rejected.map(\.reason), [.outsideWhitelist])
        XCTAssertTrue(exists(entry.url))
    }

    // MARK: - Coordinator isolation

    func testCoordinatorBuildsOneModelPerProviderAndShowsTheFirst() throws {
        let coordinator = try makeCoordinator().coordinator
        XCTAssertEqual(coordinator.models.map(\.provider.id), ["alpha", "beta"])
        XCTAssertEqual(coordinator.activeModel.provider.id, "alpha")
        XCTAssertTrue(coordinator.select(providerID: "beta"))
        XCTAssertEqual(coordinator.activeModel.provider.id, "beta")
        XCTAssertFalse(coordinator.select(providerID: "missing"))
        XCTAssertEqual(coordinator.activeModel.provider.id, "beta")
    }

    func testSelectionAndScansAreIndependentPerProvider() async throws {
        let coordinator = try makeCoordinator().coordinator
        let alpha = try XCTUnwrap(coordinator.model(forProviderID: "alpha"))
        let beta = try XCTUnwrap(coordinator.model(forProviderID: "beta"))
        await alpha.panelDidAppear()
        await beta.panelDidAppear()
        XCTAssertEqual(alpha.selectedCategories.count, 2)
        XCTAssertEqual(beta.selectedCategories.count, 2)

        alpha.toggle(try XCTUnwrap(alpha.cleanableCategories.first { $0.name == "effect" }))

        XCTAssertEqual(alpha.selectedCategories.map(\.name), ["music"])
        XCTAssertEqual(beta.selectedCategories.count, 2, "unchecking in one provider never changes another")
        XCTAssertTrue(alpha.cleanableCategories.allSatisfy { $0.url.path.contains("/alpha/") })
        XCTAssertTrue(beta.cleanableCategories.allSatisfy { $0.url.path.contains("/beta/") })
    }

    func testCleaningOneProviderLeavesTheOthersFilesAndStateAlone() async throws {
        let (coordinator, providers) = try makeCoordinator()
        let (alpha, beta) = (providers.alpha, providers.beta)
        let alphaModel = try XCTUnwrap(coordinator.model(forProviderID: "alpha"))
        let betaModel = try XCTUnwrap(coordinator.model(forProviderID: "beta"))
        await alphaModel.panelDidAppear()
        await betaModel.panelDidAppear()

        alphaModel.requestClean()
        await alphaModel.confirmClean()

        XCTAssertFalse(exists(alpha.location.rootURL.appendingPathComponent("effect")))
        XCTAssertTrue(exists(beta.location.rootURL.appendingPathComponent("effect")))
        XCTAssertTrue(exists(beta.location.rootURL.appendingPathComponent("music")))
        XCTAssertEqual(betaModel.selectedCategories.count, 2)
        XCTAssertNil(betaModel.undoBanner)

        await alphaModel.undo()
        XCTAssertTrue(exists(alpha.location.rootURL.appendingPathComponent("effect")))
    }

    func testOnlyOneProviderCanCleanAtATime() async throws {
        let coordinator = try makeCoordinator().coordinator
        let alphaModel = try XCTUnwrap(coordinator.model(forProviderID: "alpha"))
        let betaModel = try XCTUnwrap(coordinator.model(forProviderID: "beta"))
        await alphaModel.panelDidAppear()
        await betaModel.panelDidAppear()
        XCTAssertTrue(betaModel.canClean)
        XCTAssertFalse(coordinator.isAnyBusy)

        alphaModel.requestClean()
        await alphaModel.confirmClean()
        XCTAssertNotNil(alphaModel.undoBanner, "alpha is inside its undo window")
        XCTAssertTrue(coordinator.isAnyBusy)
        XCTAssertFalse(betaModel.canClean)
        XCTAssertEqual(betaModel.cleanDisabledReason, "Идёт очистка: Alpha")

        await alphaModel.undo()
        XCTAssertFalse(coordinator.isAnyBusy)
        XCTAssertTrue(betaModel.canClean)
    }

    func testSwitchingAwayFromABusyProviderIsRefused() async throws {
        let coordinator = try makeCoordinator().coordinator
        let alphaModel = try XCTUnwrap(coordinator.model(forProviderID: "alpha"))
        await alphaModel.panelDidAppear()
        alphaModel.requestClean()
        await alphaModel.confirmClean()
        XCTAssertTrue(alphaModel.isBusy)

        XCTAssertFalse(coordinator.select(providerID: "beta"))
        XCTAssertTrue(coordinator.activeModel === alphaModel)
        await alphaModel.undo()
    }
}
