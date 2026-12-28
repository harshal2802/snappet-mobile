import Foundation

/// **Record while timing** (prompt 350): on a timed drill, "Record a set" times the set on the camera. The
/// count-down (or count-up) starts when the recording starts and shows over the preview; at zero the
/// recording stops by itself and ONE set is logged with the clip (a camera left running past zero logs the
/// whole time recorded). The voice speaks after the recording has
/// ended, so it is not in the video.
///
/// Pure (Foundation only): which drills get it, what the camera shows, when the recording stops, and what
/// the set logs. `SnappetCameraView` draws it and `FreeformPlayerView` logs the result. Unit-tested in
/// `RecordedSetTimerTests`.
enum RecordedSetTimer {
    /// `@AppStorage` key for Workout Settings → "Record a set times it". Unset ⇒ on. Off ⇒ Record makes a plain
    /// clip and the clip's length is the set's time, as before prompt 350.
    static let enabledKey = "workout.recordTimesSet"

    /// What the camera times. Carried in `CameraContext.setTimer`.
    struct Plan: Equatable, Sendable {
        /// Count down from this many seconds; `nil` ⇒ count up until the person stops.
        var targetSec: TimeInterval?

        var countsDown: Bool { (targetSec ?? 0) > 0 }
    }

    /// How a timed recording ended: what the host logs and whether "Time's up" is still worth saying.
    struct Result: Equatable, Sendable {
        let seconds: TimeInterval
        let speakCue: Bool
    }

    /// The plan for the set about to be filmed, or `nil` when Record stays a plain clip: the switch is off, or
    /// the drill is not one the hold timer times (a lift, a climb, a run, a racket drill, a structured timer).
    /// A ramped block gives each set its own target, as the inline timer does.
    static func plan(for ex: SessionExercise, enabled: Bool) -> Plan? {
        guard enabled, HoldTimer.usesHoldTimer(ex) else { return nil }
        return Plan(targetSec: HoldTimer.targetSeconds(for: ex, setIndex: ex.completedSetCount))
    }

    /// Whether the count-down has run out.
    static func reachedZero(elapsed: TimeInterval, plan: Plan) -> Bool {
        guard plan.countsDown, let target = plan.targetSec else { return false }
        return elapsed >= target
    }

    /// The big digits over the preview. Before the recording: the target ("0:20") or "0:00" for a count-up.
    /// While recording: the time left, or the time run. Past zero with the camera still going (`stopsAtZero`
    /// off) they show the time run, because that is what stopping will log.
    static func digits(elapsed: TimeInterval?, plan: Plan, stopsAtZero: Bool) -> String {
        if let elapsed, !stopsAtZero, reachedZero(elapsed: elapsed, plan: plan) {
            return SetMeasure.formatDuration(elapsed)
        }
        return SetMeasure.formatDuration(HoldTimer.displaySeconds(elapsed: elapsed ?? 0, target: plan.targetSec))
    }

    /// The line under the digits.
    static func caption(elapsed: TimeInterval?, plan: Plan, stopsAtZero: Bool) -> String {
        guard let elapsed else {
            return plan.countsDown ? "Starts when you record" : "Counts up when you record"
        }
        guard plan.countsDown, let target = plan.targetSec else { return "Stop to log the set" }
        if elapsed >= target {
            return stopsAtZero ? "Time's up" : "Past \(SetMeasure.formatDuration(target)). Stop to log the set"
        }
        return "of \(SetMeasure.formatDuration(target))"
    }

    /// Whether the recording ends by itself at zero: a count-down, with the camera's "Stop recording when the
    /// timer ends" on. A count-up has no zero.
    static func stopsRecordingAtZero(plan: Plan, setting: Bool) -> Bool {
        plan.countsDown && setting
    }

    /// Whether "Stop & log" can log something now. A plain clip always could; a timed set needs a recording, or a
    /// clip that ended by itself (a phone call) and still waits: that one logs the clip's length.
    static func canLog(plan: Plan?, isRecording: Bool, clipWaiting: Bool) -> Bool {
        plan == nil || isRecording || clipWaiting
    }

    /// A recording that ends within this long after zero ended AT zero: the camera's own stop, or a tap as the
    /// count-down ran out. The set is then exactly the target, not "0:20.3".
    static let atZeroSlackSec: TimeInterval = 1

    /// What the set logs when the recording ends after `elapsed` seconds; `nil` ⇒ nothing worth logging (under
    /// half a second). A count-down that ended at zero logs exactly its target. A camera that went on recording
    /// past zero logs the whole time recorded, so the set and its clip are the same length (the owner,
    /// 2026-12-28: a 20 s video on a set that said 15 s read as wrong). "Time's up" is said only for a set that
    /// ended at zero: one stopped by hand, even two seconds past it, is logged at its own length and gets no
    /// voice (review, 2026-12-28).
    static func result(elapsed: TimeInterval, plan: Plan) -> Result? {
        let reached = reachedZero(elapsed: elapsed, plan: plan)
        let endedAtZero = reached && elapsed - (plan.targetSec ?? 0) <= atZeroSlackSec
        guard let seconds = HoldTimer.loggedSeconds(elapsed: elapsed, target: plan.targetSec,
                                                    reachedTarget: endedAtZero) else { return nil }
        return Result(seconds: seconds, speakCue: endedAtZero)
    }
}
