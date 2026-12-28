import XCTest
@testable import Snappet

/// Unit tests for the spoken timer cue's wording (prompt 342): what comes next after a logged set, and the
/// line said for it. Pure: no speech, no device.
final class TimerCueTests: XCTestCase {

    // MARK: - Builders

    private func done(_ n: Int) -> [SetLog] {
        (0..<n).map { _ in SetLog(completedAt: Date(timeIntervalSince1970: 0), durationSec: 30) }
    }

    private func drill(_ name: String, planned: Int, done count: Int = 0) -> SessionExercise {
        SessionExercise(exerciseId: "adhoc-duration", targetSets: planned, targetReps: "",
                        targetRestSeconds: 0, sets: done(count), displayName: name,
                        kindRaw: SetKind.duration.rawValue)
    }

    private func next(_ id: UUID, _ exercises: [SessionExercise]) -> TimerCue.NextUp {
        TimerCue.nextUp(afterLogOn: id, in: exercises) { $0.displayName ?? "?" }
    }

    // MARK: - What is next

    func testMoreSetsOfTheSameDrillAreNext() {
        let a = drill("Forehand bounce", planned: 3, done: 1)
        XCTAssertEqual(next(a.id, [a, drill("Backhand bounce", planned: 3)]), .sameDrill(set: 2, of: 3))
    }

    func testTheNextUnfinishedDrillFollowsAMetPlan() {
        let a = drill("Forehand bounce", planned: 3, done: 3)
        let b = drill("Backhand bounce", planned: 3)
        XCTAssertEqual(next(a.id, [a, b]), .drill(name: "Backhand bounce"))
    }

    func testAFinishedDrillInBetweenIsSkipped() {
        let a = drill("Forehand bounce", planned: 2, done: 2)
        let b = drill("Backhand bounce", planned: 2, done: 2)
        let c = drill("Alternating", planned: 2)
        XCTAssertEqual(next(a.id, [a, b, c]), .drill(name: "Alternating"))
    }

    func testItWrapsToAnEarlierUnfinishedDrill() {
        let a = drill("Forehand bounce", planned: 2)
        let b = drill("Backhand bounce", planned: 2, done: 2)
        XCTAssertEqual(next(b.id, [a, b]), .drill(name: "Forehand bounce"))
    }

    func testEverythingDoneIsFinished() {
        let a = drill("Forehand bounce", planned: 2, done: 2)
        let b = drill("Backhand bounce", planned: 1, done: 1)
        XCTAssertEqual(next(b.id, [a, b]), .finished)
    }

    func testADrillWithNoPlanSaysNothingAboutWhatIsNext() {
        let a = drill("Free hold", planned: 0, done: 1)
        XCTAssertEqual(next(a.id, [a, drill("Plank", planned: 2)]), .open)
    }

    func testAnUnknownExerciseIsOpen() {
        XCTAssertEqual(next(UUID(), [drill("Plank", planned: 2)]), .open)
    }

    func testThePagersOwnPlanWinsOverTheRoutines() {
        var a = drill("Forehand bounce", planned: 3, done: 3)
        a.plannedSets = 4   // "1 extra set" in the session
        XCTAssertEqual(next(a.id, [a]), .sameDrill(set: 4, of: 4))
    }

    // MARK: - The lines

    func testTimeUpLines() {
        XCTAssertEqual(TimerCue.timeUpLine(.drill(name: "Backhand bounce")), "Time's up. Next up, Backhand bounce.")
        XCTAssertEqual(TimerCue.timeUpLine(.sameDrill(set: 2, of: 3)), "Time's up. Next up, set 2 of 3.")
        XCTAssertEqual(TimerCue.timeUpLine(.finished), "Time's up. That was the last one.")
        XCTAssertEqual(TimerCue.timeUpLine(.open), "Time's up.")
    }

    func testANamelessDrillIsStillSpoken() {
        XCTAssertEqual(TimerCue.timeUpLine(.drill(name: "  ")), "Time's up. Next up, the next drill.")
    }

    func testRestOverLines() {
        XCTAssertEqual(TimerCue.restOverLine(drillName: "Plank", set: 2, of: 3), "Rest over. Plank, set 2 of 3.")
        XCTAssertEqual(TimerCue.restOverLine(drillName: "Plank", set: 1, of: 1), "Rest over. Plank.")
        XCTAssertEqual(TimerCue.restOverLine(drillName: "Plank", set: nil, of: nil), "Rest over. Plank.")
    }

    func testCaptions() {
        XCTAssertEqual(TimerCue.caption(.drill(name: "Backhand bounce")), "Next up: Backhand bounce")
        XCTAssertEqual(TimerCue.caption(.sameDrill(set: 2, of: 3)), "Next up: set 2 of 3")
        XCTAssertEqual(TimerCue.caption(.finished), "Last one")
        XCTAssertNil(TimerCue.caption(.open))
    }
}
