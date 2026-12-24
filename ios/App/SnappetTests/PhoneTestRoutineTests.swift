#if DEBUG
import SwiftData
import XCTest
@testable import Snappet

/// The debug-only "Phone test" routine (prompt 346): it is the routine the phone checklist describes, it is
/// added once, and adding it changes nothing else in the store.
@MainActor
final class PhoneTestRoutineTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        suiteName = "PhoneTestRoutineTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private var context: ModelContext { container.mainContext }

    private func stored() throws -> [Routine] {
        try context.fetch(FetchDescriptor<Routine>())
    }

    // MARK: - The routine is the one the checklist describes

    func testTheBlocksAreTheChecklistsFourDrills() {
        let blocks = PhoneTestRoutine.blocks()
        XCTAssertEqual(blocks.map { $0.displayName ?? $0.exerciseId },
                       ["Cat stretch", "World's Greatest Stretch", "Hamstring stretch", "Goblet_Squat"])
        XCTAssertEqual(blocks.map(\.sets), [1, 2, 1, 4])
        XCTAssertEqual(blocks.map(\.targetDurationSec), [10, 20, 30, nil])
        XCTAssertEqual(blocks.map(\.restSeconds), [0, 10, 0, 0])
        XCTAssertEqual(blocks.map { $0.rampSets == true }, [false, true, false, true])
        XCTAssertEqual(blocks.map(\.discipline), [.timed, .timed, .timed, .strength])
        XCTAssertEqual(blocks[3].weight, 40)
        XCTAssertEqual(blocks[3].weightUnit, .lb)
        XCTAssertEqual(blocks[3].reps, "5")
    }

    func testTheHoldsAreFixedCountDowns() {
        for block in PhoneTestRoutine.blocks().prefix(3) {
            XCTAssertEqual(block.timedSpec, TimedExerciseSpec.hold(Int(block.targetDurationSec ?? 0)),
                           "\(block.displayName ?? "") counts down from its hold")
        }
    }

    func testTheRampNumbersTheChecklistQuotes() {
        // World's Greatest Stretch: 0:20 over 2 sets.
        XCTAssertEqual((0..<2).map { SetProgression.rampedSeconds(top: 20, index: $0, sets: 2) }, [15, 20])
        // Goblet squat: 40 lb over 4 sets with a 5 lb step.
        XCTAssertEqual((0..<4).map { SetProgression.rampedWeight(top: 40, index: $0, sets: 4, step: 5) },
                       [20, 30, 35, 40])
    }

    func testASessionStartedFromItCarriesTheRampsAndTheWeightInPounds() {
        let session = RoutineSessionBuilder.exercises(from: PhoneTestRoutine.routine(), defaultUnit: .kg)
        XCTAssertEqual(session.count, 4)
        XCTAssertEqual(session.map { $0.rampSets == true }, [false, true, false, true])
        XCTAssertEqual(session.map(\.targetDurationSec), [10, 20, 30, nil])
        XCTAssertEqual(session[3].targetWeight, 40)
        XCTAssertEqual(session[3].targetWeightUnit, .lb, "the block names its unit, whatever the person's default")
        XCTAssertTrue(session.allSatisfy { $0.sets.isEmpty }, "nothing is logged before the first set")
    }

    func testItIsAPlainRoutineOfTheirsNotAStarter() {
        let routine = PhoneTestRoutine.routine(now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(routine.id, PhoneTestRoutine.id)
        XCTAssertEqual(routine.name, "Phone test")
        XCTAssertFalse(routine.isStarter)
        XCTAssertNil(routine.starterKey)
        XCTAssertEqual(routine.updatedAt, Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: - Added once, and nothing else is touched

    func testItIsAddedOnceAndLeavesOtherRoutinesAsTheyWere() throws {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let mine = Routine(name: "Mine", exercises: [RoutineExercise(exerciseId: "Pushups", sets: 3, reps: "8",
                                                                     restSeconds: 60)],
                           createdAt: stamp, updatedAt: stamp)
        context.insert(mine)
        try context.save()

        XCTAssertTrue(PhoneTestRoutine.seedIfNeeded(context: context, defaults: defaults))
        XCTAssertEqual(try stored().count, 2)
        XCTAssertEqual(try stored().filter { $0.id == PhoneTestRoutine.id }.map(\.name), ["Phone test"])
        XCTAssertFalse(PhoneTestRoutine.seedIfNeeded(context: context, defaults: defaults),
                       "a second look adds nothing")
        let after = try stored()
        XCTAssertEqual(after.count, 2)

        let kept = try XCTUnwrap(after.first { $0.id == mine.id })
        XCTAssertEqual(kept.name, "Mine")
        XCTAssertEqual(kept.updatedAt, stamp)
        XCTAssertEqual(kept.exercises.map(\.exerciseId), ["Pushups"])
        XCTAssertEqual(kept.exercises.first?.sets, 3)
    }

    func testADeletedCopyDoesNotComeBack() throws {
        XCTAssertTrue(PhoneTestRoutine.seedIfNeeded(context: context, defaults: defaults))
        let added = try stored()
        let copy = try XCTUnwrap(added.first { $0.id == PhoneTestRoutine.id })
        context.delete(copy)
        try context.save()

        XCTAssertFalse(PhoneTestRoutine.seedIfNeeded(context: context, defaults: defaults))
        XCTAssertTrue(try stored().isEmpty)
    }

    func testACopyAlreadyInTheStoreIsLeftAsItIs() throws {
        // e.g. a restored backup on a fresh install: the copy is there, edited, and the flag is not set.
        let copy = PhoneTestRoutine.routine()
        copy.name = "Phone test (mine now)"
        copy.exercises = Array(copy.exercises.prefix(1))
        context.insert(copy)
        try context.save()

        XCTAssertFalse(PhoneTestRoutine.seedIfNeeded(context: context, defaults: defaults))
        let all = try stored()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.name, "Phone test (mine now)")
        XCTAssertEqual(all.first?.exercises.count, 1)
        XCTAssertTrue(defaults.bool(forKey: PhoneTestRoutine.seededKey))
    }

    // MARK: - Never on a test launch

    func testItNeverRunsOnATestLaunchOrUnderTheUnitTestHost() {
        XCTAssertTrue(PhoneTestRoutine.mayRun(arguments: ["Snappet"], environment: [:]))
        XCTAssertFalse(PhoneTestRoutine.mayRun(arguments: ["Snappet", "-uiTestFreshStore"], environment: [:]))
        for argument in UITestStore.testLaunchArguments {
            XCTAssertFalse(PhoneTestRoutine.mayRun(arguments: ["Snappet", argument], environment: [:]), argument)
        }
        XCTAssertFalse(PhoneTestRoutine.mayRun(arguments: ["Snappet"],
                                               environment: ["XCTestConfigurationFilePath": "/tmp/x"]))
    }
}
#endif
