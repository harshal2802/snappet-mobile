import XCTest
@testable import Snappet

/// Unit tests for the pure rules of the full-screen hold timer (prompt 342): which controls show, what a
/// set counts down from, what it logs, and how the ring reads. No view, no clock, no device.
final class HoldTimerTests: XCTestCase {

    // MARK: - Builders

    private func timed(spec: TimedExerciseSpec? = nil, target: Double? = nil) -> SessionExercise {
        var ex = SessionExercise(exerciseId: "adhoc-duration", targetSets: 3, targetReps: "",
                                 targetRestSeconds: 0, sets: [], displayName: "Ball bounce",
                                 kindRaw: SetKind.duration.rawValue)
        ex.disciplineRaw = WorkoutDiscipline.timed.rawValue
        ex.timedSpec = spec
        ex.targetDurationSec = target
        return ex
    }

    // MARK: - Phase

    func testPhaseIsReadyBeforeAnythingRan() {
        XCTAssertEqual(HoldTimer.phase(isRunning: false, elapsed: 0, finished: false), .ready)
    }

    func testPhaseIsRunningWhileTheClockRuns() {
        XCTAssertEqual(HoldTimer.phase(isRunning: true, elapsed: 0, finished: false), .running)
        XCTAssertEqual(HoldTimer.phase(isRunning: true, elapsed: 12, finished: false), .running)
    }

    func testPhaseIsPausedWithTimeBankedAndTheClockStopped() {
        XCTAssertEqual(HoldTimer.phase(isRunning: false, elapsed: 7.5, finished: false), .paused)
    }

    func testPhaseIsFinishedWhateverElse() {
        XCTAssertEqual(HoldTimer.phase(isRunning: true, elapsed: 30, finished: true), .finished)
        XCTAssertEqual(HoldTimer.phase(isRunning: false, elapsed: 0, finished: true), .finished)
    }

    // MARK: - Which exercises use it

    func testSimpleTimedDanceAndOtherUseTheHoldTimer() {
        XCTAssertTrue(HoldTimer.usesHoldTimer(timed(spec: .hold(30))))
        XCTAssertTrue(HoldTimer.usesHoldTimer(timed()))
        var dance = timed()
        dance.disciplineRaw = WorkoutDiscipline.dance.rawValue
        XCTAssertTrue(HoldTimer.usesHoldTimer(dance))
    }

    func testAStructuredProtocolKeepsTheIntervalRunner() {
        XCTAssertFalse(HoldTimer.usesHoldTimer(timed(spec: .tabata)))
        XCTAssertNil(HoldTimer.targetSeconds(for: timed(spec: .tabata, target: 20)))
    }

    func testStrengthDoesNotUseTheHoldTimer() {
        let lift = SessionExercise(exerciseId: "bench", targetSets: 3, targetReps: "8",
                                   targetRestSeconds: 90, sets: [])
        XCTAssertFalse(HoldTimer.usesHoldTimer(lift))
    }

    // MARK: - Target

    func testACountDownSpecCountsDownFromItsWorkSeconds() {
        XCTAssertEqual(HoldTimer.targetSeconds(for: timed(spec: .hold(30))), 30)
        XCTAssertEqual(HoldTimer.targetSeconds(for: timed(spec: .maxHang10)), 10)
    }

    func testAnOpenCountUpHasNoTarget() {
        XCTAssertNil(HoldTimer.targetSeconds(for: timed(spec: TimedExerciseSpec(mode: .openCountUp))))
        XCTAssertNil(HoldTimer.targetSeconds(for: timed()))
    }

    func testTheRoutineBlocksOwnTargetWins() {
        // The routine editor's "Hold (sec)" was typed as 45 on a block whose spec still says 30.
        XCTAssertEqual(HoldTimer.targetSeconds(for: timed(spec: .hold(30), target: 45)), 45)
        // …and it gives an open count-up a count-down.
        XCTAssertEqual(HoldTimer.targetSeconds(for: timed(spec: TimedExerciseSpec(mode: .openCountUp), target: 20)), 20)
    }

    func testAZeroTargetIsNoTarget() {
        XCTAssertNil(HoldTimer.targetSeconds(for: timed(target: 0)))
    }

