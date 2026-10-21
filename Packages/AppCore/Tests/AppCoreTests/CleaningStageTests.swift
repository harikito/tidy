import XCTest
@testable import AppCore

final class CleaningStageModelTests: XCTestCase {
    private func run(_ events: [CleaningStageModel.Event], from model: CleaningStageModel = CleaningStageModel()) -> CleaningStageModel {
        var model = model
        for event in events { model.send(event) }
        return model
    }

    func testHappyPathWithUndoWindowExpiring() {
        var model = CleaningStageModel()
        let path: [(CleaningStageModel.Event, CleaningStageModel.Stage)] = [
            (.dragBegan, .dragging), (.cleanStarted, .committing), (.progressStarted, .progress),
            (.staged, .success), (.windowExpired, .card),
        ]
        for (event, expected) in path {
            XCTAssertTrue(model.send(event), "\(event)")
            XCTAssertEqual(model.stage, expected)
        }
    }

    func testUndoPathEndsInTheCardWithANotice() {
        let model = run([.cleanStarted, .progressStarted, .staged, .undoPressed, .restored])
        XCTAssertEqual(model.stage, .restored)
        XCTAssertTrue(model.showsCard)
        XCTAssertEqual(run([.restoredNoticeEnded], from: model).stage, .card)
    }

    func testHoldOrButtonStartsWithoutADrag() {
        XCTAssertEqual(run([.cleanStarted]).stage, .committing)
    }

    func testDragCanBeCancelledAndRestarted() {
        XCTAssertEqual(run([.dragBegan, .dragCancelled]).stage, .card)
        XCTAssertEqual(run([.dragBegan, .dragCancelled, .dragBegan]).stage, .dragging)
    }

    func testErrorAndCancellationReturnToTheCardFromEveryRunningStage() {
        for failure in [CleaningStageModel.Event.failed, .cancelled] {
            XCTAssertEqual(run([.cleanStarted, failure]).stage, .card, "committing, \(failure)")
            XCTAssertEqual(run([.cleanStarted, .progressStarted, failure]).stage, .card, "progress, \(failure)")
        }
    }

    func testFailedUndoGoesBackToTheOpenWindow() {
        XCTAssertEqual(run([.cleanStarted, .progressStarted, .staged, .undoPressed, .undoFailed]).stage, .success)
    }

    func testImpossibleJumpsAreRefused() {
        let impossible: [([CleaningStageModel.Event], CleaningStageModel.Event)] = [
            ([], .staged),                                   // success without progress
            ([], .progressStarted),
            ([], .undoPressed),
            ([], .windowExpired),
            ([.cleanStarted], .staged),                      // committing → success skips progress
            ([.cleanStarted], .undoPressed),
            ([.cleanStarted, .progressStarted], .undoPressed),
            ([.cleanStarted, .progressStarted], .windowExpired),
            ([.cleanStarted, .progressStarted, .staged], .cleanStarted),   // no second clean in the window
            ([.cleanStarted, .progressStarted, .staged], .dragBegan),
            ([.cleanStarted, .progressStarted, .staged, .undoPressed], .windowExpired),
            ([.cleanStarted, .progressStarted, .staged, .undoPressed], .undoPressed),   // double press
            ([.dragBegan], .progressStarted),
        ]
        for (setup, event) in impossible {
            var model = run(setup)
            let before = model.stage
            XCTAssertFalse(model.send(event), "\(setup) then \(event)")
            XCTAssertEqual(model.stage, before, "a refused event changes nothing")
        }
    }

    func testPanelClosingMidStage() {
        XCTAssertEqual(run([.dragBegan, .panelClosed]).stage, .card, "a drag is dropped")
        for setup: [CleaningStageModel.Event] in [
            [.cleanStarted], [.cleanStarted, .progressStarted], [.cleanStarted, .progressStarted, .staged],
        ] {
            let model = run(setup)
            XCTAssertEqual(run([.panelClosed], from: model).stage, model.stage, "a running clean carries on: \(setup)")
        }
        // …and the undo window can still end normally after the panel was closed and reopened.
        XCTAssertEqual(run([.cleanStarted, .progressStarted, .staged, .panelClosed, .windowExpired]).stage, .card)
    }

    func testSpaceChangeMidStageChangesNothing() {
        let setups: [[CleaningStageModel.Event]] = [
            [], [.dragBegan], [.cleanStarted], [.cleanStarted, .progressStarted],
            [.cleanStarted, .progressStarted, .staged], [.cleanStarted, .progressStarted, .staged, .undoPressed],
            [.cleanStarted, .progressStarted, .staged, .undoPressed, .restored],
        ]
        for setup in setups {
            let model = run(setup)
            var after = model
            XCTAssertTrue(after.send(.spaceChanged))
            XCTAssertEqual(after.stage, model.stage, "\(setup)")
        }
    }

    func testDetailsOnlyOnTheCard() {
        XCTAssertTrue(run([]).allowsDetails)
        XCTAssertTrue(run([.dragBegan]).allowsDetails)
        for setup: [CleaningStageModel.Event] in [
            [.cleanStarted], [.cleanStarted, .progressStarted], [.cleanStarted, .progressStarted, .staged],
            [.cleanStarted, .progressStarted, .staged, .undoPressed],
        ] {
            XCTAssertFalse(run(setup).allowsDetails, "\(setup)")
            XCTAssertTrue(run(setup).isOperationActive)
        }
    }

    func testSwipingRightAfterAnUndoNoticeStartsANewDragOrClean() {
        let restored = run([.cleanStarted, .progressStarted, .staged, .undoPressed, .restored])
        XCTAssertEqual(run([.dragBegan], from: restored).stage, .dragging)
        XCTAssertEqual(run([.cleanStarted], from: restored).stage, .committing)
    }
}

final class UndoCountdownTests: XCTestCase {
    func testFractionRunsFromOneToZeroOverTheWindow() {
        let countdown = UndoCountdown(total: 5)
        XCTAssertEqual(countdown.fraction(remaining: 5), 1)
        XCTAssertEqual(countdown.fraction(remaining: 2.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(countdown.fraction(remaining: 0), 0)
        XCTAssertEqual(countdown.fraction(remaining: -1), 0)
        XCTAssertEqual(countdown.fraction(remaining: 9), 1)
    }

    func testSecondsRoundUpAndStayOnOneUntilTheEnd() {
        let countdown = UndoCountdown(total: 5)
        XCTAssertEqual(countdown.seconds(remaining: 5), 5)
        XCTAssertEqual(countdown.seconds(remaining: 4.01), 5)
        XCTAssertEqual(countdown.seconds(remaining: 3.99), 4)
        XCTAssertEqual(countdown.seconds(remaining: 0.2), 1)
        XCTAssertEqual(countdown.seconds(remaining: 0), 0)
    }

    func testColourWarmsOnlyInTheLastStretch() {
        let countdown = UndoCountdown(total: 5, warningWindow: 1.5)
        XCTAssertEqual(countdown.warmth(remaining: 5), 0)
        XCTAssertEqual(countdown.warmth(remaining: 1.5), 0)
        XCTAssertEqual(countdown.warmth(remaining: 0.75), 0.5, accuracy: 1e-9)
        XCTAssertEqual(countdown.warmth(remaining: 0), 1)
    }

    func testZeroTotalDoesNotDivideByZero() {
        XCTAssertEqual(UndoCountdown(total: 0).fraction(remaining: 0), 0)
    }
}
