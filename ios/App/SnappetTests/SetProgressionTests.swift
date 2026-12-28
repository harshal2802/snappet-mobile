import XCTest
@testable import Snappet

/// Unit tests for the pure progressive-sets rules (prompt 344): the ramp inside a session, whether a block's
/// target was met, the suggested next step, and writing an accepted step into the routine.
final class SetProgressionTests: XCTestCase {

    // MARK: - Builders

    private func holdBlock(_ name: String = "Ball bounce", sets: Int = 3, hold: Double = 30,
                           ramp: Bool = false) -> RoutineExercise {
        var block = RoutineExercise(exerciseId: "adhoc-duration", sets: sets, reps: "", restSeconds: 20,
                                    displayName: name, discipline: .timed, targetDurationSec: hold)
        block.rampSets = ramp ? true : nil
        return block
    }

    private func liftBlock(_ id: String = "bench", sets: Int = 4, reps: String = "5", weight: Double = 40,
                           unit: WeightUnit = .lb, ramp: Bool = false) -> RoutineExercise {
        var block = RoutineExercise(exerciseId: id, sets: sets, reps: reps, restSeconds: 90,
                                    weight: weight, weightUnit: unit)
        block.rampSets = ramp ? true : nil
        return block
    }

    private func held(_ seconds: [Double]) -> [SetLog] {
        seconds.map { SetLog(completedAt: Date(timeIntervalSince1970: 0), durationSec: $0) }
    }

    private func lifted(_ sets: [(Int, Double)], unit: WeightUnit = .lb) -> [SetLog] {
        sets.map { SetLog(actualReps: $0.0, actualWeight: $0.1, weightUnit: unit,
                          completedAt: Date(timeIntervalSince1970: 0)) }
    }

    private func session(_ block: RoutineExercise, sets: [SetLog]) -> SessionExercise {
        var ex = RoutineSessionBuilder.sessionExercise(from: block, defaultUnit: .lb)
        ex.sets = sets
        return ex
    }

    private func review(_ pairs: [(RoutineExercise, [SetLog])], best: Double? = nil) -> SetProgression.Review {
        SetProgression.review(exercises: pairs.map { session($0.0, sets: $0.1) }, blocks: pairs.map(\.0),
                              defaultUnit: .lb, step: { $0 == .lb ? 5 : 2.5 }, best: { _, _ in best },
                              name: { $0.displayName ?? $0.exerciseId })
    }

    // MARK: - Ramp

