import SwiftUI

/// The **hold timer** itself (prompt 342): a large ring with the time inside it, and Start → Pause / Resume ·
/// Stop & log. A count-down drains the ring and ends the set by itself at zero; an open effort counts up
/// until Stop & log.
///
/// One view for both places it shows: inside `HoldTimerCover` (the full-screen timer the pager's "Start
/// timer" opens, in place of the stopwatch in the half-height log sheet) and inline in routine focus mode
/// (prompt 343). The clock is the shared `StopwatchViewModel` (wall-clock-backed; Pause folds the run into
/// `accumulated`, so Resume neither loses nor double-counts time). Every decision is the pure `HoldTimer`.
///
/// `control` lets the host of an INLINE timer see that a run is on and end it, because there the buttons that
/// leave the drill stay on screen (focus mode's Finish, Normal view and ‹ ›).
struct HoldTimerPanel: View {
    /// Count down from this many seconds; `nil` ⇒ count up until Stop & log.
    let targetSec: TimeInterval?
    let ringSize: CGFloat
    let control: HoldTimerControl?
    /// Called ONCE when the set ends: the seconds to log (`nil` ⇒ nothing worth logging) and whether to say
    /// "Time's up" (the count-down ran out just now, `HoldTimer.speaksCue`).
    let onFinish: (_ seconds: TimeInterval?, _ speakCue: Bool) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenAwake) private var screenAwake
    @State private var vm: StopwatchViewModel
    @State private var finished = false
    /// This instance's keep-awake hold name (prompt 135): per instance, so two timers can't release each other's.
    @State private var awakeID = "holdTimer.\(UUID().uuidString)"

    init(targetSec: TimeInterval?, ringSize: CGFloat = 280, control: HoldTimerControl? = nil,
         onFinish: @escaping (_ seconds: TimeInterval?, _ speakCue: Bool) -> Void) {
        self.targetSec = targetSec
        self.ringSize = ringSize
        self.control = control
        self.onFinish = onFinish
        let mode: StopwatchTiming.Mode = targetSec.map { .countDown(targetSec: $0) } ?? .countUp
        _vm = State(initialValue: StopwatchViewModel(mode: mode))
    }

    private var phase: HoldTimer.Phase {
        HoldTimer.phase(isRunning: vm.isRunning, elapsed: vm.reading.elapsed, finished: finished)
    }

    var body: some View {
        VStack(spacing: 28) {
            dial
            controls
        }
        .frame(maxWidth: .infinity)
        // Back from under a full-screen cover: the run survived, the display refresh did not (the
        // frozen-timer family, #271). A no-op on first appearance.
        .onAppear {
            vm.resumeTicking()
            control?.attach(awakeID, timer: vm) { finish(reachedTarget: false) }
        }
        .onDisappear {
            control?.detach(awakeID)
            vm.endTicking()
            screenAwake?.release(awakeID)
        }
        .onChange(of: vm.isRunning) { _, running in
            screenAwake?.set(awakeID, reason: .timer, active: running)
        }
        // The count-down ran out: the set is over.
        .onChange(of: vm.reading.reachedZero) { _, reached in
            if reached { finish(reachedTarget: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.syncToWallClock() }
        }
    }

    // MARK: - Dial

    private var dial: some View {
        let elapsed = vm.reading.elapsed
        let fraction = HoldTimer.ringFraction(elapsed: elapsed, target: targetSec)
        return ZStack {
            Circle().stroke(SnappetColor.hairline, lineWidth: 14)
            Circle()
                .trim(from: 0, to: CGFloat(fraction))
                .stroke(SnappetColor.brand, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // A quiet linear tick; under Reduce Motion it snaps (the rest timer's rule).
                .animation(reduceMotion ? nil : .linear(duration: 0.2), value: fraction)
            VStack(spacing: 6) {
                Text(SetMeasure.formatDuration(HoldTimer.displaySeconds(elapsed: elapsed, target: targetSec)))
                    .font(.system(size: ringSize * 0.26, weight: .light).monospacedDigit())
                    .foregroundStyle(SnappetColor.ink)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("holdTimer.time")
                Text(caption)
                    .snappetLabel()
                    .accessibilityIdentifier("holdTimer.caption")
            }
        }
        .frame(width: ringSize, height: ringSize)
    }

    /// The small line under the digits: what the number means right now.
    private var caption: String {
        switch phase {
        case .ready:
            return targetSec.map { "Hold for \(SetMeasure.formatDuration($0))" } ?? "Counts up until you stop"
        case .running:
            return targetSec.map { "of \(SetMeasure.formatDuration($0))" } ?? "Elapsed"
        case .paused:
            return "Paused"
        case .finished:
            return "Done"
        }
    }

    // MARK: - Controls

    @ViewBuilder private var controls: some View {
        switch phase {
        case .ready:
            Button {
                vm.start()
                Haptics.tap()
            } label: {
                Label("Start", systemImage: "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(SnappetColor.onBrand)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(SnappetColor.brand, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("holdTimer.start")
        case .running, .paused:
            VStack(spacing: 12) {
                Button {
                    togglePause()
                } label: {
                    Label(vm.isRunning ? "Pause" : "Resume", systemImage: vm.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(SnappetColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(Capsule().strokeBorder(SnappetColor.hairline))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("holdTimer.pause")
                Button {
                    finish(reachedTarget: false)
                } label: {
                    // A red outline like every timer's Stop (prompt 226).
                    Text("Stop & log")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(SnappetColor.perfHard)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .overlay(Capsule().strokeBorder(SnappetColor.perfHard.opacity(0.6), lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("holdTimer.stop")
            }
        case .finished:
            Label("Logged", systemImage: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(SnappetColor.perfFresh)
                .frame(maxWidth: .infinity, minHeight: 56)
                .accessibilityIdentifier("holdTimer.done")
        }
    }

    /// Pause freezes the run into the stopwatch's banked time; Resume starts a new segment on top of it.
    private func togglePause() {
        if vm.isRunning {
            vm.stop()
        } else {
            vm.start()
        }
        Haptics.tap()
    }

    /// End the set: stop the clock and hand the host what to log (once per logged set).
    private func finish(reachedTarget: Bool) {
        guard !finished else { return }
        let elapsed = vm.stop()
        let seconds = HoldTimer.loggedSeconds(elapsed: elapsed, target: targetSec, reachedTarget: reachedTarget)
        if seconds == nil {
            // Start then Stop at once: nothing to log, so the timer goes back to Start (an inline timer in
            // focus mode stays on screen; the cover closes itself).
            vm.reset()
        } else {
            finished = true
        }
        onFinish(seconds, HoldTimer.speaksCue(reachedTarget: reachedTarget, elapsed: elapsed, target: targetSec))
    }
}

/// The host's handle on an inline `HoldTimerPanel` (focus mode): how long the run on screen has gone, and a
/// way to end it as Stop & log would. Without it, leaving the drill would throw the run away.
@MainActor
final class HoldTimerControl {
    private var id: String?
    private var timer: StopwatchViewModel?
    private var end: (() -> Void)?

    /// Seconds on the clock of a run that is on or paused; `nil` when there is nothing to lose.
    var runSeconds: TimeInterval? {
        guard let timer, timer.isRunning || timer.accumulated > 0 else { return nil }
        let started = timer.startedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        let elapsed = timer.accumulated + max(0, started)
        return HoldTimer.loggedSeconds(elapsed: elapsed, target: nil, reachedTarget: false)
    }

    /// A run is on or paused, however short. `runSeconds` is `nil` in a run's first half second (nothing worth
    /// logging yet), so "is the timer in use" is asked here.
    var hasRun: Bool {
        guard let timer else { return false }
        return timer.isRunning || timer.accumulated > 0
    }

    /// Stop & log the run, if there is one.
    func stopAndLog() {
        guard runSeconds != nil else { return }
        end?()
    }

    fileprivate func attach(_ id: String, timer: StopwatchViewModel, end: @escaping () -> Void) {
        self.id = id
        self.timer = timer
        self.end = end
    }

    /// A new panel can appear before the old one goes, so only the attached panel detaches.
    fileprivate func detach(_ id: String) {
        guard self.id == id else { return }
        self.id = nil
        timer = nil
        end = nil
    }
}

/// The **full-screen timer** for a simple timed set (prompt 342): the drill's name, which set this is, the
/// big ring, and what comes next. Opened by the pager's "Start timer"; the half-height log sheet stays as
/// "Add set" for typing a time by hand.
///
/// The count-down running out — or Stop & log — logs the set through the player's one `appendLog` funnel and
/// closes the cover. "Close" leaves without logging anything.
struct HoldTimerCover: View {
    let exerciseName: String
    /// "Set 2 of 3".
    let setLabel: String
    let targetSec: TimeInterval?
    /// "Next up: Forehand bounce" — what the voice will say when this set ends; `nil` hides the line.
    let nextUp: String?
    /// Logs the set: the seconds held, and whether to say "Time's up".
    let onLog: (_ seconds: TimeInterval, _ speakCue: Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            SnappetColor.paper.ignoresSafeArea()
            VStack(spacing: 22) {
                topRow
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    Text(exerciseName)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(SnappetColor.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .accessibilityIdentifier("holdTimer.name")
                    Text(setLabel).snappetLabel()
                }
                HoldTimerPanel(targetSec: targetSec) { seconds, speakCue in
                    if let seconds { onLog(seconds, speakCue) }
                    dismiss()
                }
                if let nextUp {
                    Label(nextUp, systemImage: "arrow.forward")
                        .font(.caption)
                        .foregroundStyle(SnappetColor.textSecondary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(SnappetColor.hairline))
                        .accessibilityIdentifier("holdTimer.next")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .preferredColorScheme(.dark)
    }

    private var topRow: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Label("Close", systemImage: "chevron.down")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(SnappetColor.ink)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(Capsule().strokeBorder(SnappetColor.hairline))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("holdTimer.close")
            Spacer()
            Text("Timer").font(.subheadline.weight(.semibold)).foregroundStyle(SnappetColor.textSecondary)
        }
    }
}
