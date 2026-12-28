import XCTest
@testable import Snappet

/// Unit tests for record-while-timing's pure rules (prompt 350): which drills the camera times, what it shows,
/// when the recording stops by itself, and what the set logs. No camera, no view, no device.
final class RecordedSetTimerTests: XCTestCase {

    // MARK: - Builders

    private func timed(target: Double? = nil, sets: Int = 3, done: Int = 0, ramp: Bool = false) -> SessionExercise {
        let logs = (0..<done).map { _ in SetLog(completedAt: Date(timeIntervalSince1970: 0), durationSec: 10) }
        var ex = SessionExercise(exerciseId: "adhoc-duration", targetSets: sets, targetReps: "",
                                 targetRestSeconds: 0, sets: logs, displayName: "Plank",
                                 kindRaw: SetKind.duration.rawValue)
        ex.disciplineRaw = WorkoutDiscipline.timed.rawValue
        ex.targetDurationSec = target
        if ramp { ex.rampSets = true }
        return ex
    }

    private let down = RecordedSetTimer.Plan(targetSec: 20)
    private let up = RecordedSetTimer.Plan(targetSec: nil)

    // MARK: - Which drills

    func testATimedDrillWithATargetCountsDownFromIt() {
        XCTAssertEqual(RecordedSetTimer.plan(for: timed(target: 30), enabled: true),
                       RecordedSetTimer.Plan(targetSec: 30))
    }

    func testATimedDrillWithoutATargetCountsUp() {
        let plan = RecordedSetTimer.plan(for: timed(), enabled: true)
        XCTAssertEqual(plan, RecordedSetTimer.Plan(targetSec: nil))
        XCTAssertEqual(plan?.countsDown, false)
    }

    func testWithTheSwitchOffRecordIsAPlainClip() {
        XCTAssertNil(RecordedSetTimer.plan(for: timed(target: 30), enabled: false))
    }

    func testALiftOrAClimbIsNeverTimedByTheCamera() {
        let lift = SessionExercise(exerciseId: "Goblet_Squat", targetSets: 3, targetReps: "5",
                                   targetRestSeconds: 0, sets: [])
        XCTAssertNil(RecordedSetTimer.plan(for: lift, enabled: true))
        let climb = SessionExercise(exerciseId: "adhoc-climbAttempt", targetSets: 3, targetReps: "",
                                    targetRestSeconds: 0, sets: [], displayName: "Crimper",
                                    kindRaw: SetKind.climbAttempt.rawValue)
        XCTAssertNil(RecordedSetTimer.plan(for: climb, enabled: true))
    }

    func testARampedBlockTimesTheSetAboutToBeFilmed() {
        // 0:20 × 2, ramped: the first set is the warm-up, the second the full hold (as the inline timer).
        let first = RecordedSetTimer.plan(for: timed(target: 20, sets: 2, ramp: true), enabled: true)
        let second = RecordedSetTimer.plan(for: timed(target: 20, sets: 2, done: 1, ramp: true), enabled: true)
        XCTAssertEqual(first?.targetSec, HoldTimer.targetSeconds(for: timed(target: 20, sets: 2, ramp: true), setIndex: 0))
        XCTAssertEqual(second?.targetSec, 20)
        XCTAssertLessThan(first?.targetSec ?? 99, 20)
    }

    // MARK: - What the camera shows

