import XCTest
@testable import AppCore

private struct FakeApps: RunningAppChecking {
    let running: Set<String>
    func isRunning(bundleID: String) -> Bool {
        running.contains { WorkspaceRunningAppChecker.matches(pattern: bundleID, bundleID: $0) }
    }
}

private struct FakeDisk: DiskSpaceProviding {
    func currentDiskSpace() -> DiskSpace? { DiskSpace(availableBytes: 250_000_000_000, totalBytes: 1_000_000_000_000) }
}

/// A provider whose scan always fails with `error`; its folder is never created or read.
private struct FailingProvider: CacheProvider {
    let id: String
    let displayName: String
    let location: CacheLocation
    let error: Error

    init(id: String, root: URL, error: Error) {
        self.id = id
        displayName = id
        location = CacheLocation(rootURL: root, appBundleID: nil, displayName: id)
        self.error = error
    }

    func scan() async throws -> ProviderScan { throw error }
    func safety(ofCacheItemNamed name: String) -> CacheSafety { .unknown }
}

/// The one panel screen: which editors it shows, their checkboxes, the amount and the clean of the checked
/// editors. Fake CapCut and Adobe folders live under a temporary home; real user folders are never touched.
@MainActor
final class PanelEditorsTests: XCTestCase {
    private var home = URL(fileURLWithPath: NSTemporaryDirectory())
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("PanelEditorsTests-\(UUID().uuidString)")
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

    private func exists(_ relative: String) -> Bool { fileManager.fileExists(atPath: home.appendingPathComponent(relative).path) }

    private func makeModel(_ provider: any CacheProvider, running: Set<String>) -> CleaningViewModel {
        let log = home.appendingPathComponent("log.jsonl")
        let deleter = SafeDeleter(runningChecker: FakeApps(running: running), journal: DeletionJournal(fileURL: log))
        return CleaningViewModel(
            provider: provider,
            service: CleaningService(deleter: deleter),
            runningChecker: FakeApps(running: running), diskSpaceProvider: FakeDisk(),
            undoWindow: .milliseconds(150), tickInterval: .milliseconds(30), progressMinimumDuration: 0.01
        )
    }

    private func makeCoordinator(adobe: Bool = true, running: Set<String> = []) -> CleaningCoordinator {
        let registry = ProviderRegistry.builtIn(capCutUserDataURL: userData, adobeHomeURL: adobe ? home : nil)
        return CleaningCoordinator(registry: registry) { self.makeModel($0, running: running) }
    }

    /// CapCut with cache, the Adobe Media Cache with cache, After Effects 26.0 with an empty disk cache.
    private func makeFixtures() throws {
        try write("CapCut/User Data/Cache/effect/e.bin", bytes: 8192)
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa", bytes: 20_000)
        try fileManager.createDirectory(
            at: home.appendingPathComponent("Library/Caches/Adobe/After Effects/26.0/Disk Cache - Mac.noindex"),
            withIntermediateDirectories: true
        )
    }

    // MARK: Which editors are shown

    func testShowsOnlyEditorsWithSomethingToClean() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()

