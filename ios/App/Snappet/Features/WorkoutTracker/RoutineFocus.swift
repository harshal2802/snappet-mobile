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
    static func advanceTarget(from id: UUID, in exercises: [SessionExercise], restRunning: Bool,
                              recordBusy: Bool = false) -> UUID? {
        // Not under an open camera: the record button, and the set it is about to log, belong to this drill.
        guard !restRunning, !recordBusy, let ex = exercises.first(where: { $0.id == id }),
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

    // MARK: - Recording in focus mode (prompt 348)

    /// Whether the drill in focus gets the "Record a set" button under its hero. A racket match or drill does
    /// not: its hero carries its own camera controls, as on the pager.
    static func showsRecord(for ex: SessionExercise) -> Bool {
        ex.discipline != .racket
    }

    /// Why the camera may not open right now, as the line shown over the button; `nil` ⇒ open it.
    ///
    /// The camera's "Stop & log" logs a set as long as the clip. With a run already on the inline timer that
    /// would be two sets for one effort (the timer logs its own at zero, and says so over the recording), so
    /// the run is ended first, by the person.
    static func recordBlockedNotice(timerHasRun: Bool) -> String? {
        timerHasRun ? "The timer is running. Stop it first: a recording times the set by itself." : nil
    }

    /// Whether a rest that has run out in focus mode is ended now. Not while a recording is open or its set is
    /// still being logged (`recordBusy`): ending the rest speaks "Rest over", which would take the sound from
    /// the recording, and can move focus, which would take the camera's screen away under it. It is ended
    /// when the recording is done.
    static func endsRestNow(focusOn: Bool, restRunning: Bool, reachedZero: Bool, recordBusy: Bool) -> Bool {
        focusOn && restRunning && reachedZero && !recordBusy
    }
}

/// The size of the rest count-down's ring (prompt 347). On the pager it is a small ring among the page's
/// other parts; in focus mode the ring is the screen, so it is drawn as large as the hold timer's and a rest
/// starting or ending does not make the ring jump in size.
enum RestRing {
    static let pagerSize: CGFloat = 150
    /// The inline hold timer's diameter in focus mode, and so the rest ring's there.
    static let focusSize: CGFloat = 260

    static func size(focusOn: Bool) -> CGFloat { focusOn ? focusSize : pagerSize }

    /// 8 pt at the pager's size, growing with the ring to the hold timer's 14 pt at the focus size.
    static func stroke(forSize size: CGFloat) -> CGFloat {
        (8 * size / pagerSize).rounded()
    }

    /// 38 pt at the pager's size; a larger ring uses the hold timer's proportion of its diameter.
    static func digitSize(forSize size: CGFloat) -> CGFloat {
        size <= pagerSize ? 38 : size * 0.26
    }
}
