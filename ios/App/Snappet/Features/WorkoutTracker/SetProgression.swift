import Foundation

/// Pure rules for **progressive sets** (prompt 344). Two things, both from the owner's asks:
///
/// 1. **Ramp inside a session**: with "ramp" on, a block's sets build toward its target — the first is a
///    warm-up, the last tries to touch the target ("4 sets: warm up first, then try to touch the max").
/// 2. **Suggest the next step, never apply it**: after a routine session, a block whose target was met gets a
///    suggestion ("30 s today → 35 s next time?"); one that was missed stays where it is. The person answers
///    on the finish screen; only a yes changes the saved routine.
///
/// Named `SetProgression` — `Features/Progression` is the training buddy, a different thing. No SwiftUI /
/// SwiftData: `SetProgressionTests`.
enum SetProgression {

    // MARK: - Ramp

    /// The share of the target each set works at. The last set is the target; the ones before build up to it.
    static func rampFractions(sets: Int) -> [Double] {
        switch sets {
        case ...0: return []
        case 1:    return [1]
        case 2:    return [0.7, 1]
        case 3:    return [0.6, 0.8, 1]
        case 4:    return [0.5, 0.7, 0.85, 1]
        default:   return (0..<sets).map { 0.5 + 0.5 * Double($0) / Double(sets - 1) }
        }
    }

    /// The share for the set at `index` (0-based). A set past the plan (an extra set) works at the target.
    static func rampFraction(index: Int, sets: Int) -> Double {
        let fractions = rampFractions(sets: sets)
        guard !fractions.isEmpty else { return 1 }
        return fractions[min(max(0, index), fractions.count - 1)]
    }

    enum RampStage: Equatable, Sendable {
        case warmUp, build, top
        var label: String {
            switch self {
            case .warmUp: return "Warm-up"
            case .build:  return "Build"
            case .top:    return "Top set"
            }
        }
    }

    static func rampStage(index: Int, sets: Int) -> RampStage {
        if index >= sets - 1 { return .top }
        return index <= 0 ? .warmUp : .build
    }

    /// The weight for the set at `index` of a ramp to `top`, on the person's ± step grid, never above `top`
    /// and never below one step (or `top` itself when that is smaller).
    static func rampedWeight(top: Double, index: Int, sets: Int, step: Double) -> Double {
        guard top > 0 else { return 0 }
        let raw = top * rampFraction(index: index, sets: sets)
        guard step > 0 else { return raw }
        let snapped = (raw / step).rounded() * step
        return min(top, max(step, snapped))
    }

    /// The hold for the set at `index` of a ramp to `top` seconds, in 5 s steps, never above `top`.
    static func rampedSeconds(top: Double, index: Int, sets: Int) -> Double {
        guard top > 0 else { return 0 }
        let raw = top * rampFraction(index: index, sets: sets)
        let snapped = (raw / 5).rounded() * 5
        return min(top, max(5, snapped))
    }

    /// "Warm-up · 20 of 40 lb" — the line under a ramped set's steppers / timer.
    static func rampHint(index: Int, sets: Int, value: String, top: String) -> String {
        let stage = rampStage(index: index, sets: sets)
        return stage == .top ? "\(stage.label) · \(top)" : "\(stage.label) · \(value) of \(top)"
    }

    // MARK: - Was the target met?

    enum Verdict: Equatable, Sendable {
        /// The target was met: suggest the next step.
        case bump
        /// Worked, but not all the way: stay. `met` of `of` sets got there.
        case hold(met: Int, of: Int)
        /// Nothing to judge (no target, or no set logged).
        case notWorked
    }

    /// A timed block: `durations` are the seconds of its completed sets. Without a ramp every planned set has
    /// to reach the target; with a ramp only the top (longest) one does. Half a second of slack: a count-down
    /// logs its target exactly, a hand-typed 0:30 is 30.
    static func holdVerdict(target: Double, planned: Int, ramp: Bool, durations: [Double]) -> Verdict {
        guard target > 0, !durations.isEmpty else { return .notWorked }
        let met = durations.filter { $0 >= target - 0.5 }.count
        if ramp { return met > 0 ? .bump : .hold(met: 0, of: 1) }
        let need = max(1, planned)
        return met >= need ? .bump : .hold(met: min(met, need), of: need)
    }

    /// One completed strength set, its weight already in the target's unit.
    struct LiftedSet: Equatable, Sendable {
        var weight: Double
        var reps: Int?
    }