        XCTAssertEqual(coordinator.editorRows.map(\.id), ["capcut", "adobe-media", "adobe-ae-26.0"])
        XCTAssertEqual(coordinator.shownEditorRows.map(\.id), ["capcut", "adobe-media"], "the empty disk cache is hidden")
        XCTAssertTrue(coordinator.shownEditorRows.allSatisfy { $0.cleanableBytes > 0 && $0.statusText == nil })
        XCTAssertEqual(coordinator.panelContent, .editors)
    }

    func testMissingEditorIsHidden() async throws {
        try write("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa")
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        XCTAssertEqual(coordinator.editorRows.first?.status, .notFound)
        XCTAssertEqual(coordinator.shownEditorRows.map(\.id), ["adobe-media"])
    }

    func testOnlyProtectedContentIsHidden() async throws {
        // Plug-ins are never cleaned: an editor holding nothing else has nothing to show.
        try write("Library/Application Support/Adobe/Common/Plug-ins/p.plugin", bytes: 50_000)
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        let media = try XCTUnwrap(coordinator.editorRows.first { $0.id == "adobe-media" })
        XCTAssertEqual(media.cleanableBytes, 0)
        XCTAssertFalse(media.isShown)
        XCTAssertEqual(coordinator.panelContent, .allClean)
    }

    func testSingleInstalledEditorKeepsItsRow() async throws {
        try write("CapCut/User Data/Cache/effect/e.bin")
        let coordinator = makeCoordinator(adobe: false)
        await coordinator.prepareAll()
        XCTAssertFalse(coordinator.hasChoice)
        XCTAssertEqual(coordinator.shownEditorRows.map(\.id), ["capcut"])
        XCTAssertEqual(coordinator.checkedBytes, coordinator.activeModel.cleanableBytes)
    }

    func testNothingToShowIsAllClean() async throws {
        try fileManager.createDirectory(at: userData.appendingPathComponent("Cache/effect"), withIntermediateDirectories: true)
        let coordinator = makeCoordinator()
        XCTAssertEqual(coordinator.panelContent, .measuring, "before the first scan")
        await coordinator.prepareAll()
        XCTAssertTrue(coordinator.shownEditorRows.isEmpty)
        XCTAssertEqual(coordinator.panelContent, .allClean)
        XCTAssertEqual(coordinator.checkedBytes, 0)
        XCTAssertFalse(coordinator.canClean)
        XCTAssertFalse(coordinator.canCleanByGesture)
    }

    func testRunningEditorIsShownWithItsStatusAndIsNotCleaned() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator(running: ["com.lemon.lvoverseas"])
        await coordinator.prepareAll()

        let capCut = try XCTUnwrap(coordinator.shownEditorRows.first { $0.id == "capcut" })
        XCTAssertTrue(capCut.needsAttention)
        XCTAssertFalse(capCut.canBeChecked)
        XCTAssertEqual(capCut.statusText, PanelText.rowRunning)
        XCTAssertEqual(coordinator.checkedModels.map(\.provider.id), ["adobe-media"])
        XCTAssertNil(coordinator.cleanDisabledReason, "the other editor can still be cleaned")

        coordinator.toggleChecked(providerID: "adobe-media")
        let capCutModel = try XCTUnwrap(coordinator.model(forProviderID: "capcut"))
        XCTAssertEqual(coordinator.cleanDisabledReason, capCutModel.appRunningText)
    }

    func testNoAccessAndReadErrorsAreShownWithAShortStatus() async throws {
        try write("CapCut/User Data/Cache/effect/e.bin")
        let registry = try ProviderRegistry.builtIn(capCutUserDataURL: userData)
            .adding(FailingProvider(id: "locked", root: home.appendingPathComponent("locked"), error: CocoaError(.fileReadNoPermission)))
            .adding(FailingProvider(id: "broken", root: home.appendingPathComponent("broken"), error: CocoaError(.fileReadCorruptFile)))
        let coordinator = CleaningCoordinator(registry: registry) { self.makeModel($0, running: []) }
        await coordinator.prepareAll()

        let rows = coordinator.shownEditorRows
        XCTAssertEqual(rows.map(\.id), ["capcut", "locked", "broken"])
        XCTAssertEqual(rows.map(\.statusText), [nil, PanelText.rowNoAccess, PanelText.rowFailed])
        XCTAssertEqual(rows.map(\.canBeChecked), [true, false, false])
        XCTAssertEqual(coordinator.checkedModels.map(\.provider.id), ["capcut"])
    }

    func testOnlyALockedEditorExplainsWhereToFixAccess() async throws {
        let registry = try ProviderRegistry.builtIn(capCutUserDataURL: userData)
            .adding(FailingProvider(id: "locked", root: home.appendingPathComponent("locked"), error: CocoaError(.fileReadNoPermission)))
        let coordinator = CleaningCoordinator(registry: registry) { self.makeModel($0, running: []) }
        await coordinator.prepareAll()
        XCTAssertEqual(coordinator.cleanDisabledReason, PanelText.noAccessHint)
    }

    // MARK: Checkboxes

    func testEveryShownEditorIsCheckedByDefaultAndTheAmountIsTheirSum() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()

        XCTAssertTrue(coordinator.shownEditorRows.allSatisfy(\.isChecked))
        XCTAssertEqual(coordinator.checkedBytes, coordinator.totalCleanableBytes)
        XCTAssertNil(coordinator.cleanDisabledReason)
        XCTAssertTrue(coordinator.canCleanByGesture)
    }

    func testUncheckingAnEditorTakesItOutOfTheAmountAndThePlan() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        let capCutBytes = try XCTUnwrap(coordinator.model(forProviderID: "capcut")).cleanableBytes

        coordinator.toggleChecked(providerID: "adobe-media")
        XCTAssertEqual(coordinator.shownEditorRows.map(\.isChecked), [true, false])
        XCTAssertEqual(coordinator.checkedBytes, capCutBytes)

        coordinator.requestCleanAll()
        guard case .confirming(let plan) = coordinator.cleanAllState else { return XCTFail("expected a confirmation") }
        XCTAssertEqual(plan.entries.map(\.id), ["capcut"])
        XCTAssertEqual(coordinator.confirmingBytes, capCutBytes)

        // Locked while the confirmation is open.
        coordinator.toggleChecked(providerID: "capcut")
        XCTAssertTrue(coordinator.isChecked(providerID: "capcut"))
        coordinator.cancelCleanAll()
    }

    func testNothingCheckedExplainsWhy() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.toggleChecked(providerID: "capcut")
        coordinator.toggleChecked(providerID: "adobe-media")

        XCTAssertEqual(coordinator.checkedBytes, 0)
        XCTAssertEqual(coordinator.cleanDisabledReason, PanelText.nothingChecked)
        XCTAssertFalse(coordinator.canCleanByGesture)
        coordinator.requestCleanAll()
        XCTAssertEqual(coordinator.cleanAllState, .idle)

        coordinator.toggleChecked(providerID: "capcut")
        XCTAssertNil(coordinator.cleanDisabledReason)
    }

    // MARK: Cleaning the checked editors

    func testGestureCleansOnlyTheCheckedEditors() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.toggleChecked(providerID: "capcut")

        await coordinator.cleanCheckedFromGesture()
        // Returns once the first editor is staged; its undo window is open.
        XCTAssertEqual(coordinator.activeModel.provider.id, "adobe-media")
        XCTAssertNotNil(coordinator.activeModel.undoBanner)
        while coordinator.isCleaningAll { try await Task.sleep(for: .milliseconds(20)) }

        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertEqual(summary.items.map(\.id), ["adobe-media"])
        XCTAssertFalse(exists("Library/Application Support/Adobe/Common/Media Cache Files"))
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"), "the unchecked editor is left alone")
    }

    func testGestureWithTwoClicksSettingOnlyOpensTheConfirmation() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.confirmsGestureWithTwoClicks = true

        await coordinator.cleanCheckedFromGesture()
        XCTAssertTrue(coordinator.isConfirmingClean, "the swipe asks the same question as the button")
        XCTAssertNotNil(coordinator.confirmingBytes)
        XCTAssertFalse(coordinator.isCleaningAll)
        XCTAssertNil(coordinator.activeModel.undoBanner, "nothing was staged")
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"))
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"))
        coordinator.cancelCleanAll()
    }

    func testGestureWithTwoClicksSettingOffCleansAsBefore() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.confirmsGestureWithTwoClicks = false

        await coordinator.cleanCheckedFromGesture()
        XCTAssertFalse(coordinator.isConfirmingClean)
        XCTAssertNotNil(coordinator.activeModel.undoBanner, "the swipe started the clean right away")
        while coordinator.isCleaningAll { try await Task.sleep(for: .milliseconds(20)) }

        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertEqual(Set(summary.items.map(\.id)), ["capcut", "adobe-media"])
    }

    func testGestureIsRefusedWhenNothingCanBeCleaned() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()
        coordinator.toggleChecked(providerID: "capcut")
        coordinator.toggleChecked(providerID: "adobe-media")

        await coordinator.cleanCheckedFromGesture()
        XCTAssertEqual(coordinator.cleanAllState, .idle)
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"))
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"))
    }

    func testUndoDuringARunLeavesTheNextEditorsAlone() async throws {
        try makeFixtures()
        let coordinator = makeCoordinator()
        await coordinator.prepareAll()

        await coordinator.cleanCheckedFromGesture()
        let first = coordinator.activeModel
        XCTAssertEqual(first.provider.id, "capcut")
        await first.undo()
        while coordinator.isCleaningAll { try await Task.sleep(for: .milliseconds(20)) }

        guard case .finished(let summary) = coordinator.cleanAllState else { return XCTFail("expected a result") }
        XCTAssertEqual(summary.items.map(\.id), ["capcut"])
        XCTAssertEqual(summary.items.first?.outcome, .undone)
        XCTAssertTrue(summary.stoppedEarly)
        XCTAssertTrue(exists("CapCut/User Data/Cache/effect/e.bin"), "restored")
        XCTAssertTrue(exists("Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"), "never started")
    }
}
