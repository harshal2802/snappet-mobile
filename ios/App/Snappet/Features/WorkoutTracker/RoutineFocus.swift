import Foundation

/// Pure rules for **routine focus mode** (prompt 343): while a routine plays, one drill fills the screen —
/// its name, its timer or log card, what comes after — with the pager's rail of exercise tabs, its dock, the
/// media shelf and the ledger out of the way. "Normal view" brings the pager back to adjust things.
///
/// Focus mode is another shell over the same session and the same log funnel, so these rules only decide
/// which drill is in focus and when focus moves on. No SwiftUI / SwiftData: `RoutineFocusTests`.
enum RoutineFocus {
    /// `@AppStorage` key for Workout Settings → "Open routines in focus mode". Unset ⇒ on.
    static let autoKey = "workout.routineFocus.auto"
    /// A UI-test launch starts with the preference OFF (the pager tests must land on the pager); the focus
    /// tests opt in with this launch argument (`SnappetApp.init`).
    static let uiTestArgument = "-uiTestRoutineFocus"

    /// Whether the player opens in focus mode: a session started from a routine, with something to play,
    /// and the preference on. A Quick Session opens on the pager (it starts empty; there is nothing to focus).
    static func opensInFocus(routineID: UUID?, exerciseCount: Int, preference: Bool) -> Bool {
        preference && routineID != nil && exerciseCount > 0
    }

    /// The drill in focus for the pager's current page: that page's exercise, else the first unfinished one,
    /// else the last. `nil` only for an empty session.
    static func currentID(page: QuickSessionPager.Page, exercises: [SessionExercise]) -> UUID? {
        if case .exercise(let id) = page, exercises.contains(where: { $0.id == id }) { return id }
        return (exercises.first(where: QuickSessionPager.isUnfinished) ?? exercises.last)?.id
    }

    /// Where a drill sits in the routine, for "Drill 2 of 5", the progress bar and the ‹ › buttons.
    struct Position: Equatable, Sendable {
        /// 1-based.
        var index: Int
        var count: Int
        /// Drills with nothing left to do.
        var doneCount: Int
        var previousID: UUID?
        var nextID: UUID?
    }

    static func position(of id: UUID, in exercises: [SessionExercise]) -> Position? {
        guard let idx = exercises.firstIndex(where: { $0.id == id }) else { return nil }
        return Position(index: idx + 1, count: exercises.count,
                        doneCount: exercises.filter { !QuickSessionPager.isUnfinished($0) }.count,
                        previousID: idx > 0 ? exercises[idx - 1].id : nil,
                        nextID: idx + 1 < exercises.count ? exercises[idx + 1].id : nil)
    }

    /// Where focus moves by itself: once the drill in focus has met its plan and no rest is running, to the
    /// next unfinished drill. `nil` ⇒ stay (sets left, a rest running, no plan to meet, or nothing left —
    /// the last drill then shows "Plan complete" with Finish).
    static func advanceTarget(from id: UUID, in exercises: [SessionExercise], restRunning: Bool) -> UUID? {
        guard !restRunning, let ex = exercises.first(where: { $0.id == id }),
              QuickSessionPager.planState(for: ex)?.isComplete == true else { return nil }
        return QuickSessionPager.nextIncomplete(after: id, in: exercises)
    }

    /// Whether anything in the session is still to do.
    static func anythingLeft(in exercises: [SessionExercise]) -> Bool {
        exercises.contains(where: QuickSessionPager.isUnfinished)
    }

    /// Whether a logged set starts the block's prescribed rest in focus mode, even with the dock's auto-rest
    /// switch off: a guided routine runs its rests. Never after the routine's last set.
    static func startsRest(focusOn: Bool, prescribedRest: Int, anythingLeft: Bool) -> Bool {
        focusOn && prescribedRest > 0 && anythingLeft
    }

    /// The drill named under the one in focus ("Then: Backhand bounce"): the next unfinished one after it.
    static func thenID(after id: UUID, in exercises: [SessionExercise]) -> UUID? {
        QuickSessionPager.nextIncomplete(after: id, in: exercises)
    }
}
