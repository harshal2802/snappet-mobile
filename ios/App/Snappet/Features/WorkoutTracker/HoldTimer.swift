import Foundation

/// Pure rules for the **full-screen hold timer** (prompt 342) — the timer a simple timed set (a plank, a
/// ball-bounce drill, a free hold, a dance / other effort) runs on, in place of the stopwatch inside the
/// half-height `LogSetSheet`. No SwiftUI / SwiftData: unit-tested in `HoldTimerTests` without a simulator.
///
/// The clock itself stays `StopwatchViewModel` + `StopwatchTiming` (wall-clock-backed, pause = freeze into
/// `accumulated`); this type only answers the questions the view would otherwise decide inline.
enum HoldTimer {

    /// Which control set the timer shows.
    enum Phase: Equatable, Sendable {
        /// Nothing run yet: one big Start.
        case ready
        /// Counting: Pause · Stop & log.
        case running
        /// Frozen with time banked: Resume · Stop & log.
        case paused
        /// The set ended (the count-down ran out, or Stop & log): no controls, the host closes or moves on.
        case finished
    }

    static func phase(isRunning: Bool, elapsed: TimeInterval, finished: Bool) -> Phase {
        if finished { return .finished }
        if isRunning { return .running }
        return elapsed > 0 ? .paused : .ready
    }

    /// Whether the exercise's sets are timed on the hold timer: a timed / dance / other effort that is not a
    /// structured protocol (repeaters / tabata / EMOM keep the interval runner).
    static func usesHoldTimer(_ ex: SessionExercise) -> Bool {
        switch ex.discipline {
        case .timed, .dance, .other: return ex.timedSpec?.mode.isStructured != true
        case .strength, .climb, .run, .racket: return false
        }
    }

    /// The seconds a set of `ex` counts DOWN from, or `nil` for an open count-up.
    ///
    /// A routine block's own hold target (`targetDurationSec`, typed in the routine editor) wins; else a
    /// count-down / max-hang spec's `workSec`. With `rampSets` on (prompt 344) the sets before the last count
    /// down from a share of it: `setIndex` is the 0-based set about to be timed (`nil` ⇒ the full target).
    static func targetSeconds(for ex: SessionExercise, setIndex: Int? = nil) -> TimeInterval? {
        guard let top = topTargetSeconds(for: ex) else { return nil }
        guard ex.rampSets == true, let setIndex,
              let planned = QuickSessionPager.plannedCount(for: ex), planned > 1 else { return top }
        return SetProgression.rampedSeconds(top: top, index: setIndex, sets: planned)
    }

    /// "Warm-up · 0:15 of 0:30" for the set about to be timed on a ramped block; `nil` without a ramp.
    static func rampHint(for ex: SessionExercise, setIndex: Int) -> String? {
        guard ex.rampSets == true, let top = topTargetSeconds(for: ex),
              let planned = QuickSessionPager.plannedCount(for: ex), planned > 1 else { return nil }
        let now = SetProgression.rampedSeconds(top: top, index: setIndex, sets: planned)
        return SetProgression.rampHint(index: setIndex, sets: planned,
                                       value: SetMeasure.formatDuration(now), top: SetMeasure.formatDuration(top))
    }

    /// The block's full hold target, before any ramp.
    static func topTargetSeconds(for ex: SessionExercise) -> TimeInterval? {
        if ex.timedSpec?.mode.isStructured == true { return nil }
        if let target = ex.targetDurationSec, target > 0 { return target }
        if let spec = ex.timedSpec, spec.mode == .maxHang || spec.mode == .countDown, spec.workSec > 0 {
            return TimeInterval(spec.workSec)
        }
        return nil
    }

    /// What the set logs when it ends. A count-down that ran out logs exactly its target (the ticker notices
    /// zero up to 200 ms late; the set is the target, not 30.2 s). Stop & log before that logs the time held.
    /// Under half a second is nothing: Start then Stop by mistake leaves no "0:00" row.
    static func loggedSeconds(elapsed: TimeInterval, target: TimeInterval?, reachedTarget: Bool) -> TimeInterval? {
        if reachedTarget, let target, target > 0 { return target }
        return elapsed >= 0.5 ? elapsed : nil
    }

    /// Whether the voice still says "Time's up" for a count-down that ran out. The app only notices zero while
    /// it is on screen, so after a locked phone the moment can be minutes old: past a few seconds it stays quiet.
    static func speaksCue(reachedTarget: Bool, elapsed: TimeInterval, target: TimeInterval?) -> Bool {
        guard reachedTarget, let target else { return false }
        return elapsed - target <= cueGraceSec
    }

    static let cueGraceSec: TimeInterval = 3

    /// The ring's filled share, 0…1. A count-down drains from full to empty; a count-up sweeps once a minute.
    static func ringFraction(elapsed: TimeInterval, target: TimeInterval?) -> Double {
        if let target, target > 0 {
            return max(0, min(1, (target - elapsed) / target))
        }
        guard elapsed > 0 else { return 0 }
        let inMinute = elapsed.truncatingRemainder(dividingBy: 60)
        return max(0, min(1, inMinute / 60))
    }

    /// The seconds the big digits show: time left for a count-down, time run for a count-up.
    static func displaySeconds(elapsed: TimeInterval, target: TimeInterval?) -> TimeInterval {
        if let target, target > 0 { return max(0, target - elapsed) }
        return max(0, elapsed)
    }
}
