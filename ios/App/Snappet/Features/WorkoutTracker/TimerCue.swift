import Foundation

/// The words spoken when a timer ends (prompt 342): "Time's up. Next up, Forehand bounce." — a voice line,
/// not a beep, so a drill with both hands busy still says what comes next.
///
/// Pure (Foundation only): what comes next is read from the session after the set has been logged, and the
/// line is plain text. `SpokenCueService` only speaks it. Unit-tested in `TimerCueTests`.
enum TimerCue {
    /// `@AppStorage` key for Workout Settings → "Speak when a timer ends". Unset ⇒ on.
    static let enabledKey = "workout.spokenTimerCues"

    /// What follows the set that just ended.
    enum NextUp: Equatable, Sendable {
        /// More sets of the same drill are planned: the next one's number.
        case sameDrill(set: Int, of: Int)
        /// This drill's plan is met; another drill is still unfinished.
        case drill(name: String)
        /// Every planned set of every drill is done.
        case finished
        /// The drill has no planned count, so nothing can be said about what is next.
        case open
    }

    /// What is next, read AFTER the set has been logged on `exerciseID`.
    static func nextUp(afterLogOn exerciseID: UUID, in exercises: [SessionExercise],
                       name: (SessionExercise) -> String) -> NextUp {
        guard let ex = exercises.first(where: { $0.id == exerciseID }),
              let planned = QuickSessionPager.plannedCount(for: ex), planned > 0 else { return .open }
        let done = ex.completedSetCount
        if done < planned { return .sameDrill(set: done + 1, of: planned) }
        if let nextID = QuickSessionPager.nextIncomplete(after: exerciseID, in: exercises),
           let next = exercises.first(where: { $0.id == nextID }) {
            return .drill(name: name(next))
        }
        return .finished
    }

    /// The line for a count-down that ran out.
    static func timeUpLine(_ next: NextUp) -> String {
        switch next {
        case .sameDrill(let set, let of): return "Time's up. Next up, set \(set) of \(of)."
        case .drill(let name):            return "Time's up. Next up, \(spoken(name))."
        case .finished:                   return "Time's up. That was the last one."
        case .open:                       return "Time's up."
        }
    }

    /// The line for a rest that ran out in focus mode (prompt 343): what to start now.
    static func restOverLine(drillName: String, set: Int?, of planned: Int?) -> String {
        let name = spoken(drillName)
        if let set, let planned, planned > 1 { return "Rest over. \(name), set \(set) of \(planned)." }
        return "Rest over. \(name)."
    }

    /// The same information as text under the timer ("Next up: Forehand bounce"); `nil` when nothing is known.
    static func caption(_ next: NextUp) -> String? {
        switch next {
        case .sameDrill(let set, let of): return "Next up: set \(set) of \(of)"
        case .drill(let name):            return "Next up: \(name)"
        case .finished:                   return "Last one"
        case .open:                       return nil
        }
    }

    /// A name as it should be said: trimmed, and never empty (a nameless drill is "the next drill").
    static func spoken(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "the next drill" : trimmed
    }
}