    // MARK: - What a set logs

    func testACountDownThatRanOutLogsExactlyItsTarget() {
        XCTAssertEqual(HoldTimer.loggedSeconds(elapsed: 30.18, target: 30, reachedTarget: true), 30)
    }

    func testStoppingEarlyLogsTheTimeHeld() {
        XCTAssertEqual(HoldTimer.loggedSeconds(elapsed: 12.4, target: 30, reachedTarget: false), 12.4)
        XCTAssertEqual(HoldTimer.loggedSeconds(elapsed: 95, target: nil, reachedTarget: false), 95)
    }

    func testStartThenStopAtOnceLogsNothing() {
        XCTAssertNil(HoldTimer.loggedSeconds(elapsed: 0.2, target: 30, reachedTarget: false))
        XCTAssertNil(HoldTimer.loggedSeconds(elapsed: 0, target: nil, reachedTarget: false))
    }

    // MARK: - Ring and digits

    func testACountDownRingDrainsFromFullToEmpty() {
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 0, target: 30), 1, accuracy: 0.0001)
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 15, target: 30), 0.5, accuracy: 0.0001)
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 31, target: 30), 0, accuracy: 0.0001)
    }

    func testACountUpRingSweepsOnceAMinute() {
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 0, target: nil), 0, accuracy: 0.0001)
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 15, target: nil), 0.25, accuracy: 0.0001)
        XCTAssertEqual(HoldTimer.ringFraction(elapsed: 75, target: nil), 0.25, accuracy: 0.0001)
    }

    func testTheDigitsShowTimeLeftOrTimeRun() {
        XCTAssertEqual(HoldTimer.displaySeconds(elapsed: 10, target: 30), 20)
        XCTAssertEqual(HoldTimer.displaySeconds(elapsed: 40, target: 30), 0)
        XCTAssertEqual(HoldTimer.displaySeconds(elapsed: 40, target: nil), 40)
    }

    // MARK: - The routine's target reaches the session

    func testARoutineBlocksHoldTargetIsCarriedIntoTheSession() {
        let block = RoutineExercise(exerciseId: "adhoc-duration", sets: 3, reps: "", restSeconds: 20,
                                    displayName: "Ball bounce", discipline: .timed, targetDurationSec: 30)
        let se = RoutineSessionBuilder.sessionExercise(from: block, defaultUnit: .kg)
        XCTAssertEqual(se.targetDurationSec, 30)
        XCTAssertEqual(HoldTimer.targetSeconds(for: se), 30)
        XCTAssertTrue(HoldTimer.usesHoldTimer(se))
    }

    func testAStrengthBlockCarriesNoHoldTarget() {
        let block = RoutineExercise(exerciseId: "bench", sets: 3, reps: "8", restSeconds: 90)
        let se = RoutineSessionBuilder.sessionExercise(from: block, defaultUnit: .kg)
        XCTAssertNil(se.targetDurationSec)
    }

    // MARK: - The review's findings (prompt 342 follow-up)

    func testTheCueIsOnlySpokenWhenTheCountDownJustRanOut() {
        XCTAssertTrue(HoldTimer.speaksCue(reachedTarget: true, elapsed: 30.2, target: 30))
        XCTAssertFalse(HoldTimer.speaksCue(reachedTarget: true, elapsed: 95, target: 30), "found on unlock, minutes late")
        XCTAssertFalse(HoldTimer.speaksCue(reachedTarget: false, elapsed: 12, target: 30), "Stop & log")
        XCTAssertFalse(HoldTimer.speaksCue(reachedTarget: true, elapsed: 12, target: nil))
    }

    func testADanceBlockCountsDownFromItsTargetToo() {
        let block = RoutineExercise(exerciseId: "adhoc-duration", sets: 1, reps: "", restSeconds: 0,
                                    displayName: "Salsa", discipline: .dance, targetDurationSec: 600)
        let se = RoutineSessionBuilder.sessionExercise(from: block, defaultUnit: .kg)
        XCTAssertEqual(HoldTimer.targetSeconds(for: se), 600)
        XCTAssertEqual(SetProgression.holdTarget(of: block), 600, "the timer and Next time use the same number")
    }
}
