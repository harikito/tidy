import XCTest
@testable import AppCore

final class SingleInstanceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testAloneProceeds() {
        XCTAssertEqual(SingleInstancePolicy.decide(running: [], ownPID: 10, ownLaunchDate: t0, isExempt: false), .proceed)
    }

    func testOwnPIDInTheListIsIgnored() {
        let running = [RunningInstance(pid: 10, launchDate: t0)]
        XCTAssertEqual(SingleInstancePolicy.decide(running: running, ownPID: 10, ownLaunchDate: t0, isExempt: false), .proceed)
    }

    func testLaterCopyYieldsToTheOlderOne() {
        let running = [RunningInstance(pid: 5, launchDate: t0), RunningInstance(pid: 10, launchDate: t0.addingTimeInterval(3))]
        XCTAssertEqual(
            SingleInstancePolicy.decide(running: running, ownPID: 10, ownLaunchDate: t0.addingTimeInterval(3), isExempt: false),
            .yieldToExisting
        )
        XCTAssertEqual(SingleInstancePolicy.decide(running: running, ownPID: 5, ownLaunchDate: t0, isExempt: false), .proceed)
    }

    func testSimultaneousStartKeepsExactlyOne() {
        let running = [RunningInstance(pid: 7, launchDate: t0), RunningInstance(pid: 9, launchDate: t0)]
        let decisions = running.map {
            SingleInstancePolicy.decide(running: running, ownPID: $0.pid, ownLaunchDate: $0.launchDate, isExempt: false)
        }
        XCTAssertEqual(decisions, [.proceed, .yieldToExisting])
    }

    func testMissingLaunchDatesFallBackToPID() {
        let running = [RunningInstance(pid: 7, launchDate: nil), RunningInstance(pid: 9, launchDate: nil)]
        XCTAssertEqual(SingleInstancePolicy.decide(running: running, ownPID: 9, ownLaunchDate: nil, isExempt: false), .yieldToExisting)
        XCTAssertEqual(SingleInstancePolicy.decide(running: running, ownPID: 7, ownLaunchDate: nil, isExempt: false), .proceed)
    }

    func testExemptModeNeverYields() {
        let running = [RunningInstance(pid: 5, launchDate: t0)]
        XCTAssertEqual(
            SingleInstancePolicy.decide(running: running, ownPID: 10, ownLaunchDate: t0.addingTimeInterval(9), isExempt: true), .proceed
        )
    }

    func testPanelSizeParsing() {
        XCTAssertEqual(PanelSizeOverride.parse("360x300"), CGSize(width: 360, height: 300))
        XCTAssertEqual(PanelSizeOverride.parse(" 323X300 "), CGSize(width: 323, height: 300))
        XCTAssertEqual(PanelSizeOverride.parse("280x240"), CGSize(width: 280, height: 240))
        XCTAssertEqual(PanelSizeOverride.parse("420x440"), CGSize(width: 420, height: 440))
        for bad in [nil, "", "360", "360x", "x300", "abc", "360x300x1", "360,300", "-360x300"] {
            XCTAssertNil(PanelSizeOverride.parse(bad), "\(bad ?? "nil")")
        }
        for outside in ["279x300", "421x300", "360x239", "360x441", "0x0"] {
            XCTAssertNil(PanelSizeOverride.parse(outside), outside)
        }
    }
}
