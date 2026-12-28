import SwiftUI

/// The reusable **"Record a clip"** control for the timed-effort FOCUS covers (`TimedSetCover` and
/// `TimedAttemptCover`). A glass button that opens the in-app camera (`SnappetCameraView`, prompt 190), saves each
/// finished recording / photo into the user's Photos library (`MediaLibraryService.saveRecording` / `savePhoto`)
/// as it lands — the camera stays open for several — and appends a
/// `RecordedClip` to `recordedClips` — which the host cover hands up to the session at commit, so the clip
/// attaches to the very set / attempt being logged. An in-place "N clips will attach" confirmation gives
/// the user certainty before they STOP & LOG.
///
/// Presenting the recorder over the (wall-clock-backed) cover keeps the effort timer running, so finishing
/// a recording drops the user **back on the same live set** — the whole point of the affordance.
///
/// **Device-only:** the Simulator has no camera (`CameraController.isAvailable == false`; UI tests use the
/// `-uiTestFakeCamera` stand-in), so the button is
/// always shown (the affordance stays reachable + testable) but a tap there surfaces a transient
/// "Camera isn't available" caption instead of presenting. The record → save → attach path can only be
/// exercised on hardware.
struct RecordClipButton: View {
    /// The clips recorded so far — owned by the host cover (a `@State`), so they survive this button's own
    /// appearance/disappearance and are read at commit time.
    @Binding var recordedClips: [RecordedClip]
    /// Surfaces the in-flight Photos-save to the host cover so it can hold STOP/commit until the clip has
    /// landed in `recordedClips`. The save is async (it needs the saved asset id back), so without this a
    /// record → immediate-STOP would read `recordedClips` *before* the append and silently drop the clip from
    /// the set being logged. Host-owned (a `@State`) and reset in a `defer` even on save failure (no deadlock).
    @Binding var savingClip: Bool
    /// a11y-id namespace + caption noun for the two covers: `("timedSet", "set")` / `("timedAttempt", "attempt")`.
    let idPrefix: String
    let attachNoun: String
    /// The button's label — "Record a clip", or (an exercise page, prompt 195) "Record a set" / "Record an attempt".
    var title: String = "Record a clip"
    /// What the camera is filming for (prompt 191) — its tag chip, stop-and-log label, stop-when-a-set-is-logged.
    var context: CameraContext?
    /// The host's "log it now" (STOP & LOG a timed set / STOP an attempt), run once the camera has closed and the
    /// clip has been saved — so the clip is in `recordedClips` when the host commits.
    var logAction: (() -> Void)?
    /// Asked on each tap, before the camera opens: a line to show instead of opening it (focus mode, while its
    /// inline timer runs: prompt 348). `nil` from the closure, or no closure ⇒ open the camera.
    var blockedNotice: (() -> String?)?
    /// A timed drill (prompt 350): the camera timed the set, and this logs what its timer read, in place of
    /// `logAction` (which logs the clip's length).
    var timedLogAction: ((RecordedSetTimer.Result) -> Void)?
    /// Told when the camera opens, and again when it has closed AND its clip and log have landed. Focus mode
    /// stays on the drill in between: this view holds the pending log, so it must not go away before then.
    var onBusyChange: ((Bool) -> Void)?

    @State private var showingRecorder = false
    /// What the camera's set timer read when the set ended; logged once the clip has landed.
    @State private var pendingTimed: RecordedSetTimer.Result?
    @State private var noticeText: String?
    /// Tag captures to this set / attempt (the camera's chip → "Don't tag" saves to Photos only).
    @State private var tagClips = true
    @State private var pendingLog = false

    /// Stateless Photos writer (same `Sendable` service the clip-delete path uses).
    private let mediaLibrary = MediaLibraryService()

    /// Explicit init so the memberwise initializer isn't lowered to `private` by the `private` stored
    /// members (the codebase pattern for views with `@State private var` — `TimedSetCover`, `SetMediaStrip`).
    init(recordedClips: Binding<[RecordedClip]>, savingClip: Binding<Bool>, idPrefix: String, attachNoun: String,
         title: String = "Record a clip", context: CameraContext? = nil, logAction: (() -> Void)? = nil,
         blockedNotice: (() -> String?)? = nil,
         timedLogAction: ((RecordedSetTimer.Result) -> Void)? = nil,
         onBusyChange: ((Bool) -> Void)? = nil) {
        self.title = title
        self.onBusyChange = onBusyChange
        self.blockedNotice = blockedNotice
        self.timedLogAction = timedLogAction
        self._recordedClips = recordedClips
        self._savingClip = savingClip
        self.idPrefix = idPrefix
        self.attachNoun = attachNoun
        self.context = context
        self.logAction = logAction
    }