    /// A strength block. A set gets there at the target weight (or more) for the target reps (when the block
    /// names a number). Without a ramp every planned set has to; with a ramp only one (the top set) does.
    static func weightVerdict(target: Double, targetReps: Int?, planned: Int, ramp: Bool,
                              sets: [LiftedSet]) -> Verdict {
        guard target > 0, !sets.isEmpty else { return .notWorked }
        let met = sets.filter { set in
            guard set.weight >= target - 0.01 else { return false }
            guard let targetReps else { return true }
            return (set.reps ?? 0) >= targetReps
        }.count
        if ramp { return met > 0 ? .bump : .hold(met: 0, of: 1) }
        let need = max(1, planned)
        return met >= need ? .bump : .hold(met: min(met, need), of: need)
    }

    /// The number a block's free-text reps asks for: "8" → 8, "8-12" → 8 (the low end), "max" / "" → nil.
    static func targetReps(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    // MARK: - The next step

    /// How much a hold grows: 5 s under a minute, 10 s under three, 15 s beyond ("30 s → 35, or 40").
    static func holdIncrement(for target: Double) -> Double {
        if target < 60 { return 5 }
        return target < 180 ? 10 : 15
    }

    enum Measure: Equatable, Sendable {
        case hold
        case weight(WeightUnit)
    }

    /// One block whose target was met: what it is now, and what it could be next time.
    struct Suggestion: Equatable, Identifiable, Sendable {
        /// The routine block's id.
        var id: UUID
        var name: String
        var measure: Measure
        var current: Double
        var next: Double
        /// A bigger jump, for holds ("or 0:40").
        var stretch: Double?
        /// "You held 0:30 on all 3 sets."
        var reason: String
        /// The heaviest this exercise has ever been logged, in the same unit ("Best so far: 45 lb").
        var best: Double?

        func format(_ value: Double) -> String {
            switch measure {
            case .hold:             return SetMeasure.formatDuration(value)
            case .weight(let unit): return "\(SetMeasure.formatWeight(value)) \(unit.display)"
            }
        }
    }

    /// One block that was worked without meeting its target: it stays.
    struct Stay: Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        /// "Stay at 0:30: 2 of 3 sets got there."
        var text: String
    }

    struct Review: Equatable, Sendable {
        var bumps: [Suggestion] = []
        var stays: [Stay] = []
        var isEmpty: Bool { bumps.isEmpty && stays.isEmpty }
    }

    /// Read a finished routine session against the routine it was started from.
    ///
    /// Session exercises pair with routine blocks as in `RoutineQuickEdit.blockIndexes`. Only blocks with a
    /// target can be judged: a simple timed block with a hold target, a strength block with a weight.
    /// `step` is the person's ± weight step for a unit; `best` the heaviest logged weight for an exercise in
    /// a unit across history (nil when unknown).
    static func review(exercises: [SessionExercise], blocks: [RoutineExercise], defaultUnit: WeightUnit,
                       step: (WeightUnit) -> Double, best: (String, WeightUnit) -> Double?,
                       name: (RoutineExercise) -> String) -> Review {
        let pairs = RoutineQuickEdit.blockIndexes(for: exercises, in: blocks)
        var out = Review()
        for ex in exercises {
            guard let idx = pairs[ex.id] else { continue }
            let block = blocks[idx]
            let done = ex.sets.filter { $0.completedAt != nil }
            let planned = QuickSessionPager.plannedCount(for: ex) ?? block.sets
            let ramp = block.rampSets == true
            let label = name(block)

            if let target = holdTarget(of: block) {
                let verdict = holdVerdict(target: target, planned: planned, ramp: ramp,
                                          durations: done.compactMap(\.durationSec))
                let shown = SetMeasure.formatDuration(target)
                switch verdict {
                case .bump:
                    let inc = holdIncrement(for: target)
                    let reason = ramp ? "Your top set reached \(shown)."
                        : (planned > 1 ? "You held \(shown) on all \(planned) sets." : "You held \(shown).")
                    out.bumps.append(Suggestion(id: block.id, name: label, measure: .hold, current: target,
                                                   next: target + inc, stretch: target + 2 * inc,
                                                   reason: reason, best: nil))
                case .hold(let met, let need):
                    let why = stayReason(ramp: ramp, met: met, need: need)
                    out.stays.append(Stay(id: block.id, name: label, text: "Stay at \(shown): \(why)."))
                case .notWorked:
                    break
                }
            } else if block.discipline == .strength, let target = block.weight, target > 0 {
                let unit = block.weightUnit ?? defaultUnit
                let lifted = done.compactMap { set -> LiftedSet? in
                    guard let weight = set.actualWeight else { return nil }
                    return LiftedSet(weight: converted(weight, from: set.weightUnit ?? unit, to: unit),
                                     reps: set.actualReps)
                }
                let verdict = weightVerdict(target: target, targetReps: targetReps(block.reps),
                                            planned: planned, ramp: ramp, sets: lifted)
                let shown = "\(SetMeasure.formatWeight(target)) \(unit.display)"
                switch verdict {
                case .bump:
                    let reason = ramp ? "Your top set reached \(shown)."
                        : (planned > 1 ? "You got all \(planned) sets at \(shown)." : "You got \(shown).")
                    let inc = max(0.5, step(unit))
                    out.bumps.append(Suggestion(id: block.id, name: label, measure: .weight(unit),
                                                   current: target, next: target + inc, stretch: nil,
                                                   reason: reason, best: best(block.exerciseId, unit)))
                case .hold(let met, let need):
                    let why = stayReason(ramp: ramp, met: met, need: need)
                    out.stays.append(Stay(id: block.id, name: label, text: "Stay at \(shown): \(why)."))
                case .notWorked:
                    break
                }
            }
        }
        return out
    }

