#if DEBUG
import Foundation
import SwiftData

/// A ready-made routine for checking routine play on a real phone (prompt 346). **Debug builds only**: a
/// TestFlight or App Store build never contains this file's code.
///
/// The phone checklist (`docs/testing/routine-play-upgrades-checklist.md`) used to open with six hand steps
/// that set a starter routine up (two holds shortened, a ramp switched on, a block moved, a set count
/// lowered). The owner's words on 2026-12-24: "figure out why it's asking the step it can automatically do."
/// So the routine is added ready, and the test starts at Start Workout.
///
/// It is **added once per install** and touches nothing else: no other routine is read for anything but the
/// "is my copy already there" check, none is changed, and a copy the owner deleted does not come back. It is
/// a plain routine of theirs from then on (not a starter), so they can edit or delete it like any other.
/// Never on a UI-test launch or under the unit-test host: UI tests open "the first routine row" and expect a
/// starter there.
enum PhoneTestRoutine {
    static let name = "Phone test"

    /// The routine's fixed id: how a later launch (or a restored backup) is known to hold the copy already.
    static let id = UUID(uuidString: "5E57AB1E-0346-4C0D-8E57-0000000C0DE5") ?? UUID()

    /// Set the first time a debug build looks, whether or not a copy had to be added.
    static let seededKey = "debug.phoneTestRoutine.seeded.v1"

    static let detail = "Debug builds only. A short routine for checking the timer voice, the ramps, "
        + "Next time and the session note on a phone. Safe to delete."

    /// The four blocks, each there for one check on the list:
    /// 1. **Cat stretch**, 0:10 × 1: a short count-down to zero (the voice line; Next time offers 0:15).
    /// 2. **World's Greatest Stretch**, 0:20 × 2, ramped, 10 s rest: the ring at 0:15 then 0:20, "set 2 of 2",
    ///    and the rest-over line.
    /// 3. **Hamstring stretch**, 0:30 × 1: stopped early by hand (no voice, and Next time says stay).
    /// 4. **Goblet squat**, 4 × 5 at 40 lb, ramped: the weights 20, 30, 35, 40 with a 5 lb step.
    static func blocks() -> [RoutineExercise] {
        let cat = StarterRoutines.Block.timed(key: "timed.cat-stretch", name: "Cat stretch", holdSec: 10,
                                              sets: 1, rest: 0, category: .other).routineExercise
        var stretch = StarterRoutines.Block.timed(key: "timed.worlds-greatest", name: "World's Greatest Stretch",
                                                  holdSec: 20, sets: 2, rest: 10, category: .other).routineExercise
        stretch.rampSets = true
        let hamstring = StarterRoutines.Block.timed(key: "timed.hamstring-stretch", name: "Hamstring stretch",
                                                    holdSec: 30, sets: 1, rest: 0, category: .legs).routineExercise
        var squat = RoutineExercise(exerciseId: "Goblet_Squat", sets: 4, reps: "5", restSeconds: 0,
                                    weight: 40, weightUnit: .lb)
        squat.rampSets = true
        return [cat, stretch, hamstring, squat]
    }

    /// A fresh copy, dated `now` so it sits at the top of the owner's routines.
    static func routine(now: Date = .now) -> Routine {
        Routine(id: id, name: name, exercises: blocks(), createdAt: now, updatedAt: now, isStarter: false,
                detail: detail)
    }

    /// Whether this launch may add it: never a UI-test launch (its store is a throwaway, and its tests count on
    /// the starters' order) and never the unit-test host.
    static func mayRun(arguments: [String], environment: [String: String]) -> Bool {
        !UITestStore.isTestLaunch(arguments) && environment["XCTestConfigurationFilePath"] == nil
    }

    /// Add the routine if this install has never looked before and no copy is in the store. Returns whether
    /// one was added. Changes no other row.
    @MainActor
    @discardableResult
    static func seedIfNeeded(context: ModelContext, defaults: UserDefaults = .standard, now: Date = .now) -> Bool {
        guard !defaults.bool(forKey: seededKey) else { return false }
        // Without a readable store nothing is added and nothing is remembered: the next launch looks again.
        guard let stored = try? context.fetch(FetchDescriptor<Routine>()) else { return false }
        defaults.set(true, forKey: seededKey)
        guard !stored.contains(where: { $0.id == id }) else { return false }
        context.insert(routine(now: now))
        try? context.save()
        return true
    }
}
#endif
