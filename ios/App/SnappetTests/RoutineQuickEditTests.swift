import XCTest
@testable import Snappet

/// Unit tests for the pure "order & sets" quick edit (prompt 343): the rows, moving one, and applying the
/// edit to a saved routine, to a running session, and to the routine a session was started from.
final class RoutineQuickEditTests: XCTestCase {

    // MARK: - Builders

    private func strength(_ id: String, sets: Int = 3) -> RoutineExercise {
        RoutineExercise(exerciseId: id, sets: sets, reps: "8", restSeconds: 90)
    }

    private func hold(_ name: String, sets: Int = 3) -> RoutineExercise {
        RoutineExercise(exerciseId: "adhoc-duration", sets: sets, reps: "", restSeconds: 20,
                        displayName: name, discipline: .timed, targetDurationSec: 30)
    }

    private func tabata() -> RoutineExercise {
        var block = RoutineExercise(exerciseId: "adhoc-duration", sets: 1, reps: "", restSeconds: 60,
                                    displayName: "Tabata", discipline: .timed)
        block.timedSpec = .tabata
        return block
    }

    private func rows(_ blocks: [RoutineExercise]) -> [RoutineQuickEdit.Row] {
        RoutineQuickEdit.rows(for: blocks) { $0.displayName ?? $0.exerciseId }
    }

    private func session(from blocks: [RoutineExercise]) -> [SessionExercise] {
        blocks.map { RoutineSessionBuilder.sessionExercise(from: $0, defaultUnit: .kg) }
    }

    private func sessionRows(_ exercises: [SessionExercise]) -> [RoutineQuickEdit.Row] {
        RoutineQuickEdit.rows(forSession: exercises) { $0.displayName ?? $0.exerciseId }
    }

    // MARK: - Rows

    func testRowsFollowTheBlocks() {
        let r = rows([strength("bench", sets: 4), hold("Plank", sets: 2)])
        XCTAssertEqual(r.map(\.name), ["bench", "Plank"])
        XCTAssertEqual(r.map(\.sets), [4, 2])
        XCTAssertEqual(r.map(\.countLabel), ["4 sets", "2 sets"])
        XCTAssertTrue(r.allSatisfy(\.setsEditable))
    }

    func testAProtocolRunsOnceAndItsCountIsNotEditable() {
        let r = rows([tabata()])
        XCTAssertFalse(r[0].setsEditable)
        XCTAssertEqual(r[0].countLabel, "Runs once")
    }

    func testAClimbCountsAttempts() {
        let block = RoutineExercise(exerciseId: "climb", sets: 1, reps: "", restSeconds: 180,
                                    displayName: "Boulder", discipline: .climb)
        XCTAssertEqual(rows([block])[0].countLabel, "1 attempt")
    }

    // MARK: - Moving

    func testMoveDownAndUp() {
        let r = rows([strength("a"), strength("b"), strength("c")])
        XCTAssertEqual(RoutineQuickEdit.moved(r, at: 0, by: 1).map(\.name), ["b", "a", "c"])
        XCTAssertEqual(RoutineQuickEdit.moved(r, at: 2, by: -1).map(\.name), ["a", "c", "b"])
    }

    func testMovingPastAnEdgeChangesNothing() {
        let r = rows([strength("a"), strength("b")])
        XCTAssertEqual(RoutineQuickEdit.moved(r, at: 0, by: -1), r)
        XCTAssertEqual(RoutineQuickEdit.moved(r, at: 1, by: 1), r)
        XCTAssertEqual(RoutineQuickEdit.moved(r, at: 5, by: 1), r)
    }

    // MARK: - A saved routine

    func testApplyReordersAndSetsCountsOnTheRoutine() {
        let blocks = [strength("a", sets: 3), hold("Plank", sets: 2), strength("c", sets: 5)]
        var r = RoutineQuickEdit.moved(rows(blocks), at: 2, by: -1)   // a, c, Plank
        r[0].sets = 4
        let out = RoutineQuickEdit.apply(r, to: blocks)
        XCTAssertEqual(out.map(\.id), [blocks[0].id, blocks[2].id, blocks[1].id])
        XCTAssertEqual(out.map(\.sets), [4, 5, 2])
        // Everything else about a block is untouched.
        XCTAssertEqual(out[2].targetDurationSec, 30)
        XCTAssertEqual(out[0].reps, "8")
    }

    func testApplyNeverDropsABlock() {
        let blocks = [strength("a"), strength("b"), strength("c")]
        let out = RoutineQuickEdit.apply(Array(rows(blocks).prefix(1)), to: blocks)
        XCTAssertEqual(out.map(\.id), blocks.map(\.id))
    }

    func testApplyClampsCounts() {
        let blocks = [strength("a")]
        var r = rows(blocks)
        r[0].sets = 0
        XCTAssertEqual(RoutineQuickEdit.apply(r, to: blocks)[0].sets, 1)
        r[0].sets = 99
        XCTAssertEqual(RoutineQuickEdit.apply(r, to: blocks)[0].sets, RoutineQuickEdit.maxSets)
    }

    func testApplyLeavesAProtocolsCountAlone() {
        let blocks = [tabata()]
        var r = rows(blocks)
        r[0].sets = 4
        XCTAssertEqual(RoutineQuickEdit.apply(r, to: blocks)[0].sets, 1)
    }

    // MARK: - A running session

