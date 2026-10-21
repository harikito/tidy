import XCTest
@testable import AppCore

final class SmokeTests: XCTestCase {
    func testModuleImports() {
        XCTAssertEqual(AppCoreInfo.moduleName, "AppCore")
    }
}
