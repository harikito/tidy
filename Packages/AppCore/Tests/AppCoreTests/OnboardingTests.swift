import XCTest
@testable import AppCore

private final class MemoryFlags: FlagStoring {
    var values: [String: Bool] = [:]
    func flag(forKey key: String) -> Bool { values[key] ?? false }
    func setFlag(_ value: Bool, forKey key: String) { values[key] = value }
}

@MainActor
private final class FakeLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .disabled
    var failure: Error?
    var nextStatusOnEnable: LoginItemStatus = .enabled
    func setEnabled(_ enabled: Bool) throws {
        if let failure { throw failure }
        status = enabled ? nextStatusOnEnable : .disabled
    }
}

@MainActor
final class WelcomeModelTests: XCTestCase {
    func testShownOnFirstLaunchOnly() {
        let flags = MemoryFlags()
        let first = WelcomeModel(store: flags)
        XCTAssertTrue(first.isFirstLaunch)
        first.presentIfFirstLaunch()
        XCTAssertTrue(first.isPresented)

        first.dismiss()
        XCTAssertFalse(first.isPresented)

        let second = WelcomeModel(store: flags)
        XCTAssertFalse(second.isFirstLaunch)
        second.presentIfFirstLaunch()
        XCTAssertFalse(second.isPresented, "already seen: no welcome at the next launch")
    }

    func testMenuItemShowsItAgainAndDismissKeepsFlag() {
        let flags = MemoryFlags()
        flags.setFlag(true, forKey: WelcomeModel.seenFlagKey)
        let model = WelcomeModel(store: flags)
        model.present()
        XCTAssertTrue(model.isPresented)
        model.dismiss()
        XCTAssertFalse(model.isPresented)
        XCTAssertFalse(model.isFirstLaunch)
    }

    func testPresentingAloneDoesNotMarkItSeen() {
        let model = WelcomeModel(store: MemoryFlags())
        model.presentIfFirstLaunch()
        XCTAssertTrue(model.isFirstLaunch, "only dismissing marks the welcome as seen")
    }

    func testUserDefaultsStoreRoundTrip() throws {
        let suite = "welcome-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = WelcomeModel(store: defaults)
        XCTAssertTrue(model.isFirstLaunch)
        model.dismiss()
        XCTAssertFalse(WelcomeModel(store: defaults).isFirstLaunch)
    }
}

final class CapCutAccessCheckerTests: XCTestCase {
    private func checker(throwing error: Error?) -> CapCutAccessChecker {
        CapCutAccessChecker(rootURL: URL(fileURLWithPath: "/nonexistent-test-root")) { _ in
            if let error { throw error }
        }
    }

    func testGrantedWhenListingSucceeds() {
        XCTAssertEqual(checker(throwing: nil).check(), .granted)
    }

    func testCocoaPermissionCodesAreDenied() {
        XCTAssertEqual(CocoaError.fileReadNoPermission.rawValue, 257)
        XCTAssertEqual(CocoaError.fileWriteNoPermission.rawValue, 513)
        for code in [257, 513] {
            let error = NSError(domain: NSCocoaErrorDomain, code: code)
            XCTAssertEqual(checker(throwing: error).check(), .denied, "code \(code)")
        }
    }

    func testPosixPermissionCodesAreDenied() {
        for code in [EPERM, EACCES] {
            XCTAssertEqual(checker(throwing: NSError(domain: NSPOSIXErrorDomain, code: Int(code))).check(), .denied)
        }
    }

    func testNestedPermissionErrorIsDenied() {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [NSUnderlyingErrorKey: underlying])
        XCTAssertEqual(checker(throwing: wrapped).check(), .denied)
    }

    func testMissingFolderIsNotInstalled() {
        XCTAssertEqual(checker(throwing: CocoaError(.fileReadNoSuchFile)).check(), .notInstalled)
        XCTAssertEqual(checker(throwing: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))).check(), .notInstalled)
    }

    func testOtherErrorsAreUnreadable() {
        let result = checker(throwing: NSError(domain: NSCocoaErrorDomain, code: 256)).check()
        guard case .unreadable = result else { return XCTFail("expected unreadable, got \(result)") }
    }

    func testRealTemporaryFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("access-\(UUID().uuidString)")
        XCTAssertEqual(CapCutAccessChecker(rootURL: root).check(), .notInstalled)

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(CapCutAccessChecker(rootURL: root).check(), .granted)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        XCTAssertEqual(CapCutAccessChecker(rootURL: root).check(), .denied)
    }

    func testPrivacySettingsURL() {
        XCTAssertEqual(
            PrivacySettings.fullDiskAccessURL?.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        )
    }
}

@MainActor
final class CapCutAccessModelTests: XCTestCase {
    func testRecheckPublishesResultAndPicksUpGrantedAccess() async {
        let state = AccessSwitch()
        let model = CapCutAccessModel(checker: CapCutAccessChecker(rootURL: URL(fileURLWithPath: "/x")) { _ in
            if !state.allowed { throw CocoaError(.fileReadNoPermission) }
        })
        XCTAssertNil(model.access, "nothing shown before the first check")
        await model.recheck()
        XCTAssertEqual(model.access, .denied)
        XCTAssertFalse(model.isChecking)

        state.allowed = true
        await model.recheck()
        XCTAssertEqual(model.access, .granted)
    }
}

private final class AccessSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var allowed: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@MainActor
final class LaunchAtLoginModelTests: XCTestCase {
    func testOffByDefaultAndNothingRegisteredByCreatingTheModel() {
        let login = FakeLoginItem()
        let model = LaunchAtLoginModel(controller: login)
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(login.status, .disabled)
    }

    func testTurningOnAndOff() {
        let login = FakeLoginItem()
        let model = LaunchAtLoginModel(controller: login)
        model.setOn(true)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(login.status, .enabled)
        model.setOn(false)
        XCTAssertFalse(model.isOn)
    }

    func testFailureSnapsBackAndKeepsReason() {
        let login = FakeLoginItem()
        login.failure = CocoaError(.fileWriteNoPermission)
        let model = LaunchAtLoginModel(controller: login)
        model.setOn(true)
        XCTAssertFalse(model.isOn)
        XCTAssertNotNil(model.errorMessage)
        login.failure = nil
        model.setOn(true)
        XCTAssertNil(model.errorMessage)
    }

    func testRequiresApprovalIsOnWithAHint() {
        let login = FakeLoginItem()
        login.nextStatusOnEnable = .requiresApproval
        let model = LaunchAtLoginModel(controller: login)
        model.setOn(true)
        XCTAssertTrue(model.isOn)
        XCTAssertTrue(model.needsApproval)
    }

    func testRefreshFollowsSystemChanges() {
        let login = FakeLoginItem()
        let model = LaunchAtLoginModel(controller: login)
        login.status = .enabled
        model.refresh()
        XCTAssertTrue(model.isOn)
    }
}
