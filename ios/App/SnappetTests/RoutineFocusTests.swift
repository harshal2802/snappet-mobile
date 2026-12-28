import XCTest
@testable import Snappet

/// Unit tests for the pure rules of routine focus mode (prompt 343): when the player opens in focus, which
/// drill is in focus, when focus moves on, and when a rest starts. No view, no store, no device.
final class RoutineFocusTests: XCTestCase {

    // MARK: - Builders

    private func done(_ n: Int) -> [SetLog] {
        (0..<n).map { _ in SetLog(completedAt: Date(timeIntervalSince1970: 0), durationSec: 30) }
    }

    private func drill(_ name: String, planned: Int, done count: Int = 0) -> SessionExercise {
        SessionExercise(exerciseId: "adhoc-duration", targetSets: planned, targetReps: "",
                        targetRestSeconds: 20, sets: done(count), displayName: name,
                        kindRaw: SetKind.duration.rawValue)
    }

    private func climb(done count: Int = 0) -> SessionExercise {
        SessionExercise(exerciseId: "adhoc-climbAttempt", targetSets: 3, targetReps: "",
                        targetRestSeconds: 0, sets: done(count), displayName: "Crimper",
                        kindRaw: SetKind.climbAttempt.rawValue)
    }

    // MARK: - Opening in focus

    func testARoutineWithDrillsOpensInFocusWhenThePreferenceIsOn() {
        XCTAssertTrue(RoutineFocus.opensInFocus(routineID: UUID(), exerciseCount: 3, preference: true))
    }

    func testAQuickSessionOpensOnThePager() {
        XCTAssertFalse(RoutineFocus.opensInFocus(routineID: nil, exerciseCount: 3, preference: true))
    }

    func testThePreferenceOffKeepsThePager() {
        XCTAssertFalse(RoutineFocus.opensInFocus(routineID: UUID(), exerciseCount: 3, preference: false))
    }

    func testAnEmptyRoutineSessionHasNothingToFocus() {
        XCTAssertFalse(RoutineFocus.opensInFocus(routineID: UUID(), exerciseCount: 0, preference: true))
    }

    // MARK: - The drill in focus

    func testThePagesExerciseIsInFocus() {
        let a = drill("A", planned: 2), b = drill("B", planned: 2)
        XCTAssertEqual(RoutineFocus.currentID(page: .exercise(b.id), exercises: [a, b]), b.id)
    }

    func testTheOverviewPageFocusesTheFirstUnfinishedDrill() {
        let a = drill("A", planned: 2, done: 2), b = drill("B", planned: 2), c = drill("C", planned: 2)
        XCTAssertEqual(RoutineFocus.currentID(page: .overview, exercises: [a, b, c]), b.id)
        XCTAssertEqual(RoutineFocus.currentID(page: .add, exercises: [a, b, c]), b.id)
    }

    func testEverythingDoneFocusesTheLastDrill() {
        let a = drill("A", planned: 1, done: 1), b = drill("B", planned: 1, done: 1)
        XCTAssertEqual(RoutineFocus.currentID(page: .overview, exercises: [a, b]), b.id)
    }

    func testAPageForARemovedExerciseFallsBack() {
        let a = drill("A", planned: 2)
        XCTAssertEqual(RoutineFocus.currentID(page: .exercise(UUID()), exercises: [a]), a.id)
    }

    func testAnEmptySessionHasNoDrillInFocus() {
        XCTAssertNil(RoutineFocus.currentID(page: .overview, exercises: []))
    }

    // MARK: - Position

    func testPositionCountsDrillsAndNeighbours() {
        let a = drill("A", planned: 1, done: 1), b = drill("B", planned: 2, done: 1), c = drill("C", planned: 2)
        let p = RoutineFocus.position(of: b.id, in: [a, b, c])
        XCTAssertEqual(p, RoutineFocus.Position(index: 2, count: 3, doneCount: 1, previousID: a.id, nextID: c.id))
    }

    func testTheFirstAndLastDrillHaveNoNeighbourOnOneSide() {
        let a = drill("A", planned: 1), b = drill("B", planned: 1)
        XCTAssertNil(RoutineFocus.position(of: a.id, in: [a, b])?.previousID)
        XCTAssertNil(RoutineFocus.position(of: b.id, in: [a, b])?.nextID)
        XCTAssertNil(RoutineFocus.position(of: UUID(), in: [a, b]))
    }

    // MARK: - Moving on

    func testFocusStaysWhileSetsAreLeft() {
        let a = drill("A", planned: 3, done: 1), b = drill("B", planned: 2)
        XCTAssertNil(RoutineFocus.advanceTarget(from: a.id, in: [a, b], restRunning: false))
    }

    func testFocusMovesToTheNextUnfinishedDrillOnceThePlanIsMet() {
        let a = drill("A", planned: 2, done: 2), b = drill("B", planned: 2, done: 2), c = drill("C", planned: 2)
        XCTAssertEqual(RoutineFocus.advanceTarget(from: a.id, in: [a, b, c], restRunning: false), c.id)
    }

    func testFocusWaitsForARunningRest() {
        let a = drill("A", planned: 2, done: 2), b = drill("B", planned: 2)
        XCTAssertNil(RoutineFocus.advanceTarget(from: a.id, in: [a, b], restRunning: true))
    }

    func testTheLastDrillStaysInFocusWhenNothingIsLeft() {
        let a = drill("A", planned: 1, done: 1), b = drill("B", planned: 1, done: 1)
        XCTAssertNil(RoutineFocus.advanceTarget(from: b.id, in: [a, b], restRunning: false))
    }