    func testBeforeTheRecordingTheDigitsAreTheTarget() {
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: nil, plan: down, stopsAtZero: true), "0:20")
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: nil, plan: up, stopsAtZero: true), "0:00")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: nil, plan: down, stopsAtZero: true), "Starts when you record")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: nil, plan: up, stopsAtZero: true), "Counts up when you record")
    }

    func testACountDownShowsTheTimeLeftAndACountUpTheTimeRun() {
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: 5, plan: down, stopsAtZero: true), "0:15")
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: 5, plan: down, stopsAtZero: false), "0:15")
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: 5, plan: up, stopsAtZero: true), "0:05")
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: 45, plan: down, stopsAtZero: true), "0:00", "never below zero")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: 5, plan: down, stopsAtZero: true), "of 0:20")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: 5, plan: up, stopsAtZero: true), "Stop to log the set")
    }

    func testPastZeroWithTheCameraStillGoingTheDigitsAreTheTimeRun() {
        // That is what stopping will log.
        XCTAssertEqual(RecordedSetTimer.digits(elapsed: 25, plan: down, stopsAtZero: false), "0:25")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: 21, plan: down, stopsAtZero: true), "Time's up")
        XCTAssertEqual(RecordedSetTimer.caption(elapsed: 25, plan: down, stopsAtZero: false),
                       "Past 0:20. Stop to log the set")
    }

    // MARK: - When the recording stops

    func testOnlyACountDownReachesZero() {
        XCTAssertFalse(RecordedSetTimer.reachedZero(elapsed: 19.9, plan: down))
        XCTAssertTrue(RecordedSetTimer.reachedZero(elapsed: 20, plan: down))
        XCTAssertFalse(RecordedSetTimer.reachedZero(elapsed: 600, plan: up))
    }

    func testTheRecordingStopsAtZeroOnlyForACountDownWithTheSettingOn() {
        XCTAssertTrue(RecordedSetTimer.stopsRecordingAtZero(plan: down, setting: true))
        XCTAssertFalse(RecordedSetTimer.stopsRecordingAtZero(plan: down, setting: false))
        XCTAssertFalse(RecordedSetTimer.stopsRecordingAtZero(plan: up, setting: true))
    }

    // MARK: - What the set logs

    func testACountDownThatRanOutLogsItsTargetAndSpeaks() {
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 20.15, plan: down),
                       RecordedSetTimer.Result(seconds: 20, speakCue: true))
    }

    func testStoppingEarlyLogsTheSecondsDoneWithoutTheVoice() {
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 7, plan: down),
                       RecordedSetTimer.Result(seconds: 7, speakCue: false))
    }

    func testRecordingOnPastZeroLogsTheWholeTimeRecordedAndTheVoiceIsTooLate() {
        // "Stop recording when the timer ends" off, stopped by hand 25 s after zero: the set is as long as
        // its clip.
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 45, plan: down),
                       RecordedSetTimer.Result(seconds: 45, speakCue: false))
    }

    func testEndingWithinASecondOfZeroIsEndingAtZero() {
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 20.9, plan: down),
                       RecordedSetTimer.Result(seconds: 20, speakCue: true))
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 21.5, plan: down)?.seconds, 21.5)
    }

    func testASetStoppedByHandJustPastZeroIsItsOwnLengthAndGetsNoVoice() {
        // Two seconds past a 0:20 count-down: logged as 0:22, so "Time's up" would contradict it.
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 22, plan: down),
                       RecordedSetTimer.Result(seconds: 22, speakCue: false))
    }

    func testACountUpLogsTheTimeRunAndNeverSpeaks() {
        XCTAssertEqual(RecordedSetTimer.result(elapsed: 42, plan: up),
                       RecordedSetTimer.Result(seconds: 42, speakCue: false))
    }

    func testUnderHalfASecondIsNothing() {
        XCTAssertNil(RecordedSetTimer.result(elapsed: 0.3, plan: down))
        XCTAssertNil(RecordedSetTimer.result(elapsed: 0.3, plan: up))
    }

    func testATimedSetIsLoggedFromARecordingOrAClipThatEndedByItself() {
        XCTAssertFalse(RecordedSetTimer.canLog(plan: down, isRecording: false, clipWaiting: false), "nothing filmed yet")
        XCTAssertTrue(RecordedSetTimer.canLog(plan: down, isRecording: true, clipWaiting: false))
        XCTAssertTrue(RecordedSetTimer.canLog(plan: down, isRecording: false, clipWaiting: true),
                      "a call ended the recording: the set can still be logged")
        XCTAssertTrue(RecordedSetTimer.canLog(plan: nil, isRecording: false, clipWaiting: false), "a plain clip")
    }

    // MARK: - The camera's switch

    func testStopAtZeroIsOnUntilTurnedOff() {
        XCTAssertTrue(CameraSettings().stopsAtZero)
        var s = CameraSettings()
        s.stopAtZero = false
        XCTAssertFalse(CameraSettings.load(from: s.encodedForStorage()).stopsAtZero)
    }

    func testSettingsRememberedBeforeTheSwitchExistedStillLoad() throws {
        // What a build before prompt 350 stored: no stopAtZero key. The other choices must survive.
        let old = #"{"mode":"video","resolution":"uhd","fps":60,"slomoFPS":240,"stabilization":"standard","countdown":3,"grid":true,"stopOnLog":false,"remember":true}"#
        let loaded = CameraSettings.load(from: Data(old.utf8))
        XCTAssertEqual(loaded.resolution, .uhd)
        XCTAssertEqual(loaded.countdown, 3)
        XCTAssertTrue(loaded.grid)
        XCTAssertFalse(loaded.stopOnLog)
        XCTAssertTrue(loaded.stopsAtZero)
    }
}
