import Foundation

/// Pure logic for the **order & sets** quick edit (prompt 343): one short list where each block can be moved
/// up or down and its set count changed, without opening the full routine editor block by block.
///
/// Two callers share it: a routine's detail (edits the saved routine) and the live player (edits the running
/// session and, by default, the routine it was started from — "the original routine"). No SwiftUI /
/// SwiftData: `RoutineQuickEditTests`.
enum RoutineQuickEdit {

    /// One block in the list.
    struct Row: Identifiable, Equatable, Sendable {
        /// The `RoutineExercise.id` (routine rows) or `SessionExercise.id` (session rows).
        var id: UUID
        var name: String
        var symbol: String
        var sets: Int
        /// The fewest sets the − button goes to: 1 for a prescribed block, 0 ("open") for a session exercise
        /// that has no plan to fall back on.
        var minSets: Int
        /// `false` where the count is not this list's to change: a structured protocol runs once (its sets are
        /// inside it), and a climb or a match in a session has no planned count.
        var setsEditable: Bool
        /// "set" / "attempt" / "leg" / "run".
        var noun: String

        /// "3 sets" · "1 attempt" · "Open" (no plan) · "Runs once" (a protocol).
        var countLabel: String {
            if !setsEditable && noun == "run" { return "Runs once" }
            if sets <= 0 { return "Open" }
            return "\(sets) \(noun)\(sets == 1 ? "" : "s")"
        }
    }

    static let maxSets = 20

    static func clamped(_ sets: Int, for row: Row) -> Int { min(maxSets, max(row.minSets, sets)) }

    // MARK: - Moving a row

    /// `rows` with the row at `index` moved one place up (`-1`) or down (`+1`); unchanged at an edge.
    static func moved(_ rows: [Row], at index: Int, by step: Int) -> [Row] {
        let target = index + step
        guard rows.indices.contains(index), rows.indices.contains(target) else { return rows }
        var out = rows
        out.swapAt(index, target)
        return out
    }

    // MARK: - A saved routine

    static func rows(for blocks: [RoutineExercise], name: (RoutineExercise) -> String) -> [Row] {
        blocks.map { block in
            let structured = isStructured(block.discipline, block.timedSpec)
            return Row(id: block.id, name: name(block), symbol: block.discipline.symbol,
                       sets: structured ? 1 : max(1, block.sets), minSets: 1, setsEditable: !structured,
                       noun: noun(block.discipline, structured: structured))
        }
    }

    /// The routine's blocks in the rows' order with the rows' set counts. A block missing from `rows` is
    /// kept, after the others, so an edit can never drop one.
    static func apply(_ rows: [Row], to blocks: [RoutineExercise]) -> [RoutineExercise] {
        let byID = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        var out: [RoutineExercise] = []
        for row in rows {
            guard var block = byID[row.id], seen.insert(row.id).inserted else { continue }
            if row.setsEditable { block.sets = max(1, clamped(row.sets, for: row)) }
            out.append(block)
        }
        out.append(contentsOf: blocks.filter { !seen.contains($0.id) })
        return out
    }

    // MARK: - A running session

    static func rows(forSession exercises: [SessionExercise], name: (SessionExercise) -> String) -> [Row] {
        exercises.map { ex in
            let structured = isStructured(ex.discipline, ex.timedSpec)
            let plannable = QuickSessionPager.planState(for: ex) != nil && !structured
            return Row(id: ex.id, name: name(ex), symbol: ex.discipline.symbol,
                       sets: structured ? 1 : (QuickSessionPager.plannedCount(for: ex) ?? 0),
                       minSets: ex.targetSets > 0 ? 1 : 0, setsEditable: plannable,
                       noun: noun(ex.discipline, structured: structured))
        }
    }

    /// The session's exercises in the rows' order. A changed count is written as the session's own plan
    /// (`plannedSets`, which wins over the routine's `targetSets`); an unchanged one is left alone. An
    /// exercise missing from `rows` is kept, after the others.
    static func apply(_ rows: [Row], toSession exercises: [SessionExercise]) -> [SessionExercise] {
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        var out: [SessionExercise] = []
        for row in rows {
            guard var ex = byID[row.id], seen.insert(row.id).inserted else { continue }
            let sets = clamped(row.sets, for: row)
            if row.setsEditable, sets != (QuickSessionPager.plannedCount(for: ex) ?? 0) {
                ex.plannedSets = sets > 0 ? sets : nil
            }
            out.append(ex)
        }
        out.append(contentsOf: exercises.filter { !seen.contains($0.id) })
        return out
    }

    // MARK: - The routine a session came from

    /// Which routine block each session exercise was started from: the same exercise and name, taken in
    /// order (two "Plank" blocks pair with the two "Plank" exercises, first with first). An exercise added
    /// during the session pairs with nothing.
    static func blockIndexes(for exercises: [SessionExercise], in blocks: [RoutineExercise]) -> [UUID: Int] {
        var used = Set<Int>()
        var out: [UUID: Int] = [:]
        for ex in exercises {
            guard let idx = blocks.indices.first(where: {
                !used.contains($0) && blocks[$0].exerciseId == ex.exerciseId && blocks[$0].displayName == ex.displayName
            }) else { continue }
            used.insert(idx)
            out[ex.id] = idx
        }
        return out
    }

    /// The saved routine after the same edit made to a session started from it: its paired blocks take the
    /// rows' order and set counts. A block with no exercise in the session (removed there) keeps its place;
    /// an exercise added during the session is not added to the routine.
    static func apply(sessionRows rows: [Row], session exercises: [SessionExercise],
                      toRoutine blocks: [RoutineExercise]) -> [RoutineExercise] {
        let pairs = blockIndexes(for: exercises, in: blocks)
        let planned = Dictionary(exercises.map { ($0.id, QuickSessionPager.plannedCount(for: $0) ?? 0) },
                                 uniquingKeysWith: { first, _ in first })
        var reordered: [RoutineExercise] = []
        for row in rows {
            guard let idx = pairs[row.id] else { continue }
            var block = blocks[idx]
            let structured = isStructured(block.discipline, block.timedSpec)
            // Only a count changed HERE reaches the routine: one more set added earlier today stays today's.
            if row.setsEditable, !structured, row.sets > 0, row.sets != planned[row.id] {
                block.sets = min(maxSets, row.sets)
            }
            reordered.append(block)
        }
        let paired = Set(pairs.values)
        var next = reordered.makeIterator()
        return blocks.indices.map { idx in
            paired.contains(idx) ? (next.next() ?? blocks[idx]) : blocks[idx]
        }
    }

    // MARK: - Shared

    private static func isStructured(_ discipline: WorkoutDiscipline, _ spec: TimedExerciseSpec?) -> Bool {
        discipline == .timed && spec?.mode.isStructured == true
    }

    private static func noun(_ discipline: WorkoutDiscipline, structured: Bool) -> String {
        if structured { return "run" }
        switch discipline {
        case .climb: return "attempt"
        case .run:   return "leg"
        case .strength, .timed, .dance, .other, .racket: return "set"
        }
    }
}