    func testADrillWithNoPlanNeverMovesFocusByItself() {
        let open = drill("Free hold", planned: 0, done: 2), b = drill("B", planned: 2)
        XCTAssertNil(RoutineFocus.advanceTarget(from: open.id, in: [open, b], restRunning: false))
    }

    func testAClimbNeverMovesFocusByItself() {
        // Attempts are not planned in a session (the pager shows no plan row for a climb).
        let c = climb(done: 3), b = drill("B", planned: 2)
        XCTAssertNil(RoutineFocus.advanceTarget(from: c.id, in: [c, b], restRunning: false))
    }

    // MARK: - Rest

    func testFocusModeRunsThePrescribedRest() {
        XCTAssertTrue(RoutineFocus.startsRest(focusOn: true, prescribedRest: 20, anythingLeft: true))
    }

    func testNoRestWithoutFocusOrWithoutAPrescription() {
        XCTAssertFalse(RoutineFocus.startsRest(focusOn: false, prescribedRest: 20, anythingLeft: true))
        XCTAssertFalse(RoutineFocus.startsRest(focusOn: true, prescribedRest: 0, anythingLeft: true))
    }

    func testNoRestAfterTheRoutinesLastSet() {
        XCTAssertFalse(RoutineFocus.startsRest(focusOn: true, prescribedRest: 20, anythingLeft: false))
        let a = drill("A", planned: 1, done: 1)
        XCTAssertFalse(RoutineFocus.anythingLeft(in: [a]))
        XCTAssertTrue(RoutineFocus.anythingLeft(in: [a, drill("B", planned: 1)]))
    }

    func testThenNamesTheNextUnfinishedDrill() {
        let a = drill("A", planned: 2), b = drill("B", planned: 1, done: 1), c = drill("C", planned: 1)
        XCTAssertEqual(RoutineFocus.thenID(after: a.id, in: [a, b, c]), c.id)
        XCTAssertNil(RoutineFocus.thenID(after: a.id, in: [a, b]))
    }

    // MARK: - Recording in focus mode (prompt 348)

    func testEveryDisciplineButRacketGetsTheRecordButton() {
        XCTAssertTrue(RoutineFocus.showsRecord(for: drill("Plank", planned: 2)))
        XCTAssertTrue(RoutineFocus.showsRecord(for: climb()))
        var match = drill("Match", planned: 1)
        match.disciplineRaw = WorkoutDiscipline.racket.rawValue
        XCTAssertEqual(match.discipline, .racket)
        XCTAssertFalse(RoutineFocus.showsRecord(for: match), "a racket hero has its own camera controls")
    }

    func testRecordWaitsWhileTheInlineTimerHasARun() {
        XCTAssertNil(RoutineFocus.recordBlockedNotice(timerHasRun: false), "no run: the camera opens")
        XCTAssertEqual(RoutineFocus.recordBlockedNotice(timerHasRun: true),
                       "The timer is running. Stop it first: a recording times the set by itself.")
    }

    func testARestThatRanOutIsNotEndedUnderAnOpenCamera() {
        XCTAssertTrue(RoutineFocus.endsRestNow(focusOn: true, restRunning: true, reachedZero: true, recordBusy: false))
        XCTAssertFalse(RoutineFocus.endsRestNow(focusOn: true, restRunning: true, reachedZero: true, recordBusy: true),
                       "Rest over would be spoken into the recording")
        XCTAssertFalse(RoutineFocus.endsRestNow(focusOn: true, restRunning: true, reachedZero: false, recordBusy: false))
        XCTAssertFalse(RoutineFocus.endsRestNow(focusOn: false, restRunning: true, reachedZero: true, recordBusy: false))
        XCTAssertFalse(RoutineFocus.endsRestNow(focusOn: true, restRunning: false, reachedZero: true, recordBusy: false))
    }

    func testFocusDoesNotMoveOnUnderAnOpenCamera() {
        let a = drill("A", planned: 1, done: 1), b = drill("B", planned: 1)
        XCTAssertEqual(RoutineFocus.advanceTarget(from: a.id, in: [a, b], restRunning: false), b.id)
        XCTAssertNil(RoutineFocus.advanceTarget(from: a.id, in: [a, b], restRunning: false, recordBusy: true))
    }

    // MARK: - The rest ring's size (prompt 347)

    func testTheRestRingIsThePagersSizeOnThePagerAndTheHoldTimersInFocus() {
        XCTAssertEqual(RestRing.size(focusOn: false), 150)
        XCTAssertEqual(RestRing.size(focusOn: true), RestRing.focusSize)
        XCTAssertEqual(RestRing.focusSize, 260)
    }

    func testThePagersRingKeepsItsStrokeAndDigits() {
        XCTAssertEqual(RestRing.stroke(forSize: RestRing.pagerSize), 8)
        XCTAssertEqual(RestRing.digitSize(forSize: RestRing.pagerSize), 38)
    }

    func testTheFocusRingMatchesTheHoldTimersStrokeAndDigits() {
        // HoldTimerPanel draws a 14 pt stroke and digits at 0.26 of the diameter.
        XCTAssertEqual(RestRing.stroke(forSize: RestRing.focusSize), 14)
        XCTAssertEqual(RestRing.digitSize(forSize: RestRing.focusSize), 260 * 0.26, accuracy: 0.001)
    }
}
