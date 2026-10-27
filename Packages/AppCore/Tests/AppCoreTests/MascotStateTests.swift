import XCTest
@testable import AppCore

final class MascotStateTests: XCTestCase {
    private func state(_ bytes: Int64, _ model: CleaningStageModel = CleaningStageModel(), cleaningAll: Bool = false) -> MascotState {
        MascotState(totalCleanableBytes: bytes, stage: model.stage, isCleaningAll: cleaningAll)
    }

    private func staged(_ events: [CleaningStageModel.Event]) -> CleaningStageModel {
        var stage = CleaningStageModel()
        for event in events { XCTAssertTrue(stage.send(event), "refused \(event)") }
        return stage
    }

    private let toSuccess: [CleaningStageModel.Event] = [.dragBegan, .cleanStarted, .progressStarted, .staged]

    func testZeroBytesSleeps() {
        XCTAssertEqual(state(0), .sleeping)
    }

    func testAnyBytesWakeUp() {
        XCTAssertEqual(state(1), .awake)
        XCTAssertEqual(state(.max), .awake)
    }

    func testOnlySleepingBreathes() {
        XCTAssertTrue(MascotState.sleeping.breathes)
        for mood in [MascotState.awake, .interacting, .celebrating] { XCTAssertFalse(mood.breathes) }
    }

    func testSwipeThenSuccessThenWindowExpired() {
        var stage = CleaningStageModel()
        stage.send(.dragBegan)
        XCTAssertEqual(state(500, stage), .interacting)
        stage.send(.cleanStarted)
        XCTAssertEqual(state(500, stage), .interacting)
        stage.send(.progressStarted)
        XCTAssertEqual(state(500, stage), .interacting)
        stage.send(.staged)
        // The cache is already empty during the undo window; the celebration still wins over sleeping.
        XCTAssertEqual(state(0, stage), .celebrating)
        stage.send(.windowExpired)
        XCTAssertEqual(state(0, stage), .sleeping)
    }

    func testCelebrationHoldsForAnySizeDuringUndoWindow() {
        let stage = staged(toSuccess)
        for bytes: Int64 in [0, 1, 10_000_000_000] {
            XCTAssertEqual(state(bytes, stage), .celebrating)
            XCTAssertEqual(state(bytes, stage, cleaningAll: true), .celebrating)
        }
    }

    func testCancelledDragReturnsToAwake() {
        var stage = CleaningStageModel()
        stage.send(.dragBegan)
        stage.send(.dragCancelled)
        XCTAssertEqual(state(10, stage), .awake)
    }

    func testDragOnEmptyCacheStillInteractsThenSleepsAgain() {
        var stage = CleaningStageModel()
        stage.send(.dragBegan)
        XCTAssertEqual(state(0, stage), .interacting)
        stage.send(.dragCancelled)
        XCTAssertEqual(state(0, stage), .sleeping)
    }

    func testImmediateUndoGoesStraightBackToAwake() {
        var stage = staged(toSuccess)
        stage.send(.undoPressed)
        XCTAssertEqual(stage.stage, .restoring)
        XCTAssertEqual(state(10, stage), .awake)
        stage.send(.restored)
        XCTAssertEqual(state(10, stage), .awake)
        stage.send(.restoredNoticeEnded)
        XCTAssertEqual(state(10, stage), .awake)
    }

    func testFailedCleanLeavesInteracting() {
        var stage = staged([.dragBegan, .cleanStarted])
        stage.send(.failed)
        XCTAssertNotEqual(state(10, stage), .interacting)
        XCTAssertNotEqual(state(10, stage), .celebrating)
    }

    func testPanelClosedMidDragDropsInteracting() {
        var stage = staged([.dragBegan])
        stage.send(.panelClosed)
        XCTAssertEqual(state(10, stage), .awake)
    }

    func testSpaceChangeKeepsMood() {
        var stage = staged(toSuccess)
        stage.send(.spaceChanged)
        XCTAssertEqual(state(0, stage), .celebrating)
    }

    func testCleanAllStaysBusyBetweenEditors() {
        // Between two editors the active model is back on the card with bytes still to clean (or none).
        XCTAssertEqual(state(10, cleaningAll: true), .interacting)
        XCTAssertEqual(state(0, cleaningAll: true), .interacting)
        XCTAssertEqual(state(0, cleaningAll: false), .sleeping)
    }

    func testEveryStageHasOneMood() {
        let expected: [(CleaningStageModel.Stage, MascotState)] = [
            (.card, .awake), (.dragging, .interacting), (.committing, .interacting), (.progress, .interacting),
            (.success, .celebrating), (.restoring, .awake), (.restored, .awake)
        ]
        for (stage, mood) in expected {
            XCTAssertEqual(MascotState(totalCleanableBytes: 1, stage: stage), mood, "\(stage)")
        }
    }

    func testGaze() {
        XCTAssertEqual(MascotState.gaze(activeIndex: 0, count: 3), -1)
        XCTAssertEqual(MascotState.gaze(activeIndex: 1, count: 3), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: 2, count: 3), 1)
        XCTAssertEqual(MascotState.gaze(activeIndex: 1, count: 2), 1)
        XCTAssertEqual(MascotState.gaze(activeIndex: 0, count: 1), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: nil, count: 3), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: 5, count: 3), 0)
        XCTAssertEqual(MascotState.gaze(activeIndex: -1, count: 3), 0)
    }
}
