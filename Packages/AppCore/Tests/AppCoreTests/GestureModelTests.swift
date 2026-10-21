import XCTest
@testable import AppCore

final class SwipeGestureModelTests: XCTestCase {
    private let width = 400.0

    /// A began, `steps` changed events moving the fingers by `dx`/`dy` each, `interval` apart, then `end`.
    private func swipe(
        _ model: inout SwipeGestureModel, steps: Int, dx: Double, dy: Double = 0, interval: TimeInterval = 1.0 / 60,
        start: TimeInterval = 0, end: ScrollGestureEvent.Phase? = .ended, pauseBeforeEnd: TimeInterval = 0,
        isEnabled: Bool = true
    ) -> [SwipeGestureModel.Update] {
        var updates = [model.handle(ScrollGestureEvent(phase: .began, timestamp: start), isEnabled: isEnabled)]
        var t = start
        for _ in 0..<steps {
            t += interval
            updates.append(model.handle(ScrollGestureEvent(phase: .changed, deltaX: dx, deltaY: dy, timestamp: t), isEnabled: isEnabled))
        }
        if let end {
            updates.append(model.handle(ScrollGestureEvent(phase: end, timestamp: t + pauseBeforeEnd + 0.001), isEnabled: isEnabled))
        }
        return updates
    }

    private func feedback(_ updates: [SwipeGestureModel.Update]) -> [SwipeGestureModel.Feedback] {
        updates.compactMap(\.feedback)
    }

    func testSlowSwipePastThresholdFires() {
        var model = SwipeGestureModel(width: width)
        // 30 × 10 pt = 300 pt > 55 % of 400; slow and with a pause, so speed plays no part.
        let updates = swipe(&model, steps: 30, dx: -10, interval: 0.05, pauseBeforeEnd: 0.3)
        XCTAssertEqual(feedback(updates), [.crossedThreshold, .fired])
        XCTAssertTrue(updates.dropFirst(2).allSatisfy(\.consumed), "ours once locked to horizontal")
        XCTAssertFalse(model.isTracking)
    }

    func testFastShortFlickFiresByVelocity() {
        var model = SwipeGestureModel(width: width)
        // 7 × 20 pt = 140 pt (35 %, below the threshold) at 60 Hz = 1200 pt/s.
        XCTAssertEqual(feedback(swipe(&model, steps: 7, dx: -20)), [.fired])
    }

    func testFastButTinyFlickDoesNothing() {
        var model = SwipeGestureModel(width: width)
        // 3 × 20 pt = 60 pt (15 %): 1200 pt/s, but under the minimum fling distance.
        XCTAssertEqual(feedback(swipe(&model, steps: 3, dx: -20)), [.cancelled])
    }

    func testShortSlowSwipeSpringsBack() {
        var model = SwipeGestureModel(width: width)
        XCTAssertEqual(feedback(swipe(&model, steps: 10, dx: -10, interval: 0.05, pauseBeforeEnd: 0.3)), [.cancelled])
    }