    func testSessionRowsReadThePlan() {
        let exercises = session(from: [strength("a", sets: 3), hold("Plank", sets: 2)])
        let r = sessionRows(exercises)
        XCTAssertEqual(r.map(\.sets), [3, 2])
        XCTAssertEqual(r.map(\.minSets), [1, 1])
        XCTAssertTrue(r.allSatisfy(\.setsEditable))
    }

    func testAnExerciseWithNoPlanIsOpen() {
        let adhoc = SessionExercise(exerciseId: "adhoc-duration", targetSets: 0, targetReps: "",
                                    targetRestSeconds: 0, sets: [], displayName: "Free hold",
                                    kindRaw: SetKind.duration.rawValue)
        let r = sessionRows([adhoc])
        XCTAssertEqual(r[0].sets, 0)
        XCTAssertEqual(r[0].minSets, 0)
        XCTAssertEqual(r[0].countLabel, "Open")
    }

    func testApplyToSessionReordersAndWritesTheSessionsOwnPlan() {
        let exercises = session(from: [strength("a", sets: 3), hold("Plank", sets: 2)])
        var r = RoutineQuickEdit.moved(sessionRows(exercises), at: 0, by: 1)   // Plank, a
        r[0].sets = 4
        let out = RoutineQuickEdit.apply(r, toSession: exercises)
        XCTAssertEqual(out.map(\.id), [exercises[1].id, exercises[0].id])
        XCTAssertEqual(out[0].plannedSets, 4, "a changed count is the session's own plan")
        XCTAssertNil(out[1].plannedSets, "an unchanged count is left to the routine's target")
        XCTAssertEqual(QuickSessionPager.plannedCount(for: out[1]), 3)
    }

    func testApplyToSessionKeepsLoggedSets() {
        var exercises = session(from: [strength("a", sets: 3), strength("b", sets: 3)])
        exercises[0].sets = [SetLog(actualReps: 8, actualWeight: 60, weightUnit: .kg,
                                    completedAt: Date(timeIntervalSince1970: 0))]
        let out = RoutineQuickEdit.apply(RoutineQuickEdit.moved(sessionRows(exercises), at: 0, by: 1),
                                         toSession: exercises)
        XCTAssertEqual(out[1].sets.count, 1)
        XCTAssertEqual(out[1].id, exercises[0].id)
    }

    // MARK: - The routine a session came from

    func testEachSessionExercisePairsWithItsBlock() {
        let blocks = [hold("Plank"), strength("a"), hold("Plank")]
        let exercises = session(from: blocks)
        let pairs = RoutineQuickEdit.blockIndexes(for: exercises, in: blocks)
        XCTAssertEqual(pairs[exercises[0].id], 0)
        XCTAssertEqual(pairs[exercises[1].id], 1)
        XCTAssertEqual(pairs[exercises[2].id], 2, "two blocks of the same drill pair in order")
    }

    func testAnExerciseAddedInTheSessionPairsWithNothing() {
        let blocks = [strength("a")]
        var exercises = session(from: blocks)
        exercises.append(SessionExercise(exerciseId: "extra", targetSets: 0, targetReps: "",
                                         targetRestSeconds: 0, sets: []))
        XCTAssertNil(RoutineQuickEdit.blockIndexes(for: exercises, in: blocks)[exercises[1].id])
    }

    func testTheSameEditReachesTheSavedRoutine() {
        let blocks = [strength("a", sets: 3), hold("Plank", sets: 2), strength("c", sets: 5)]
        let exercises = session(from: blocks)
        var r = RoutineQuickEdit.moved(sessionRows(exercises), at: 0, by: 1)   // Plank, a, c
        r[0].sets = 4
        let out = RoutineQuickEdit.apply(sessionRows: r, session: exercises, toRoutine: blocks)
        XCTAssertEqual(out.map(\.id), [blocks[1].id, blocks[0].id, blocks[2].id])
        XCTAssertEqual(out.map(\.sets), [4, 3, 5])
    }

    func testABlockRemovedFromTheSessionKeepsItsPlaceInTheRoutine() {
        let blocks = [strength("a"), strength("b"), strength("c")]
        var exercises = session(from: blocks)
        exercises.remove(at: 1)   // "b" was removed in the session
        let r = RoutineQuickEdit.moved(sessionRows(exercises), at: 0, by: 1)   // c, a
        let out = RoutineQuickEdit.apply(sessionRows: r, session: exercises, toRoutine: blocks)
        XCTAssertEqual(out.map(\.exerciseId), ["c", "b", "a"])
    }

    func testAnExerciseAddedInTheSessionIsNotAddedToTheRoutine() {
        let blocks = [strength("a"), strength("b")]
        var exercises = session(from: blocks)
        exercises.insert(SessionExercise(exerciseId: "extra", targetSets: 0, targetReps: "",
                                         targetRestSeconds: 0, sets: []), at: 0)
        let out = RoutineQuickEdit.apply(sessionRows: sessionRows(exercises), session: exercises, toRoutine: blocks)
        XCTAssertEqual(out.map(\.exerciseId), ["a", "b"])
    }

    func testOneMoreSetAddedEarlierTodayStaysOutOfTheRoutine() {
        let blocks = [strength("a", sets: 3), strength("b", sets: 3)]
        var exercises = session(from: blocks)
        exercises[0].plannedSets = 4   // "one more set" during the session
        let r = RoutineQuickEdit.moved(sessionRows(exercises), at: 0, by: 1)   // only reordered
        let out = RoutineQuickEdit.apply(sessionRows: r, session: exercises, toRoutine: blocks)
        XCTAssertEqual(out.map(\.exerciseId), ["b", "a"])
        XCTAssertEqual(out.map(\.sets), [3, 3])
    }
}