    var body: some View {
        VStack(spacing: 8) {
            if !recordedClips.isEmpty {
                Label("^[\(recordedClips.count) clip](inflect: true) will attach to this \(attachNoun)",
                      systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(SnappetColor.perfFresh)
                    .accessibilityIdentifier("\(idPrefix).clipCount")
            }
            if let noticeText {
                Text(noticeText)
                    .font(.caption)
                    .foregroundStyle(SnappetColor.perfModerate)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("\(idPrefix).recordNotice")
            }
            Button { present() } label: {
                Label(savingClip ? "Saving clip…" : title,
                      systemImage: savingClip ? "arrow.down.circle" : "video.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(SnappetColor.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    // An outline capsule like the pager's other secondary actions (prompt 223 — was material).
                    .overlay(Capsule().strokeBorder(SnappetColor.hairline, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(savingClip)
            .accessibilityIdentifier("\(idPrefix).record")
        }
        .fullScreenCover(isPresented: $showingRecorder, onDismiss: runPendingLog) {
            SnappetCameraView(onVideo: { url, start in handleRecorded(url, startedAt: start) },
                              onPhoto: { data, at in handlePhoto(data, takenAt: at) },
                              onClose: { showingRecorder = false },
                              context: context, tagging: $tagClips,
                              onStopAndLog: logAction == nil ? nil : {
                                  pendingLog = true
                                  showingRecorder = false
                              },
                              onTimedSet: timedLogAction == nil ? nil : { pendingTimed = $0 })
        }
        .onChange(of: savingClip) { _, saving in if !saving { runPendingLog() } }
        // Not from `onDisappear`: a full-screen cover can send its presenter one (seen on a device with others, not
        // with this one), and "free" while the camera is open would move focus mode on. The host forgets the
        // button when its drill leaves the screen.
        .onChange(of: busy) { _, busy in onBusyChange?(busy) }
    }

    /// The camera is open, or it has closed and its clip or its log has not landed yet.
    private var busy: Bool { showingRecorder || pendingLog || savingClip }

    /// Authorize then present the camera — or surface a notice when there's no camera (the Simulator) or
    /// access is declined, so the affordance never silently does nothing or crashes.
    ///
    /// Camera access is asked for before presenting, so the camera never opens onto a black, unauthorized session.
    private func present() {
        noticeText = nil
        if let blocked = blockedNotice?() {
            noticeText = blocked
            return
        }
        guard CameraController.isAvailable else {
            noticeText = "Camera isn't available on this device."
            return
        }
        Task {
            guard await CameraController.requestAccess() else {
                noticeText = "Allow camera access in Settings to record a clip."
                return
            }
            tagClips = true
            pendingTimed = nil
            showingRecorder = true
        }
    }

    /// Save the finished recording to Photos (preserving it immediately) and queue it for attachment. A
    /// failed save (e.g. Photos add-only denied) leaves a recoverable notice rather than losing it silently.
    private func handleRecorded(_ url: URL, startedAt: Date) {
        savingClip = true
        Task {
            defer { savingClip = false }
            do {
                let clip = try await mediaLibrary.saveRecording(at: url, capturedAt: startedAt)
                // Photos has its own copy now: the temp recording goes (prompt 332: these were most of
                // the leftover gigabytes in tmp/). After a FAILED save the file is the only copy, so it
                // is kept; the launch sweep removes it once it is a day old.
                try? FileManager.default.removeItem(at: url)
                if tagClips { recordedClips.append(clip) }
                noticeText = tagClips ? nil : "Saved to Photos — not tagged."
                Haptics.tap()
            } catch {
                noticeText = "Couldn't save the clip — allow Photos access in Settings to keep recordings."
            }
        }
    }

    /// The camera's "Stop & log" — once it's closed and nothing is still saving, so the host commits with the clip.
    private func runPendingLog() {
        guard pendingLog, !showingRecorder, !savingClip else { return }
        pendingLog = false
        if let timed = pendingTimed, let timedLogAction {
            pendingTimed = nil
            timedLogAction(timed)
        } else {
            logAction?()
        }
    }

    /// A still from the camera — saved and queued like a clip (it attaches to the set as a photo).
    private func handlePhoto(_ data: Data, takenAt: Date) {
        guard !data.isEmpty else { return }   // the UI-test fake camera captures nothing
        savingClip = true
        Task {
            defer { savingClip = false }
            do {
                let photo = try await mediaLibrary.savePhoto(data, takenAt: takenAt)
                if tagClips { recordedClips.append(photo) }
                noticeText = tagClips ? nil : "Saved to Photos — not tagged."
            } catch {
                noticeText = "Couldn't save the photo — allow Photos access in Settings."
            }
        }
    }
}