    func testReturningBelowThresholdCancels() {
        var model = SwipeGestureModel(width: width)
        var updates = swipe(&model, steps: 30, dx: -10, interval: 0.03, end: nil)
        XCTAssertTrue(model.isBeyondThreshold)
        for step in 0..<20 {
            updates.append(model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: 1 + Double(step) * 0.03), isEnabled: true))
        }
        updates.append(model.handle(ScrollGestureEvent(phase: .ended, timestamp: 2), isEnabled: true))
        XCTAssertEqual(feedback(updates), [.crossedThreshold, .returnedBelowThreshold, .cancelled])
    }

    func testVerticalGestureIsIgnoredAndPassedOn() {
        var model = SwipeGestureModel(width: width)
        let updates = swipe(&model, steps: 40, dx: -3, dy: -10)
        XCTAssertTrue(feedback(updates).isEmpty)
        XCTAssertFalse(updates.contains(where: \.consumed), "the list underneath keeps scrolling")
        XCTAssertEqual(model.displayOffset, 0)
    }

    func testMomentumNeverDrivesTheSwipe() {
        var model = SwipeGestureModel(width: width)
        for step in 0..<50 {
            let update = model.handle(ScrollGestureEvent(phase: .none, isMomentum: true, deltaX: -20, timestamp: Double(step) / 60), isEnabled: true)
            XCTAssertNil(update.feedback)
            XCTAssertFalse(update.consumed)
        }
        XCTAssertEqual(model.displayOffset, 0)
        // After a swipe of ours, its inertia is swallowed but still does nothing.
        _ = swipe(&model, steps: 10, dx: -10, interval: 0.05, pauseBeforeEnd: 0.3)
        let tail = model.handle(ScrollGestureEvent(phase: .none, isMomentum: true, deltaX: -40, timestamp: 9), isEnabled: true)
        XCTAssertTrue(tail.consumed)
        XCTAssertNil(tail.feedback)
    }

    func testMouseWheelWithoutPreciseDeltasIsIgnored() {
        var model = SwipeGestureModel(width: width)
        let update = model.handle(ScrollGestureEvent(phase: .changed, deltaX: -300, hasPreciseDeltas: false, timestamp: 0), isEnabled: true)
        XCTAssertFalse(update.consumed)
        XCTAssertNil(update.feedback)
    }

    func testTwoGesturesInARowAreIndependent() {
        var model = SwipeGestureModel(width: width)
        XCTAssertEqual(feedback(swipe(&model, steps: 30, dx: -10, interval: 0.05, pauseBeforeEnd: 0.3)), [.crossedThreshold, .fired])
        XCTAssertEqual(feedback(swipe(&model, steps: 5, dx: -10, interval: 0.05, start: 5, pauseBeforeEnd: 0.3)), [.cancelled])
        XCTAssertEqual(feedback(swipe(&model, steps: 30, dx: -10, interval: 0.05, start: 10, pauseBeforeEnd: 0.3)), [.crossedThreshold, .fired])
    }

    func testNewBeganResetsAnUnfinishedGesture() {
        var model = SwipeGestureModel(width: width)
        _ = swipe(&model, steps: 30, dx: -10, interval: 0.03, end: nil)
        XCTAssertTrue(model.isBeyondThreshold)
        XCTAssertEqual(feedback(swipe(&model, steps: 3, dx: -10, interval: 0.05, start: 3, pauseBeforeEnd: 0.3)), [.cancelled])
    }

    func testDisabledTargetIgnoresGesture() {
        // Busy (clean or undo window running), app running or nothing selected: the caller passes isEnabled = false.
        var model = SwipeGestureModel(width: width)
        let updates = swipe(&model, steps: 40, dx: -12, isEnabled: false)
        XCTAssertTrue(feedback(updates).isEmpty)
        XCTAssertFalse(updates.contains(where: \.consumed))
    }

    func testBecomingBusyMidGestureCancels() {
        var model = SwipeGestureModel(width: width)
        _ = swipe(&model, steps: 30, dx: -10, interval: 0.03, end: nil)
        let update = model.handle(ScrollGestureEvent(phase: .changed, deltaX: -10, timestamp: 2), isEnabled: false)
        XCTAssertEqual(update.feedback, .cancelled)
        let ended = model.handle(ScrollGestureEvent(phase: .ended, timestamp: 2.1), isEnabled: false)
        XCTAssertNil(ended.feedback, "nothing fires after the cancel")
    }

    func testCancelledPhaseRollsBack() {
        var model = SwipeGestureModel(width: width)
        let updates = swipe(&model, steps: 30, dx: -10, interval: 0.03, end: .cancelled)
        XCTAssertEqual(feedback(updates), [.crossedThreshold, .cancelled])
        XCTAssertEqual(model.displayOffset, 0)
        XCTAssertEqual(model.progress, 0)
    }

    func testChangedWithoutBeganOnThisTargetIsIgnored() {
        var model = SwipeGestureModel(width: width)
        let update = model.handle(ScrollGestureEvent(phase: .changed, deltaX: -100, timestamp: 0), isEnabled: true)
        XCTAssertFalse(update.consumed)
        XCTAssertNil(update.feedback)
    }

    func testRightSwipeOnlyRubberBandsAndNeverFires() {
        var model = SwipeGestureModel(width: width)
        let updates = swipe(&model, steps: 40, dx: 15, end: nil)
        XCTAssertGreaterThan(model.displayOffset, 0)
        XCTAssertLessThan(model.displayOffset, GestureTuning.standard.wrongDirectionLimit)
        XCTAssertTrue(feedback(updates).isEmpty)
        XCTAssertEqual(model.handle(ScrollGestureEvent(phase: .ended, timestamp: 9), isEnabled: true).feedback, .cancelled)
    }

    func testDisplayOffsetFollowsThenRubberBands() {
        var model = SwipeGestureModel(width: width)
        _ = swipe(&model, steps: 11, dx: -10, end: nil)
        XCTAssertEqual(model.displayOffset, -110 * GestureTuning.standard.followRate, accuracy: 0.001)
        _ = swipe(&model, steps: 200, dx: -10, end: nil)
        let maxOffset = width * (GestureTuning.standard.thresholdFraction * GestureTuning.standard.followRate
            + GestureTuning.standard.overshootLimitFraction)
        XCTAssertLessThan(-model.displayOffset, maxOffset, "never runs away with the fingers")
        XCTAssertEqual(model.progress, 1)
    }

    func testNonNaturalScrollingUsesFingerDirection() {
        var model = SwipeGestureModel(width: width)
        var updates = [model.handle(ScrollGestureEvent(phase: .began, isDirectionInverted: false, timestamp: 0), isEnabled: true)]
        for step in 1...30 {
            updates.append(model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, isDirectionInverted: false, timestamp: Double(step) * 0.05), isEnabled: true))
        }
        updates.append(model.handle(ScrollGestureEvent(phase: .ended, isDirectionInverted: false, timestamp: 2), isEnabled: true))
        XCTAssertEqual(feedback(updates), [.crossedThreshold, .fired])
    }
}