    /// Why a block stays where it is: "2 of 3 sets got there", "the set stopped short of it" (one planned
    /// set), "your top set didn't reach it" (a ramp).
    static func stayReason(ramp: Bool, met: Int, need: Int) -> String {
        if ramp { return "your top set didn't reach it" }
        return need == 1 ? "the set stopped short of it" : "\(met) of \(need) sets got there"
    }

    /// A simple timed block's hold target: its own `targetDurationSec`, else a count-down / max-hang spec's
    /// `workSec`. `nil` for a structured protocol, an open count-up, and every other discipline.
    static func holdTarget(of block: RoutineExercise) -> Double? {
        switch block.discipline {
        case .timed, .dance, .other: break
        case .strength, .climb, .run, .racket: return nil
        }
        let spec = block.timedSpec
        if spec?.mode.isStructured == true { return nil }
        if let target = block.targetDurationSec, target > 0 { return target }
        if let spec, spec.mode == .maxHang || spec.mode == .countDown, spec.workSec > 0 { return Double(spec.workSec) }
        return nil
    }

    /// The routine's blocks with `suggestion`'s block moved to `value` (the next step, or the stretch).
    /// A count-down / max-hang spec's `workSec` moves with the hold so the two never disagree.
    static func applying(_ value: Double, of suggestion: Suggestion, to blocks: [RoutineExercise]) -> [RoutineExercise] {
        blocks.map { block in
            guard block.id == suggestion.id, value > 0 else { return block }
            var out = block
            switch suggestion.measure {
            case .hold:
                out.targetDurationSec = value
                if var spec = out.timedSpec, !spec.mode.isStructured, spec.workSec > 0 {
                    spec.workSec = Int(value.rounded())
                    out.timedSpec = spec
                }
            case .weight(let unit):
                out.weight = value
                out.weightUnit = unit
            }
            return out
        }
    }

    /// The heaviest completed weight logged for `exerciseId` across `sessions`, in `unit`; nil when none.
    static func bestWeight(exerciseId: String, unit: WeightUnit, sessions: [WorkoutSession]) -> Double? {
        var best: Double?
        for session in sessions {
            for ex in session.exercises where ex.exerciseId == exerciseId && ex.kind == .repsWeight {
                for set in ex.sets where set.completedAt != nil {
                    guard let weight = set.actualWeight, weight > 0 else { continue }
                    let value = converted(weight, from: set.weightUnit ?? unit, to: unit)
                    if value > (best ?? 0) { best = value }
                }
            }
        }
        return best.map { ($0 * 100).rounded() / 100 }
    }

    /// `value` in `to`, from `from` (kg ↔ lb through `WorkoutMath`).
    static func converted(_ value: Double, from: WeightUnit, to: WeightUnit) -> Double {
        from == to ? value : WorkoutMath.kgToUnit(WorkoutMath.toKg(value, from), to)
    }
}