    func testRampFractionsEndOnTheTarget() {
        XCTAssertEqual(SetProgression.rampFractions(sets: 0), [])
        XCTAssertEqual(SetProgression.rampFractions(sets: 1), [1])
        XCTAssertEqual(SetProgression.rampFractions(sets: 2), [0.7, 1])
        XCTAssertEqual(SetProgression.rampFractions(sets: 3), [0.6, 0.8, 1])
        XCTAssertEqual(SetProgression.rampFractions(sets: 4), [0.5, 0.7, 0.85, 1])
        let six = SetProgression.rampFractions(sets: 6)
        XCTAssertEqual(six.count, 6)
        XCTAssertEqual(six.first ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(six.last ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(six, six.sorted(), "a ramp only goes up")
    }

    func testFourSetsRampToFortyPounds() {
        // The owner's example: 4 sets, warm up first, then try to touch the max (40 lb, 5 lb steps).
        let weights = (0..<4).map { SetProgression.rampedWeight(top: 40, index: $0, sets: 4, step: 5) }
        XCTAssertEqual(weights, [20, 30, 35, 40])
    }

    func testARampedWeightStaysOnTheStepGridAndUnderTheTarget() {
        XCTAssertEqual(SetProgression.rampedWeight(top: 42.5, index: 0, sets: 3, step: 2.5), 25)
        XCTAssertEqual(SetProgression.rampedWeight(top: 42.5, index: 2, sets: 3, step: 2.5), 42.5)
        XCTAssertEqual(SetProgression.rampedWeight(top: 3, index: 0, sets: 3, step: 5), 3, "never above a tiny target")
        XCTAssertEqual(SetProgression.rampedWeight(top: 0, index: 0, sets: 3, step: 5), 0)
    }

    func testAnExtraSetPastThePlanWorksAtTheTarget() {
        XCTAssertEqual(SetProgression.rampedWeight(top: 40, index: 7, sets: 4, step: 5), 40)
        XCTAssertEqual(SetProgression.rampStage(index: 7, sets: 4), .top)
    }

    func testRampedHoldsStepByFiveSeconds() {
        let holds = (0..<4).map { SetProgression.rampedSeconds(top: 30, index: $0, sets: 4) }
        XCTAssertEqual(holds, [15, 20, 25, 30])
        XCTAssertEqual(SetProgression.rampedSeconds(top: 8, index: 0, sets: 3), 5)
    }

    func testRampStagesAndHint() {
        XCTAssertEqual(SetProgression.rampStage(index: 0, sets: 4), .warmUp)
        XCTAssertEqual(SetProgression.rampStage(index: 2, sets: 4), .build)
        XCTAssertEqual(SetProgression.rampStage(index: 3, sets: 4), .top)
        XCTAssertEqual(SetProgression.rampHint(index: 0, sets: 4, value: "20 lb", top: "40 lb"), "Warm-up · 20 lb of 40 lb")
        XCTAssertEqual(SetProgression.rampHint(index: 3, sets: 4, value: "40 lb", top: "40 lb"), "Top set · 40 lb")
    }

    func testTheHoldTimerCountsDownFromTheRampedTarget() {
        var ex = RoutineSessionBuilder.sessionExercise(from: holdBlock(sets: 4, ramp: true), defaultUnit: .lb)
        XCTAssertEqual(ex.rampSets, true)
        XCTAssertEqual(HoldTimer.targetSeconds(for: ex, setIndex: 0), 15)
        XCTAssertEqual(HoldTimer.targetSeconds(for: ex, setIndex: 3), 30)
        XCTAssertEqual(HoldTimer.targetSeconds(for: ex), 30, "no set index: the full target")
        XCTAssertEqual(HoldTimer.rampHint(for: ex, setIndex: 0), "Warm-up · 0:15 of 0:30")
        ex.rampSets = nil
        XCTAssertEqual(HoldTimer.targetSeconds(for: ex, setIndex: 0), 30)
        XCTAssertNil(HoldTimer.rampHint(for: ex, setIndex: 0))
    }

    func testABlockThatNeverRampedCarriesNothing() {
        let se = RoutineSessionBuilder.sessionExercise(from: liftBlock(), defaultUnit: .lb)
        XCTAssertNil(se.rampSets)
    }

    // MARK: - Was the target met?

    func testEverySetAtTheHoldIsABump() {
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 3, ramp: false, durations: [30, 30, 30]), .bump)
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 3, ramp: false, durations: [30, 34, 29.6]), .bump)
    }

    func testAMissedHoldStays() {
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 3, ramp: false, durations: [30, 30, 22]),
                       .hold(met: 2, of: 3))
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 3, ramp: false, durations: [30, 30]),
                       .hold(met: 2, of: 3), "a set not done is a set that did not get there")
    }

    func testARampedHoldOnlyNeedsItsTopSet() {
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 4, ramp: true, durations: [15, 20, 25, 30]), .bump)
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 4, ramp: true, durations: [15, 20, 25, 26]),
                       .hold(met: 0, of: 1))
    }

    func testNothingLoggedIsNotJudged() {
        XCTAssertEqual(SetProgression.holdVerdict(target: 30, planned: 3, ramp: false, durations: []), .notWorked)
        XCTAssertEqual(SetProgression.holdVerdict(target: 0, planned: 3, ramp: false, durations: [30]), .notWorked)
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: 5, planned: 4, ramp: false, sets: []), .notWorked)
    }

    func testWeightNeedsTheRepsToo() {
        let four = Array(repeating: SetProgression.LiftedSet(weight: 40, reps: 5), count: 4)
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: 5, planned: 4, ramp: false, sets: four), .bump)
        var short = four
        short[3].reps = 3
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: 5, planned: 4, ramp: false, sets: short),
                       .hold(met: 3, of: 4))
        // No number in the block's reps ("max"): the weight alone decides.
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: nil, planned: 4, ramp: false, sets: short), .bump)
    }

    func testARampedLiftOnlyNeedsItsTopSet() {
        let ramp = [20.0, 30, 35, 40].map { SetProgression.LiftedSet(weight: $0, reps: 5) }
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: 5, planned: 4, ramp: true, sets: ramp), .bump)
        XCTAssertEqual(SetProgression.weightVerdict(target: 40, targetReps: 5, planned: 4, ramp: true,
                                                    sets: Array(ramp.prefix(3))), .hold(met: 0, of: 1))
    }

    func testTargetRepsReadsTheLowEnd() {
        XCTAssertEqual(SetProgression.targetReps("8"), 8)
        XCTAssertEqual(SetProgression.targetReps("8-12"), 8)
        XCTAssertEqual(SetProgression.targetReps(" 10 each side"), 10)
        XCTAssertNil(SetProgression.targetReps("max"))
        XCTAssertNil(SetProgression.targetReps(""))
    }

    // MARK: - The review

    func testThirtySecondsMetSuggestsThirtyFiveOrForty() {
        // The owner's example: 30 s today → challenge 35–40 s next time.
        let block = holdBlock()
        let r = review([(block, held([30, 30, 30]))])
        XCTAssertEqual(r.bumps.count, 1)
        XCTAssertTrue(r.stays.isEmpty)
        let s = r.bumps[0]
        XCTAssertEqual(s.id, block.id)
        XCTAssertEqual(s.current, 30)
        XCTAssertEqual(s.next, 35)
        XCTAssertEqual(s.stretch, 40)
        XCTAssertEqual(s.reason, "You held 0:30 on all 3 sets.")
        XCTAssertEqual(s.format(s.next), "0:35")
    }

    func testAMissedHoldIsListedAsStaying() {
        let r = review([(holdBlock(), held([30, 30, 20]))])
        XCTAssertTrue(r.bumps.isEmpty)
        XCTAssertEqual(r.stays.map(\.text), ["Stay at 0:30: 2 of 3 sets got there."])
    }

    func testFortyPoundsMetSuggestsOneStepMore() {
        let r = review([(liftBlock(), lifted([(5, 40), (5, 40), (5, 40), (5, 40)]))], best: 45)
        XCTAssertEqual(r.bumps.count, 1)
        let s = r.bumps[0]
        XCTAssertEqual(s.measure, .weight(.lb))
        XCTAssertEqual(s.next, 45)
        XCTAssertNil(s.stretch)
        XCTAssertEqual(s.reason, "You got all 4 sets at 40 lb.")
        XCTAssertEqual(s.best, 45)
        XCTAssertEqual(s.format(s.next), "45 lb")
    }

    func testARampedLiftThatTouchedTheTopIsABump() {
        let r = review([(liftBlock(ramp: true), lifted([(5, 20), (5, 30), (5, 35), (5, 40)]))])
        XCTAssertEqual(r.bumps.first?.reason, "Your top set reached 40 lb.")
    }

    func testSetsLoggedInKilogramsAreComparedInTheBlocksUnit() {
        // 20 kg is about 44 lb: over a 40 lb target.
        let r = review([(liftBlock(sets: 1), lifted([(5, 20)], unit: .kg))])
        XCTAssertEqual(r.bumps.count, 1)
    }

    func testBlocksWithNoTargetAndUntouchedBlocksAreLeftOut() {
        let noWeight = RoutineExercise(exerciseId: "pullups", sets: 3, reps: "8", restSeconds: 90)
        let openHold = RoutineExercise(exerciseId: "adhoc-duration", sets: 2, reps: "", restSeconds: 0,
                                       displayName: "Free hold", discipline: .timed)
        let r = review([(noWeight, lifted([(8, 0)])), (openHold, held([42])), (holdBlock(), [])])
        XCTAssertTrue(r.isEmpty)
    }

    func testAProtocolIsNeverJudged() {
        var block = holdBlock()
        block.timedSpec = .tabata
        XCTAssertNil(SetProgression.holdTarget(of: block))
    }

    func testHoldIncrements() {
        XCTAssertEqual(SetProgression.holdIncrement(for: 30), 5)
        XCTAssertEqual(SetProgression.holdIncrement(for: 60), 10)
        XCTAssertEqual(SetProgression.holdIncrement(for: 180), 15)
    }

    // MARK: - Accepting a step

    func testAcceptingAHoldMovesTheBlockAndItsCountDown() {
        var block = holdBlock()
        block.timedSpec = .hold(30)
        let other = liftBlock()
        let suggestion = review([(block, held([30, 30, 30]))]).bumps[0]
        let out = SetProgression.applying(35, of: suggestion, to: [block, other])
        XCTAssertEqual(out[0].targetDurationSec, 35)
        XCTAssertEqual(out[0].timedSpec?.workSec, 35)
        XCTAssertEqual(out[1], other, "no other block is touched")
    }

    func testAcceptingAWeightMovesOnlyThatBlock() {
        let block = liftBlock()
        let suggestion = review([(block, lifted([(5, 40), (5, 40), (5, 40), (5, 40)]))]).bumps[0]
        let out = SetProgression.applying(suggestion.next, of: suggestion, to: [block])
        XCTAssertEqual(out[0].weight, 45)
        XCTAssertEqual(out[0].weightUnit, .lb)
        XCTAssertEqual(out[0].sets, 4)
    }

    // MARK: - Best so far

    func testBestWeightReadsCompletedSetsInTheUnit() {
        func past(_ sets: [SetLog]) -> WorkoutSession {
            WorkoutSession(routineName: "Push", completedAt: Date(timeIntervalSince1970: 100),
                           exercises: [SessionExercise(exerciseId: "bench", targetSets: 0, targetReps: "",
                                                       targetRestSeconds: 0, sets: sets)])
        }
        var notDone = SetLog(actualReps: 1, actualWeight: 500, weightUnit: .lb)
        notDone.completedAt = nil
        let sessions = [past(lifted([(5, 40), (3, 45)])), past([notDone])]
        XCTAssertEqual(SetProgression.bestWeight(exerciseId: "bench", unit: .lb, sessions: sessions), 45)
        XCTAssertNil(SetProgression.bestWeight(exerciseId: "squat", unit: .lb, sessions: sessions))
    }

    func testStayReasonReadsNaturallyForOneSet() {
        XCTAssertEqual(SetProgression.stayReason(ramp: false, met: 0, need: 1), "the set stopped short of it")
        XCTAssertEqual(SetProgression.stayReason(ramp: false, met: 2, need: 3), "2 of 3 sets got there")
        XCTAssertEqual(SetProgression.stayReason(ramp: true, met: 0, need: 1), "your top set didn't reach it")
    }
}