final class UndoSwipeTests: XCTestCase {
    private let width = 400.0

    private func swipeRight(
        _ model: inout SwipeGestureModel, steps: Int, dx: Double = 10, interval: TimeInterval = 0.05, start: TimeInterval = 0,
        pauseBeforeEnd: TimeInterval = 0.3, isEnabled: @autoclosure () -> Bool = true
    ) -> [SwipeGestureModel.Feedback] {
        var feedback: [SwipeGestureModel.Feedback] = []
        func take(_ update: SwipeGestureModel.Update) { if let f = update.feedback { feedback.append(f) } }
        take(model.handle(ScrollGestureEvent(phase: .began, timestamp: start), isEnabled: isEnabled()))
        var t = start
        for _ in 0..<steps {
            t += interval
            take(model.handle(ScrollGestureEvent(phase: .changed, deltaX: dx, timestamp: t), isEnabled: isEnabled()))
        }
        take(model.handle(ScrollGestureEvent(phase: .ended, timestamp: t + pauseBeforeEnd), isEnabled: isEnabled()))
        return feedback
    }

    func testRightSwipePastThresholdFiresWithAHapticOnTheThreshold() {
        var model = SwipeGestureModel(width: width, direction: .right)
        // Threshold is 40 % of 400 = 160 pt; 20 × 10 pt = 200 pt.
        XCTAssertEqual(swipeRight(&model, steps: 20), [.crossedThreshold, .fired])
    }

