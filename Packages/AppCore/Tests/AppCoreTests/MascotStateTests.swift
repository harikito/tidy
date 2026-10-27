import XCTest
@testable import AppCore

final class MascotStateTests: XCTestCase {
    private func state(_ bytes: Int64, _ model: CleaningStageModel = CleaningStageModel()) -> MascotState {
        MascotState(totalCleanableBytes: bytes, stage: model.stage)
    }

    func testZeroBytesSleeps() {
        XCTAssertEqual(state(0), .sleeping)
    }

    func testAnyBytesWakeUp() {
        XCTAssertEqual(state(1), .awake)
    }

    func testSwipeThenSuccessThenWindowExpired() {
        var stage = CleaningStageModel()
        stage.send(.dragBegan)
        XCTAssertEqual(state(500, stage), .interacting)
        stage.send(.cleanStarted)
        stage.send(.progressStarted)
        XCTAssertEqual(state(500, stage), .interacting)
        stage.send(.staged)
        // The cache is already empty during the undo window; the celebration still wins over sleeping.
        XCTAssertEqual(state(0, stage), .celebrating)
        stage.send(.windowExpired)
        XCTAssertEqual(state(0, stage), .sleeping)
    }

    func testCancelledDragReturnsToAwake() {
        var stage = CleaningStageModel()
        stage.send(.dragBegan)
        stage.send(.dragCancelled)
        XCTAssertEqual(state(10, stage), .awake)
    }

    func testUndoLeavesCelebration() {
        var stage = CleaningStageModel()
        for event in [CleaningStageModel.Event.dragBegan, .cleanStarted, .progressStarted, .staged, .undoPressed] {
            stage.send(event)
        }
        XCTAssertEqual(state(10, stage), .awake)
    }

    func testGaze() {
        XCTAssertEqual(MascotState.gaze(activeIndex: 0, count: 3), -1)
        XCTAssertEqual(MascotState.gaze(activeIndex: 1, count: 3), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: 2, count: 3), 1)
        XCTAssertEqual(MascotState.gaze(activeIndex: 0, count: 1), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: nil, count: 3), 0)
    }
}