    func testRightSwipeFollowsTheFingersToTheRightAndRubberBands() {
        var model = SwipeGestureModel(width: width, direction: .right)
        _ = model.handle(ScrollGestureEvent(phase: .began, timestamp: 0), isEnabled: true)
        for step in 1...8 { _ = model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.05), isEnabled: true) }
        XCTAssertEqual(model.displayOffset, 80 * GestureTuning.standard.followRate, accuracy: 0.001)
        XCTAssertGreaterThan(model.progress, 0)
        for step in 9...200 { _ = model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.05), isEnabled: true) }
        XCTAssertLessThan(model.displayOffset, width, "never runs away")
        XCTAssertEqual(model.progress, 1)
    }

    func testLeftSwipeNeverUndoes() {
        var model = SwipeGestureModel(width: width, direction: .right)
        XCTAssertEqual(swipeRight(&model, steps: 30, dx: -10), [.cancelled])
        XCTAssertEqual(model.displayOffset, 0)
    }

    func testReturningBelowThresholdCancels() {
        var model = SwipeGestureModel(width: width, direction: .right)
        var feedback: [SwipeGestureModel.Feedback] = []
        _ = model.handle(ScrollGestureEvent(phase: .began, timestamp: 0), isEnabled: true)
        for step in 1...20 { if let f = model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.03), isEnabled: true).feedback { feedback.append(f) } }
        for step in 1...12 { if let f = model.handle(ScrollGestureEvent(phase: .changed, deltaX: -10, timestamp: 1 + Double(step) * 0.03), isEnabled: true).feedback { feedback.append(f) } }
        if let f = model.handle(ScrollGestureEvent(phase: .ended, timestamp: 2), isEnabled: true).feedback { feedback.append(f) }
        XCTAssertEqual(feedback, [.crossedThreshold, .returnedBelowThreshold, .cancelled])
    }

    func testFastShortFlickUndoesByVelocity() {
        var model = SwipeGestureModel(width: width, direction: .right)
        // 6 × 20 pt = 120 pt (30 %) at 60 Hz = 1200 pt/s, above the 700 pt/s of the undo flick.
        XCTAssertEqual(swipeRight(&model, steps: 6, dx: 20, interval: 1.0 / 60, pauseBeforeEnd: 0.001), [.fired])
    }

    func testIgnoredWhileTheBannerIsNotUndoable() {
        // Busy, an undo already running, or the window already over: the caller passes isEnabled = false.
        var model = SwipeGestureModel(width: width, direction: .right)
        XCTAssertTrue(swipeRight(&model, steps: 30, isEnabled: false).isEmpty)
    }

    func testWindowExpiringMidGestureCancelsAndNeverFires() {
        var model = SwipeGestureModel(width: width, direction: .right)
        var open = true
        var feedback: [SwipeGestureModel.Feedback] = []
        func take(_ update: SwipeGestureModel.Update) { if let f = update.feedback { feedback.append(f) } }
        take(model.handle(ScrollGestureEvent(phase: .began, timestamp: 0), isEnabled: open))
        for step in 1...30 {
            if step == 25 { open = false }
            take(model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.05), isEnabled: open))
        }
        take(model.handle(ScrollGestureEvent(phase: .ended, timestamp: 2), isEnabled: open))
        XCTAssertTrue(feedback.contains(.cancelled))
        XCTAssertFalse(feedback.contains(.fired), "the window closed before the release")
    }

    func testRaceReleaseInTheLastFractionOfASecond() {
        // Past the threshold, the window closes between the last move and the release: nothing fires.
        var model = SwipeGestureModel(width: width, direction: .right)
        var open = true
        _ = model.handle(ScrollGestureEvent(phase: .began, timestamp: 0), isEnabled: open)
        for step in 1...20 { _ = model.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.05), isEnabled: open) }
        XCTAssertTrue(model.isBeyondThreshold)
        open = false
        XCTAssertEqual(model.handle(ScrollGestureEvent(phase: .ended, timestamp: 1.05), isEnabled: open).feedback, .cancelled)
        // The same release one event earlier (window still open) fires; the view model then re-checks the deadline.
        var early = SwipeGestureModel(width: width, direction: .right)
        _ = early.handle(ScrollGestureEvent(phase: .began, timestamp: 0), isEnabled: true)
        for step in 1...20 { _ = early.handle(ScrollGestureEvent(phase: .changed, deltaX: 10, timestamp: Double(step) * 0.05), isEnabled: true) }
        XCTAssertEqual(early.handle(ScrollGestureEvent(phase: .ended, timestamp: 1.05), isEnabled: true).feedback, .fired)
    }

    func testTwoUndoSwipesInARowAreIndependent() {
        var model = SwipeGestureModel(width: width, direction: .right)
        XCTAssertEqual(swipeRight(&model, steps: 20), [.crossedThreshold, .fired])
        XCTAssertEqual(swipeRight(&model, steps: 20, start: 5), [.crossedThreshold, .fired])
    }

    func testMomentumIsIgnored() {
        var model = SwipeGestureModel(width: width, direction: .right)
        let update = model.handle(ScrollGestureEvent(phase: .none, isMomentum: true, deltaX: 80, timestamp: 0), isEnabled: true)
        XCTAssertNil(update.feedback)
        XCTAssertEqual(model.displayOffset, 0)
    }
}

final class HoldToConfirmModelTests: XCTestCase {
    func testHoldingToTheEndConfirmsOnce() {
        var model = HoldToConfirmModel(duration: 0.8)
        XCTAssertTrue(model.press(now: 0, isEnabled: true))
        XCTAssertNil(model.update(now: 0.4))
        XCTAssertEqual(model.progress(now: 0.4), 0.5, accuracy: 0.001)
        XCTAssertEqual(model.update(now: 0.8), .confirmed)
        XCTAssertNil(model.update(now: 0.9))
        XCTAssertNil(model.release(now: 1), "release after confirming does nothing")
    }

    func testReleasingEarlyCancels() {
        var model = HoldToConfirmModel(duration: 0.8)
        _ = model.press(now: 0, isEnabled: true)
        XCTAssertEqual(model.release(now: 0.5), .cancelled)
        XCTAssertEqual(model.progress(now: 0.6), 0)
    }

    func testPressingAgainStartsFromZero() {
        var model = HoldToConfirmModel(duration: 0.8)
        _ = model.press(now: 0, isEnabled: true)
        _ = model.release(now: 0.6)
        XCTAssertTrue(model.press(now: 1, isEnabled: true))
        XCTAssertFalse(model.press(now: 1.1, isEnabled: true), "a second press while holding is ignored")
        XCTAssertNil(model.update(now: 1.6), "the earlier 0.6 s do not count")
        XCTAssertEqual(model.update(now: 1.8), .confirmed)
    }

    func testLeavingTheButtonCancels() {
        var model = HoldToConfirmModel(duration: 0.8)
        _ = model.press(now: 0, isEnabled: true)
        XCTAssertEqual(model.pointerExited(), .cancelled)
        XCTAssertNil(model.update(now: 1))
        XCTAssertNil(model.release(now: 1))
    }

    func testBusyOrRunningAppIgnoresPress() {
        var model = HoldToConfirmModel(duration: 0.8)
        XCTAssertFalse(model.press(now: 0, isEnabled: false))
        XCTAssertNil(model.update(now: 1))
        XCTAssertFalse(model.isHolding)
    }

    func testBecomingDisabledWhileHoldingCancels() {
        var model = HoldToConfirmModel(duration: 0.8)
        _ = model.press(now: 0, isEnabled: true)
        XCTAssertEqual(model.update(now: 0.5, isEnabled: false), .cancelled)
    }
}

@MainActor
final class HapticsTests: XCTestCase {
    private final class Recorder: HapticsProviding {
        var played: [HapticFeedback] = []
        func perform(_ feedback: HapticFeedback) { played.append(feedback) }
    }

    func testThrottlesToOnePer80ms() {
        let recorder = Recorder()
        var time = 0.0
        let haptics = ThrottledHaptics(performer: recorder, minimumInterval: 0.08, now: { time })
        haptics.perform(.alignment)
        time = 0.05
        haptics.perform(.alignment)
        time = 0.09
        haptics.perform(.levelChange)
        XCTAssertEqual(recorder.played, [.alignment, .levelChange])
    }

    func testSettingOffPlaysNothing() {
        let recorder = Recorder()
        var enabled = false
        let haptics = ThrottledHaptics(performer: recorder, isEnabled: { enabled })
        haptics.perform(.generic)
        enabled = true
        haptics.perform(.generic)
        XCTAssertEqual(recorder.played, [.generic])
    }

    func testFirstUseHintRule() {
        XCTAssertTrue(FirstUseHint.shouldShow(alreadyShown: false, panelOpen: true, canClean: true))
        XCTAssertFalse(FirstUseHint.shouldShow(alreadyShown: true, panelOpen: true, canClean: true))
        XCTAssertFalse(FirstUseHint.shouldShow(alreadyShown: false, panelOpen: true, canClean: false), "nothing to clean")
        XCTAssertFalse(FirstUseHint.shouldShow(alreadyShown: false, panelOpen: false, canClean: true))
    }
}
