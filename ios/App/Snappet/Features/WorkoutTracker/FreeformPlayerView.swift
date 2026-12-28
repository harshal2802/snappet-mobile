import SwiftUI
import SwiftData
import HighlightEngine
import OSLog

/// The **single** session player — for every session, routine and freeform alike. A grow-as-you-go
/// pager: swipe between exercises, add exercises and sets/attempts on the fly, of any `SetKind` (reps &
/// weight, timed, or climb attempts). A saved routine is rendered from the same model with its
/// prescription seeded in — the planned count from `targetSets` (`QuickSessionPager.plannedCount`),
/// reps/weight from `targetReps`/`targetWeight` (`quickAddSeed`), rest from `targetRestSeconds`
/// (`startRest`), climb grade from the entity-level `climbGradeLabel` — so a routine plays like Quick
/// Session and stays expandable. (dynamic-sessions D3/D5; canvas rework in issue #158; the guided
/// set-by-set `WorkoutPlayerView` was retired in the routine-in-pager convergence.)
///
/// **Canvas + command bar (issue #158 §A):** the empty state offers three discoverable type cards
/// (Lifting / Climbing / Timed); an always-present `Menu` (`freeform.addExercise`) adds more once
/// underway; the title is inline-editable; and a persistent bottom command bar
/// (`safeAreaInset(edge: .bottom)`) carries the wall-clock timer, a compact live-HR chip, and the
/// always-available Finish — replacing the redundant toolbar "End" so there's one consistent exit.
struct FreeformPlayerView: View {
    @Bindable var session: WorkoutSession
    let resolver: ExerciseResolver
    /// Prior completed sessions — feeds the "Last time…" prefill/hint (§B) and the milestone check (§D).
    let history: [WorkoutSession]
    let defaultUnit: WeightUnit
    /// Close + report whether to keep (finish / save & exit) or discard the session.
    let onClose: (_ saved: Bool) -> Void
    /// Dismiss without ending — the session stays active (background/minimize ask).
    let onMinimize: () -> Void
    /// Finish + save, then open the completed session's detail (the completion screen's "View detail").
    let onViewDetail: (WorkoutSession) -> Void

    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// Photos library access for the deep-tap "Delete from Photos too" path (prompt 11) — the same
    /// stateless `Sendable` service `SessionDetailView` uses for its deletion confirmation.
    private let mediaLibrary = MediaLibraryService()
    /// A refused recording-log replacement (prompt 263) is logged here.
    private static let recordingLog = Logger(subsystem: "com.snappet.app", category: "racket.recording")

    @State private var pickingLift = false
    @State private var logging: LogTarget?
    @State private var showingAddMenu = false
    /// The "Add a climb" sheet (Quick Session redesign Phase 1): the climb-first entry point both the
    /// empty-state Climbing card and the add-menu's Climbing button now present.
    @State private var addingClimb = false
    /// The climb being EDITED (prompt 09): when set, the same `AddClimbSheet` opens PREFILLED in edit mode
    /// and Save overwrites that climb's fields in place (no duplicate). `nil` ⇒ no edit in flight.
    @State private var editingClimb: EditClimbTarget?
    /// The strength exercise an "Edit details" sheet is open for (Workout-Type Parity, strength polish).
    @State private var editingStrength: EditStrengthTarget?
    /// The "Pick or create a timed exercise" sheet (Quick Session redesign Phase 5): the timed-first
    /// entry point both the empty-state Timed card and the add-menu's "Timed exercise" button now present.
    @State private var addingTimed = false
    // MARK: Racket sports (prompt 203)
    /// The racket setup sheet (sport + mode → match details | drill picker), also Edit details / Next match.
    @State private var racketSetup: RacketSetupTarget?
    /// A match unit's score sheet (new or edit).
    @State private var racketScoring: RacketScoreTarget?
    /// When each match's current game / drill's current block started timing (`nil` ⇒ not timing).
    @State private var racketTimers: [UUID: Date] = [:]
    @AppStorage("racket.lastSport") private var lastRacketSportRaw = ""
    @AppStorage("racket.lastMode") private var lastRacketModeRaw = ""
    // Racket recording (prompt 244): Settings → Racket recording, the storage check, the record-everything cover.
    @AppStorage(RacketRecordingDefaults.storageKey) private var racketRecordingDefaultsData = Data()
    @State private var racketStorageFor: RacketStorageTarget?
    @State private var racketRecordingFor: RacketRecordingTarget?
    /// The game-by-game screen / scoring without video (prompt 249).
    @State private var racketGameFor: RacketGameCoverTarget?
    /// A drill's cover (prompt 250): camera check → countdown → blocks / rests → review, in every recording mode.
    @State private var racketDrillFor: RacketDrillCoverTarget?
    /// Your videos / the split flow (prompt 246).
    @State private var racketVideos: RacketVideosTarget?
    private var racketRecordingDefaults: RacketRecordingDefaults { RacketRecordingDefaults.load(from: racketRecordingDefaultsData) }
    /// The game-by-game match on the current page, scored from the Apple Watch (prompt 245); nil with no Watch.
    @State private var racketWatch: RacketWatchMatch?
    // MARK: Pager state (prompt 109)
    /// The current pager page — overview · one page per exercise (added order) · the add page.
    /// Simple value state; the pages themselves are light (no players), so the Clips-feed
    /// re-render hazard doesn't apply.
    @State private var page: QuickSessionPager.Page = .overview
    /// Whether the initial landing page was chosen (empty session → add page; resumed → last exercise).
    @State private var pagedIn = false
    /// The exercise a plan-editor sheet is open for.
    @State private var planEditing: PlanEditTarget?
    /// The exercise a history drawer is open for.
    @State private var historyFor: HistoryTarget?
    /// The catalog exercise a guide (photos + how-to) drawer is open for.
    @State private var guideFor: GuideTarget?
    /// Past clips per activity across history (activity progress P1, prompt 178) — computed ONCE per
    /// presentation (history is fixed for the live session), so the ~1 Hz re-render only does a lookup.
    @State private var pastClipCounts: [ActivityKey: Int] = [:]
    @State private var pastClipsLoaded = false
    /// Which activity each entity is (prompt 183 — climbs need history + the reset window), built with the counts.
    @State private var activityIdentity: ActivityIdentity?
    /// The activity whose past-clips sheet is open.
    @State private var pastClipsFor: ActivityClipsTarget?
    /// The exercise whose page shows the rest-morph hero while a rest runs (set by `startRest`).
    @State private var restExerciseID: UUID?
    /// The armed rest total, for the rest ring's progress fraction.
    @State private var restTotalSec: TimeInterval = 0
    /// Clips recorded from the page-level record button, keyed by the exercise whose page the
    /// recorder was opened on (the record-time owner). Keyed — not a single shared array — because
    /// the Photos save is async: the user can swipe pages before the append lands, and the clip
    /// must still attach to the exercise it was filmed for, never the page that happens to be
    /// current (#273).
    @State private var pageClips: [UUID: [RecordedClip]] = [:]
    /// A climb attempt just filmed from its page, waiting for its outcome (prompt 195).
    @State private var recordedAttemptFor: RecordedAttemptTarget?
    @State private var savingPageClip = false
    /// The climb a minimal timed-attempt sheet is open for (Phase 2 replaces this with a FOCUS cover).
    @State private var timingAttemptFor: TimedAttemptTarget?
    /// The strength/generic exercise a "Time this set" FOCUS cover is open for (Workout-Type Parity P3).
    @State private var timingSetFor: TimedSetTarget?
    /// The running entity a "Log a leg" sheet is open for (Workout-Type Parity P4).
    @State private var loggingRunLeg: RunLegTarget?
    /// The structured timed exercise the interval runner cover is open for (Quick Session redesign Phase 6):
    /// a `.repeaters` / `.tabata` / `.emom` spec runs the full-cover `StructuredTimedRunner` instead of the
    /// simple `LogSetSheet` stopwatch. `nil` when no runner is open.
    @State private var runningInterval: IntervalRunTarget?
    /// The simple timed exercise the full-screen hold timer is open for (prompt 342): "Start timer" on a
    /// timed / dance / other page. The half-height `LogSetSheet` stays as "Add set" (type a time by hand).
    @State private var holdTimerFor: HoldTimerTarget?
    /// Workout Settings → "Speak when a timer ends" (prompt 342). On unless switched off.
    @AppStorage(TimerCue.enabledKey) private var spokenTimerCues = true
    /// "Record a set times it" (prompt 350): on a timed drill the camera runs the set's timer.
    @AppStorage(RecordedSetTimer.enabledKey) private var recordTimesSet = true
    /// The exercises whose record button has its camera open, or a clip or a log still landing. Focus mode
    /// neither ends a rest nor moves on meanwhile (review, 2026-12-28).
    @State private var recordBusy: Set<UUID> = []
    /// Finish, Normal view or ‹ › tapped in focus mode while a filmed set was still being saved: done once the
    /// set is logged, because leaving takes the record button, and the log it holds, away.
    @State private var leaveWhenLanded: FocusLeave.Destination?
    // MARK: Routine focus mode + quick edit (prompt 343)
    /// The player shows ONE drill (no rail, dock, shelf or ledger) instead of the pager. Set on appear for a
    /// routine (`RoutineFocus.opensInFocus`), by the nav's focus button, and cleared by "Normal view".
    @State private var focusOn = false
    /// Workout Settings → "Open routines in focus mode". On unless switched off.
    @AppStorage(RoutineFocus.autoKey) private var focusAuto = true
    /// The "Order & sets" sheet for the running session.
    @State private var quickEditing = false
    /// The inline timer on screen in focus mode, and what the person tapped while it was running: leaving
    /// the drill asks about the run first instead of dropping it.
    @State private var focusTimer = HoldTimerControl()
    @State private var leavingRun: FocusLeave?
    /// Cross-session prefill per exerciseId, cached so the ~1 Hz body re-render never re-scans history
    /// (history is fixed for the live session). Recomputed on appear + when an exercise is added. (§B)
    @State private var prefills: [String: LastSetLookup.LastTime] = [:]
    /// Post-workout completion moment (§D): Finish switches the cover to a summary screen (in-cover, not a
    /// push — avoids the push-vs-cover wedge `SessionRoute` exists for). The milestones drive the burst.
    @State private var showingSummary = false
    @State private var doneMilestones: [FreeformSummary.Milestone] = []
    /// The expandable live-metrics & recovery panel (§E), opened from the command-bar HR chip.
    @State private var showingMetrics = false
    /// The expanded live climbing-stats sheet (Phase 3), opened from the stat ribbon.
    @State private var showingClimbStats = false
    /// Cached climbing stats for the docked ribbon, recomputed on `session.exercises` change (like
    /// `prefills`) so the ~1 Hz body re-render never re-derives the pyramid. (Phase 3)
    @State private var climbStats: KilterSessionStats?
    /// The user's distinct previously-logged climbs (history + this session), built for the "Add a climb"
    /// sheet's one-tap re-log picker. Cached + recomputed alongside `climbStats` (on appear / exercises
    /// change) so the ~1 Hz body re-render never re-scans history or `SessionMedia`. (prompt 81)
    @State private var previousClimbs: [PreviousClimb] = []
    /// Milestones already celebrated **this session** (by a stable string key), so the at-logging
    /// celebration fires once per genuine new best — never on every attempt. (Phase 3 §3)
    @State private var celebratedMilestones: Set<String> = []
    /// The headline of the most recent at-logging milestone — shown briefly as a banner; its
    /// `.celebrates(on:)` trigger is `milestoneTrigger`. (Phase 3 §3)
    @State private var liveMilestoneHeadline: String?
    @State private var milestoneTrigger = 0
    /// A freeform clip opened in the shared Studio editor (§G).
    @State private var studioClip: FreeformStudioPresentation?
    /// A clip the user asked to permanently delete via the attempt-strip deep-tap menu (prompt 11) — drives
    /// the single Photos-aware confirmation hosted on this view (ported from `SessionDetailView`). `nil` ⇒
    /// no deletion in flight.
    @State private var pendingClipDeletion: SessionMedia?
    /// Remove match / drill / exercise / climb waiting for its confirmation (prompt 263, F5).
    @State private var pendingRemoval: PendingRemoval?
    /// Finish with something worth keeping but no completed set: what Discard would delete (prompt 263, F2).
    @State private var finishAsk: String?

    // MARK: Remembered rest timer (Phase 7)
    /// Opt-in: when on, completing an attempt/set auto-starts a count-down rest in the command bar.
    /// Off by default so existing logging is unchanged; toggled from the rest chip's menu.
    @AppStorage("freeform.restAutoStart") private var restAutoStart = false
    /// The per-context remembered rest durations, as a JSON `[contextKey: seconds]` blob (the only thing
    /// `@AppStorage` can hold) — decoded/encoded through the pure `RestTimerDefaults`.
    @AppStorage(RestTimerDefaults.storageKey) private var restDefaultsJSON = "{}"
    /// The live rest count-down (reused `StopwatchViewModel(.countDown)` + the at-zero `Haptics`). Held
    /// for the player's lifetime; armed + started per rest, non-blocking in the command bar.
    @State private var restTimer = StopwatchViewModel(mode: .countDown(targetSec: 120))
    /// The context the active rest belongs to (so its length is remembered back to the right bucket).
    @State private var restContext: RestTimerDefaults.Context?
    /// Whether a rest count-down is currently shown in the command bar.
    @State private var restRunning = false
    private var restHoldsScreen: Bool { restRunning && !restTimer.reading.reachedZero }

    private var unit: WeightUnit { defaultUnit }
    /// Distance unit for the running discipline (Workout-Type Parity), derived from the weight-unit
    /// preference (lb users → miles). A dedicated km/mi toggle is a later refinement.
    private var distanceUnit: DistanceUnit { unit == .lb ? .mi : .km }

    /// The decoded remembered-rest map.
    private var restDefaults: [String: Int] { RestTimerDefaults.decode(restDefaultsJSON) }

    var body: some View {
        if showingSummary {
            doneScreen
        } else {
            loggingContent
                // The full-screen hold timer (prompt 342). Attached here, not in `loggingContent`'s chain,
                // which is already as long as the type-checker takes.
                .fullScreenCover(item: $holdTimerFor) { target in holdTimerCover(target) }
                // Order & sets for the running session (prompt 343).
                .sheet(isPresented: $quickEditing) { quickEditSheet }
                // A rest that runs out in focus mode ends by itself and focus moves on (prompt 343).
                .onChange(of: focusRestOver) { _, over in
                    if over { focusRestEnded() }
                }
                // The recording is done: focus may move on now, if the drill's plan was met under the camera.
                .onChange(of: recordBusy.isEmpty) { _, free in
                    if free { recordingLanded() }
                }
                // A record button that went with its drill, or with focus mode, can't report itself free.
                .onChange(of: focusOn ? focusExercise?.id : nil) { _, shown in
                    recordBusy = recordBusy.filter { $0 == shown }
                    if shown == nil { leaveWhenLanded = nil }
                }
        }
    }

    private var loggingContent: some View {
        playerShell
        // The pager is a dark-glass full-screen moment like the FOCUS covers (the approved wireframes
        // are dark-glass; light surfaces stay light everywhere else in the app).
        .preferredColorScheme(.dark)
        .celebrates(on: milestoneTrigger)
        .interactiveDismissDisabled()
        .sheet(isPresented: $pickingLift) {
            ExercisePickerView(resolver: resolver, unit: unit) { picked in addPicked(picked) }
        }
        .sheet(item: $logging) { target in
            LogSetSheet(kind: target.kind, unit: unit, prefill: prefills[target.exerciseId],
                        timedSpec: target.timedSpec) { log in
                appendLog(log, toExerciseID: target.exerciseID)
            }
        }
        .sheet(isPresented: $showingMetrics) {
            LiveMetricsPanel(session: session)
        }
        // The expanded live climbing-stats sheet (Phase 3), presented from the stat ribbon.
        .sheet(isPresented: $showingClimbStats) {
            LiveClimbStatsSheet(session: session, maxHR: zoneMaxHR)
        }
        // Quick Session redesign Phase 1: tapping Climbing opens the climb-first "Add a climb" sheet
        // (type → scale-aware grade → name → gym) instead of dropping a bare attempt row.
        .sheet(isPresented: $addingClimb) {
            AddClimbSheet(inheritedGym: lastClimbGym, previousClimbs: previousClimbs) { params, logFirst in
                addClimbFromSheet(params, logFirstAttempt: logFirst)
            }
        }
        // Edit a climb's details (prompt 09): the same sheet PREFILLED from the climb, with a single "Save"
        // that overwrites that `SessionExercise`'s climb fields in place (attempts preserved, no duplicate).
        .sheet(item: $editingClimb) { target in
            AddClimbSheet(inheritedGym: lastClimbGym, initial: target.initial) { params, _ in
                updateClimb(target.exerciseID, params)
            }
        }
        // Strength "Edit details" (Workout-Type Parity polish): rename + set the default sets×reps×weight
        // (seeds the quick-add); the hybrid-add payoff after a fast bulk pick, reused for later edits.
        .sheet(item: $editingStrength) { target in
            StrengthEditSheet(catalogName: target.catalogName, initial: target.initial,
                              lastReps: target.lastReps, lastWeight: target.lastWeight,
                              lastUnit: target.lastUnit) { params in
                updateStrength(target.exerciseID, params)
            }
        }
        // Quick Session redesign Phase 5: tapping Timed opens the pick-or-create sheet (searchable catalog
        // · Create new · recents · seeded suggestions) instead of dropping a bare, unnamed timed row.
        .sheet(isPresented: $addingTimed) {
            PickTimedExerciseSheet { params in addTimedFromSheet(params) }
        }
        // Racket sports (prompt 203): sport + mode → a match's details or a drill — also Edit details and
        // Next match (prefilled), and one unit's score sheet.
        .sheet(item: $racketSetup) { target in
            RacketSetupSheet(
                start: target.start,
                recentOpponents: { RacketStats.recentOpponents(sport: $0, history: history + [session]) },
                recentEvents: RacketStats.recentEvents(history: history + [session]),
                recentDrills: { RacketStats.recentDrills(sport: $0, history: history + [session]) },
                onMatch: { params in
                    if let exID = target.editingExerciseID { updateRacketMatch(exID, params) } else { addRacketMatch(params) }
                },
                onDrill: { sport, name, measure, plan in addRacketDrill(sport: sport, name: name, measure: measure, plan: plan) },
                onStartMatch: { params, action in addRacketMatch(params, start: action) },
                recordingDefaults: racketRecordingDefaults,
                rememberedPlan: { sport, name in
                    // Newest first: this session's drills (latest added first), then past sessions.
                    let past = history.sorted { $0.startedAt > $1.startedAt }.flatMap { $0.exercises.reversed() }
                    return RacketDrillPlanMemory.lastPlan(sport: sport, name: name,
                                                          candidates: session.exercises.reversed() + past,
                                                          defaults: racketRecordingDefaults)
                },
                drillHistory: history)
        }
        // Record everything (prompt 244): the storage check, then the recording screen for that match / drill.
        .sheet(item: $racketStorageFor) { target in
            RacketStorageSheet(mode: target.mode, defaultQuality: racketRecordingDefaults.quality) { quality in
                // Present after the sheet has gone (the suite's dismiss-then-present race). A drill goes to its own
                // cover's camera check (Storage → Camera, prompt 250).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if target.mode == .drill {
                        racketDrillFor = RacketDrillCoverTarget(exerciseID: target.exerciseID, quality: quality)
                    } else {
                        racketRecordingFor = RacketRecordingTarget(exerciseID: target.exerciseID, quality: quality)
                    }
                }
            }
            .presentationDetents([.large])
        }
        .fullScreenCover(item: $racketRecordingFor) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                RacketRecordingCover(
                    ex: ex, quality: target.quality, defaults: racketRecordingDefaults, camera: target.camera,
                    onPartSaved: { clip in attachRacketRecordingPart(clip, exerciseID: target.exerciseID) },
                    onLog: { log in saveRacketRecordingLog(log, exerciseID: target.exerciseID) },
                    onBlockLogged: { _, sec in logRacketRecordedBlock(exerciseID: target.exerciseID, durationSec: sec) },
                    onScore: {
                        // After the cover has gone (the dismiss-then-present race).
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            let ex = session.exercises.first { $0.id == target.exerciseID }
                            racketScoring = RacketScoreTarget(exerciseID: target.exerciseID, unitIndex: ex?.sets.count ?? 0, durationSec: nil)
                        }
                    },
                    // The split flow (prompt 246) edits the match on the session; unconfirmed games it logs read
                    // "Score unconfirmed" everywhere (review5 M5).
                    session: session,
                    onWatchUnit: { log in
                        // A game tallied on the Watch (prompt 245): logged "from Watch", confirmed later.
                        let index = session.exercises.first { $0.id == target.exerciseID }?.sets.count ?? 0
                        saveRacketUnit(log, target: RacketScoreTarget(exerciseID: target.exerciseID, unitIndex: index, durationSec: nil))
                    },
                    heartRate: app.liveWorkout.latestHR,
                    onClose: { racketRecordingFor = nil })
            }
        }
        .fullScreenCover(item: $racketVideos) { target in
            RacketVideosCover(session: session, start: target.start) { racketVideos = nil }
        }
        // Drills (prompt 250): Camera check → BlockStart → Block ⇄ Paused → Rest ⇄ RestPaused → … → Review.
        .fullScreenCover(item: $racketDrillFor) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                RacketDrillCover(
                    ex: ex, defaults: racketRecordingDefaults, quality: target.quality, reviewOnly: target.reviewOnly,
                    history: history, session: session, heartRate: app.liveWorkout.latestHR,
                    onBlockLogged: { _, sec in logRacketRecordedBlock(exerciseID: target.exerciseID, durationSec: sec) },
                    onEditBlock: { index, change in editRacketBlock(target.exerciseID, index: index, change) },
                    onPartSaved: { clip, index in
                        attachRecordedClips([clip], toExerciseID: target.exerciseID, setIndex: index)
                        persist()
                    },
                    onLog: { log in saveRacketRecordingLog(log, exerciseID: target.exerciseID) },
                    onDone: {
                        racketDrillFor = nil
                        withAnimation { page = .overview }
                    },
                    onClose: { racketDrillFor = nil })
            }
        }
        // Game by game / Play without video (prompt 249): Camera → Warmup → the game screen → Score → Break → …
        .fullScreenCover(item: $racketGameFor) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                RacketGameCover(
                    ex: ex, start: target.start, defaults: racketRecordingDefaults,
                    heartRate: app.liveWorkout.latestHR,
                    onRecordingMode: { mode in setRacketRecording(target.exerciseID, mode) },
                    onFirstServer: { side, ours in setRacketFirstServer(target.exerciseID, side, ours: ours) },
                    onUnit: { log, index in
                        saveRacketUnit(log, target: RacketScoreTarget(exerciseID: target.exerciseID, unitIndex: index,
                                                                      durationSec: log.durationSec))
                    },
                    onPartSaved: { clip, index in
                        attachRecordedClips([clip], toExerciseID: target.exerciseID, setIndex: index)
                        persist()
                    },
                    onLog: { log in saveRacketRecordingLog(log, exerciseID: target.exerciseID) },
                    onRecordEverything: { setup in
                        racketGameFor = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            racketRecordingFor = RacketRecordingTarget(exerciseID: target.exerciseID,
                                                                       quality: setup.format.quality, camera: setup)
                        }
                    },
                    onMatchOver: { hasVideo in
                        racketGameFor = nil
                        // Save, match over → Your videos to find rallies (Score → Analyzing) when there's video.
                        if hasVideo {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                racketVideos = RacketVideosTarget(start: .videos)
                            }
                        }
                    },
                    onClose: { racketGameFor = nil },
                    session: session)
            }
        }
        .sheet(item: $racketScoring) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                RacketScoreSheet(ex: ex, unitIndex: target.unitIndex, durationSec: target.durationSec) { log in
                    saveRacketUnit(log, target: target)
                }
            }
        }
        // The live timed-attempt FOCUS cover (Quick Session redesign Phase 2): a dark, glass, full-screen
        // moment that times ONE attempt off the wall clock, then reveals a 2×2 outcome grid. Replaces the
        // old half-sheet; commits through the same `logAttempt` funnel (stamps grade + completedAt + haptic).
        // "Record an attempt" → Stop attempt → how did it go? (prompt 195)
        .sheet(item: $recordedAttemptFor) { target in
            RecordedAttemptOutcomeSheet(type: target.type, durationSec: target.durationSec) { status in
                logAttempt(toExerciseID: target.exerciseID, status: status, durationSec: target.durationSec)
            }
        }
        .fullScreenCover(item: $timingAttemptFor) { target in
            let climb = session.exercises.first { $0.id == target.exerciseID }
            TimedAttemptCover(
                climbName: resolver.name(for: climb?.exerciseId ?? "", override: climb?.displayName),
                climbType: target.type,
                gradeLabel: climb?.climbGradeLabel,
                attemptNumber: (climb?.sets.count ?? 0) + 1,
                onCommit: { status, duration, clips in
                    // Capture the attempt's landing index before logAttempt appends, so recorded clips
                    // attach to exactly this attempt.
                    let setIndex = session.exercises.first { $0.id == target.exerciseID }?.sets.count ?? 0
                    logAttempt(toExerciseID: target.exerciseID, status: status, durationSec: duration)
                    attachRecordedClips(clips, toExerciseID: target.exerciseID, setIndex: setIndex)
                },
                // Closed before STOP: the clips wait on the climb for its next logged attempt (prompt 191).
                onLeave: { clips in attachRecordedClips(clips, toExerciseID: target.exerciseID, setIndex: nil) })
        }
        // "Time this set" FOCUS cover (Workout-Type Parity Phase 3): times a strength/generic set off the
        // wall clock and commits a SetLog carrying reps × weight AND the captured duration → the combined
        // "8 × 60 kg · 0:42" row. Same `appendLog` funnel + count-up StopwatchViewModel as the climb cover.
        .fullScreenCover(item: $timingSetFor) { target in
            let ex = session.exercises.first { $0.id == target.exerciseID }
            TimedSetCover(
                exerciseName: resolver.name(for: ex?.exerciseId ?? "", override: ex?.displayName),
                initialReps: target.reps, initialWeight: target.weight, initialUnit: target.unit,
                setNumber: (ex?.sets.count ?? 0) + 1,
                // Closed without logging: the clips wait on the exercise for its next logged set (prompt 191).
                onLeave: { clips in attachRecordedClips(clips, toExerciseID: target.exerciseID, setIndex: nil) }) { reps, weight, unit, duration, clips in
                    // Don't log a completely-empty effort (instant STOP with reps/weight zeroed) — that
                    // would render a meaningless "—" row. A recorded clip counts as content, so a set is
                    // logged to host it (in practice the timer ran while recording → duration > 0).
                    guard reps != nil || weight != nil || duration > 0 || !clips.isEmpty else { return }
                    // The set lands at the exercise's current end index — capture it before the append so the
                    // recorded clips attach to exactly that set.
                    let setIndex = session.exercises.first { $0.id == target.exerciseID }?.sets.count ?? 0
                    appendLog(SetLog(actualReps: reps, actualWeight: weight, weightUnit: unit,
                                     durationSec: duration > 0 ? duration : nil),
                              toExerciseID: target.exerciseID)
                    attachRecordedClips(clips, toExerciseID: target.exerciseID, setIndex: setIndex)
                }
        }
        // "Log a leg" sheet (Workout-Type Parity Phase 4): manual distance + duration → a SetLog carrying
        // distanceMeters + durationSec (pace derived in the row via SetMeasure.runSummary).
        .sheet(item: $loggingRunLeg) { target in
            AddRunLegSheet(unit: distanceUnit) { meters, duration in
                appendLog(SetLog(durationSec: duration > 0 ? duration : nil, distanceMeters: meters),
                          toExerciseID: target.exerciseID)
            }
        }
        // The structured interval runner cover (Quick Session redesign Phase 6): a repeaters/tabata/emom
        // timed exercise runs its `IntervalSchedule` full-screen (lead-in → WORK/REST phases → capture
        // card). "Log set" commits a `SetLog(durationSec: TUT)` through the same `appendLog` funnel.
        .fullScreenCover(item: $runningInterval) { target in
            let keep = keepTarget(for: target)
            StructuredTimedRunner(exerciseName: target.name, spec: target.spec, keepNote: keep.note,
                                  onKeep: { spec in keepAdjusted(spec, original: target.spec, target: target, to: keep) }) { setLog in
                appendLog(setLog, toExerciseID: target.exerciseID)
            }
        }
        // Tap a freeform clip → the shared scoped Studio editor (§G). Hosted on the (stable) logging
        // screen — the cover must not live inside a re-rendering subview or it collapses on a clip tap.
        // The editor loads HR once on open and falls back to the live watch+BLE buffer for a still-live
        // session, so a clip opened mid-workout keeps its heart-rate overlay.
        .fullScreenCover(item: $studioClip) { p in
            StudioEditorView(project: p.project, context: context,
                             focusClipMediaID: p.focusClipMediaID, visibleClipMediaIDs: p.visibleClipMediaIDs,
                             suggestedClimbCaption: p.climbCaption,
                             suggestedAttemptNumber: p.suggestedAttemptNumber)
        }
        // Add-exercise options (§A). The button titles are the labels the freeform UITests drive.
        .confirmationDialog("Add exercise", isPresented: $showingAddMenu, titleVisibility: .visible) {
            Button("Lifting exercise") { pickingLift = true }
            Button("Climbing") { rebuildPreviousClimbs(); addingClimb = true }
            Button("Running") { addRun() }
            Button("Timed exercise") { addingTimed = true }
            Button("Dance") { addOpenEffort(.dance) }
            Button("Other") { addOpenEffort(.other) }
            Button("Racket sport") { openRacketSetup() }
            Button("Cancel", role: .cancel) {}
        }
        // Deep-tap clip deletion (prompt 11), ported VERBATIM from `SessionDetailView` (incl. the Photos
        // wording): "Remove from attempt only" untie it to General (keeps the file); "Delete from Photos
        // too" permanently removes the underlying asset (iOS then asks once more). Hosted here on the
        // (stable) logging screen so the dialog survives the climb cards' re-renders.
        .confirmationDialog(
            "Delete this \(pendingClipDeletion?.kind == .video ? "video" : "photo")?",
            isPresented: Binding(get: { pendingClipDeletion != nil },
                                 set: { if !$0 { pendingClipDeletion = nil } }),
            titleVisibility: .visible, presenting: pendingClipDeletion
        ) { item in
            Button("Remove from attempt only") { reassignClip(item, to: nil, set: nil) }
            Button("Delete from Photos too", role: .destructive) { deleteClipFromPhotos(item) }
                .accessibilityIdentifier("freeform.clipDeleteConfirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("“Remove from session” keeps the video in your Photos library. “Delete from Photos” permanently removes it (iOS will ask once more).")
        }
        // Remove match / drill / exercise / climb (prompt 263, F5): confirmed like the finished session's detail.
        .confirmationDialog(
            pendingRemoval?.prompt.title ?? "",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible, presenting: pendingRemoval
        ) { item in
            Button(item.prompt.confirm, role: .destructive) {
                if let ex = session.exercises.first(where: { $0.id == item.exerciseID }) { removeExercise(ex) }
            }
            .accessibilityIdentifier("freeform.confirmRemoveExercise")
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.prompt.message)
        }
        // Finish with something worth keeping but no completed set (prompt 263, F2): never a silent discard.
        .confirmationDialog(
            LiveFinish.askTitle,
            isPresented: Binding(get: { finishAsk != nil }, set: { if !$0 { finishAsk = nil } }),
            titleVisibility: .visible, presenting: finishAsk
        ) { _ in
            Button("Save session") { onClose(true) }
                .accessibilityIdentifier("freeform.finishAsk.save")
            Button("Discard", role: .destructive) { onClose(false) }
                .accessibilityIdentifier("freeform.finishAsk.discard")
            Button("Cancel", role: .cancel) {}
        } message: { lost in
            Text(lost)
        }
        // The plan-editor sheet (prompt 109): tapping "of N" / the plan row sets the target; Save
        // writes `plannedSets` in place. Defaults to last session's set count for this exercise.
        .sheet(item: $planEditing) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                PlanEditorSheet(
                    noun: QuickSessionPager.effortNoun(for: ex),
                    // Seed from the unified plan count so a routine's prescribed `targetSets` pre-fills
                    // the editor; saving writes `plannedSets`, which then takes precedence (user override).
                    initial: QuickSessionPager.plannedCount(for: ex),
                    lastTime: QuickSessionPager.defaultPlan(exerciseId: ex.exerciseId,
                                                            displayName: ex.displayName,
                                                            history: history),
                    onSave: { setPlan(target.exerciseID, $0) })
            }
        }
        // The history drawer (prompt 109): the full ledger with per-set deltas vs the previous
        // session + swipe-to-delete — the density the old expanding cards had, now opt-in.
        .sheet(item: $historyFor) { target in
            if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
                HistoryDrawerView(
                    exerciseName: resolver.name(for: ex.exerciseId, override: ex.displayName),
                    rows: drawerRows(ex),
                    aggregate: nil,
                    hasComparison: drawerRows(ex).contains { $0.delta != nil },
                    onDelete: { deleteSets(ex, at: $0) })
            }
        }
        // The guide drawer (prompt 109): the ⓘ next to a catalog exercise's name — guide photos
        // (prompt 108 pack) + the first how-to steps, without leaving the set.
        .sheet(item: $guideFor) { target in
            GuideDrawer(exercise: target.exercise)
        }
        // Every past clip of this activity (activity progress P1) — without leaving the set.
        .sheet(item: $pastClipsFor) { target in
            ActivityClipsSheet(target: target, history: history, excludingSession: session.id, unit: unit)
        }
        .onAppear {
            recoverOpenRecordings()   // prompt 263, F14
            app.workoutNotifications.requestAuthorization()
            recomputePrefills()
            recomputeClimbStats()
            rebuildPreviousClimbs()
            if !pastClipsLoaded {
                pastClipsLoaded = true
                let identity = ActivityIdentity(sessions: history + [session])
                activityIdentity = identity
                pastClipCounts = ActivityMediaIndex.counts(history: history,
                                                           media: ActivityMediaStore.snapshot(context: context),
                                                           excludingSession: session.id, identity: identity)
            }
            pushLiveActivity()
            // The rest ticker is torn down whenever this screen disappears (a full-screen cover, the
            // finish summary's Keep going); a rest that survived that must restart its display refresh
            // or the ring/dock chip freezes at the last shown second.
            restTimer.resumeTicking()
            // Land somewhere useful once per presentation: an empty session opens on the add page
            // (the type chooser IS the empty state); otherwise the first **unfinished** exercise — so a
            // freshly-started routine opens on exercise 1 (not its last), and a resumed session lands on
            // what's still owed. Falls back to the last exercise when everything's already done. (Mirrors
            // the retired guided player's `resumePosition`.)
            if !pagedIn {
                pagedIn = true
                let landing = session.exercises.first(where: QuickSessionPager.isUnfinished)
                    ?? session.exercises.last
                page = landing.map { .exercise($0.id) } ?? .add
                // A routine opens in focus mode (prompt 343), unless the setting is off.
                focusOn = RoutineFocus.opensInFocus(routineID: session.routineID,
                                                    exerciseCount: session.exercises.count,
                                                    preference: focusAuto)
            }
        }
        .onChange(of: session.exercises.count) { old, new in
            recomputePrefills()
            recomputeClimbStats()
            rebuildPreviousClimbs()
            // An empty Quick Session started the watch as strength; its first entry decides the real type
            // (a table tennis match records Table Tennis). Only empty → first, so a routine's type is kept.
            if old == 0, new > 0 { app.liveWorkout.retypeIfFresh(session) }
            // Auto-advance the pager to a newly added exercise so its hero is immediately loggable.
            if new > old, let last = session.exercises.last {
                if focusOn, !recordBusy.isEmpty {
                    leaveWhenLanded = .step(last.id)   // added by a Shortcut while a set is being filmed
                } else {
                    withAnimation { page = .exercise(last.id) }
                }
            }
            // Removing the exercise whose page we're on strands the tag — fall back to overview.
            if case .exercise(let id) = page, !session.exercises.contains(where: { $0.id == id }) {
                withAnimation { page = .overview }
            }
        }
        // Clips recorded from a page's record button attach to the exercise whose page they were
        // RECORDED on — the key they were queued under — never the page that's current when the
        // async Photos save lands (#273: swiping during the save used to re-pin the clip .manual
        // to the wrong exercise, or discard it on the overview/add page). The pure plan routes a
        // deleted owner's clips to the session unassigned; a queued clip is never dropped.
        .onChange(of: pageClips) { _, queued in
            let plan = QuickSessionPager.pageClipAttachPlan(
                queued: queued, liveExerciseIDs: Set(session.exercises.map(\.id)))
            guard !plan.isEmpty else { return }
            pageClips = [:]
            for group in plan {
                attachRecordedClips(group.clips, toExerciseID: group.exerciseID, setIndex: nil)
            }
        }
        // Keep the Live Activity (Lock Screen / Dynamic Island) in sync with the freeform session:
        // live HR and the paused state push as they change. The overall timer self-ticks off
        // `startedAt`; these refresh HR + the exercise line + the paused flag.
        .onChange(of: app.liveWorkout.latestHR) { _, _ in pushLiveActivity() }
        .onChange(of: app.liveWorkout.isPaused) { _, _ in pushLiveActivity() }
        // Keep the rest count-down correct across backgrounding (it's wall-clock-backed; this just nudges
        // an immediate refresh + the at-zero haptic on return) and tear its ticker down on disappear.
        .onChange(of: scenePhase) { _, phase in if phase == .active { restTimer.syncToWallClock() } }
        // A counting-down rest is a clock the user watches (prompt 135): hold the screen until it hits
        // zero (the chip lingers at 0:00 until dismissed — no reason to stay awake for that).
        .onChange(of: restHoldsScreen, initial: true) { _, holds in
            app.screenAwake.set("restTimer", reason: .timer, active: holds)
        }
        .onDisappear {
            restTimer.endTicking()
            app.screenAwake.release("restTimer")
        }
        // Live clip discovery (§F): periodically scan the Photos library for clips filmed during the
        // session and auto-tag them to the set they fall in. Device-only — a no-op without full Photo
        // access / on the simulator. ~20 s cadence (clips don't land faster, and a full-library time
        // scan is not free).
        .task {
            while !Task.isCancelled {
                await discoverClips()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    // MARK: - Pager shell & chrome (prompt 109)

    /// The player's shell: the pager, or — in focus mode (prompt 343) — one drill at a time. Every sheet and
    /// cover of `loggingContent` stays attached either way, so both shells log through the same paths.
    @ViewBuilder private var playerShell: some View {
        if focusOn, let ex = focusExercise {
            focusShell(ex)
        } else {
            pagerShell
        }
    }

    /// The full-screen pager: ambient discipline-tinted backdrop · glass nav · the exercise rail
    /// (the page indicator) · one page per exercise · glass dock. Replaces the old scrolling List.
    private var pagerShell: some View {
        ZStack {
            ambientBackground
            VStack(spacing: 0) {
                glassNav
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                if app.liveWorkout.watchEndedDisplay == .notice {
                    watchEndedNotice
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .transition(.opacity)
                }
                PagerRailView(
                    chips: QuickSessionPager.railChips(for: session.exercises) { ex in
                        resolver.name(for: ex.exerciseId, override: ex.displayName)
                    },
                    current: page,
                    onTap: { target in withAnimation { page = target } })
                    .padding(.top, 10)
                pagerPages
                glassDock
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
        // At-logging milestone banner (Phase 3 §3), unchanged: a brief glass headline for a genuine
        // new best; the burst + haptic fire via the screen-level `.celebrates(on:)`.
        .overlay(alignment: .top) { milestoneBanner }
        .modifier(RacketWatchHosting(matchID: racketWatchMatchID, unitCount: racketWatchUnitCount,
                                     state: racketWatchState, sync: syncRacketWatch, logged: racketWatchUnitsChanged,
                                     tick: tickRacketWatch))
    }

    /// The paged content. Pages are light (forms — no players), so plain selection state is safe
    /// here (the Clips-feed re-render hazard was about AVPlayer feeds).
    private var pagerPages: some View {
        TabView(selection: $page) {
            overviewPage
                .tag(QuickSessionPager.Page.overview)
            ForEach(session.exercises) { ex in
                exercisePage(ex)
                    .tag(QuickSessionPager.Page.exercise(ex.id))
            }
            AddExercisePage(
                onLifting: { pickingLift = true },
                onClimbing: { rebuildPreviousClimbs(); addingClimb = true },
                onRunning: { addRun() },
                onTimed: { addingTimed = true },
                onDance: { addOpenEffort(.dance) },
                onOther: { addOpenEffort(.other) },
                onRacket: { openRacketSetup() })
                .tag(QuickSessionPager.Page.add)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    /// The plain dark background (prompt 223 — the per-discipline ambient glow went with the one-accent rule).
    private var ambientBackground: some View {
        SnappetColor.paper.ignoresSafeArea()
    }

    /// The floating glass nav: minimize ⌄ · session title + live elapsed/HR line · the Finish pill.
    private var glassNav: some View {
        HStack(spacing: 10) {
            Button { onMinimize() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(SnappetColor.surfaceMuted, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("minimizeWorkout")
            .accessibilityLabel("Minimize")
            if !session.exercises.isEmpty {
                // Focus mode (prompt 343): one drill at a time, without the rail and the dock.
                Button { enterFocus() } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(SnappetColor.surfaceMuted, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("freeform.focus")
                .accessibilityLabel("Focus mode")
            }
            Spacer(minLength: 4)
            VStack(spacing: 1) {
                Text(session.routineName)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    if isPaused {
                        Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(SnappetColor.perfModerate)
                    }
                    Text(timerInterval: session.startedAt...Date.distantFuture, countsDown: false)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(SnappetColor.textSecondary)
                        .accessibilityIdentifier("overallWorkoutTimer")
                    if let bpm = app.liveWorkout.latestHR {
                        Text("· ♥ \(Int(bpm.rounded()))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(SnappetColor.textSecondary)
                    }
                }
            }
            Spacer(minLength: 4)
            Button { finishTapped() } label: {
                Text("Finish")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .pagerOutline()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.finish")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .pagerGlass(cornerRadius: 24)
    }

    /// The glass dock: live-HR chip (→ metrics panel) · rest countdown while resting · the auto-rest
    /// toggle · pause · add-exercise (the dialog anchor the UITests drive).
    private var glassDock: some View {
        HStack(spacing: 10) {
            hrChip
            if app.liveWorkout.watchEndedDisplay == .chip { watchEndedChip }
            if restRunning, let remaining = restTimer.reading.remaining {
                HStack(spacing: 4) {
                    Image(systemName: "hourglass").font(.caption2)
                    Text(SetMeasure.formatDuration(remaining))
                        .font(.caption.monospacedDigit())
                        .contentTransition(.numericText())
                }
                .foregroundStyle(SnappetColor.brand)
            }
            Spacer(minLength: 4)
            Button { restAutoStart.toggle(); Haptics.tap() } label: {
                Image(systemName: restAutoStart ? "hourglass.circle.fill" : "hourglass.circle")
                    .font(.title3)
                    .foregroundStyle(restAutoStart ? SnappetColor.brand : SnappetColor.textSecondary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.restToggle")
            .accessibilityLabel(restAutoStart ? "Auto rest timer on" : "Auto rest timer off")
            Button { togglePause() } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(SnappetColor.surfaceMuted, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pauseWorkout")
            .accessibilityLabel(isPaused ? "Resume" : "Pause")
            Button { showingAddMenu = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(SnappetColor.brand.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(SnappetColor.brand))
                    .foregroundStyle(SnappetColor.brand)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.addExercise")
            .accessibilityLabel("New exercise")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .pagerGlass(cornerRadius: 24)
    }

    /// The compact live-HR chip (zone-tinted, recovery dot) — taps into the metrics panel. Hidden
    /// until a live sample arrives, exactly like the old command bar's chip.
    @ViewBuilder
    private var hrChip: some View {
        if let bpm = app.liveWorkout.latestHR {
            let profile = app.userProfile.profile
            let zone = HeartRateZone.forBpm(bpm, maxHR: profile.resolvedMaxHR ?? HeartRateZone.defaultMaxHR)
            let recovery = RecoveryReadiness.evaluate(currentBpm: bpm, restBpm: profile.restingBound,
                                                      maxBpm: profile.resolvedMaxHR)
            Button { showingMetrics = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "heart.fill").foregroundStyle(zone.color)
                    Text("\(Int(bpm.rounded()))")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if zone != .none {
                        Text("Z\(zone.rawValue)").font(.caption2.weight(.bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(zone.color.opacity(0.18), in: Capsule())
                            .foregroundStyle(zone.color)
                    }
                    if recovery.state != .unknown {
                        Circle().fill(recovery.state == .ready ? SnappetColor.perfFresh : SnappetColor.perfModerate)
                            .frame(width: 8, height: 8)
                    }
                    // Live HRV over the last minute — chest strap only (2026-10-26).
                    if let rmssd = HRVReads.rolling(app.liveWorkout.ble.samples).rmssd {
                        Text("HRV \(Int(rmssd.rounded()))").font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(HRVBadge.recoveryColor(rmssd))
                            .accessibilityIdentifier("freeform.hrvChip")
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.hrChip")
        }
    }

    // MARK: - The Watch ended its workout (prompt 264)

    /// The Watch stopped its workout (End on the wrist, or it failed there): heart rate no longer comes from it, and
    /// this session keeps running. "Keep going" dismisses it to the small chip below.
    private var watchEndedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(WatchEnded.notice.title, systemImage: "applewatch.slash")
                .font(.subheadline.weight(.semibold))
            Text(WatchEnded.notice.message)
                .font(.caption)
                .foregroundStyle(SnappetColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                withAnimation { app.liveWorkout.dismissWatchEndedNotice() }
            } label: {
                Text(WatchEnded.keepGoing)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .pagerOutline()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.watchEndedKeepGoing")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .pagerGlass(cornerRadius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("freeform.watchEndedNotice")
    }

    /// After "Keep going": where the heart-rate chip was, so it stays clear why no bpm shows.
    private var watchEndedChip: some View {
        Label(WatchEnded.chip, systemImage: "applewatch.slash")
            .font(.caption.weight(.semibold))
            .foregroundStyle(SnappetColor.textSecondary)
            .accessibilityIdentifier("freeform.watchEndedChip")
    }

    // MARK: - Overview page (page 0)

    /// The leftmost page: editable session title, the elapsed hero, the discipline roll-up, one
    /// tap-to-jump row per exercise (with plan segments), and the big Finish.
    private var overviewPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Session name", text: $session.routineName)
                    .font(.system(size: 18))
                    .submitLabel(.done)
                    .onSubmit { persist(); pushLiveActivity() }
                    .accessibilityIdentifier("freeform.sessionTitle")
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .pagerGlass(cornerRadius: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Elapsed").snappetLabel()
                    Text(timerInterval: session.startedAt...Date.distantFuture, countsDown: false)
                        .font(.system(size: 46, weight: .light)).monospacedDigit()
                }
                // Climbing keeps its rich tappable ribbon (→ LiveClimbStatsSheet); other disciplines
                // the lean aggregate line — both re-homed from the old List's docked sections.
                if FreeformClimbStats.hasClimbing(session) {
                    Button { showingClimbStats = true } label: { statsRibbonContent }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .pagerGlass(cornerRadius: 18)
                        .accessibilityIdentifier("freeform.statsRibbon")
                        .accessibilityLabel(statsRibbonAccessibilityLabel)
                } else if let r = disciplineRibbon {
                    HStack(spacing: 12) {
                        Image(systemName: r.icon).foregroundStyle(SnappetColor.textSecondary)
                        Text(r.text).font(.system(size: 14)).monospacedDigit()
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .pagerGlass(cornerRadius: 18)
                    .accessibilityIdentifier("freeform.disciplineRibbon")
                }
                if session.exercises.isEmpty {
                    Text("Swipe left to add your first exercise →")
                        .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(session.exercises) { ex in overviewRow(ex) }
                }
                if session.exercises.contains(where: { $0.discipline == .racket }) {
                    // TtSessionHub: "Your videos" from the session, and the hub's footnote (prompt 249).
                    Button { racketVideos = RacketVideosTarget(start: .videos) } label: {
                        Label("Your videos", systemImage: "film.stack").frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.plain)
                    .pagerOutline()
                    .accessibilityIdentifier("racket.hub.videos")
                    Text(RacketGameCopy.hubFootnote)
                        .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("racket.hub.footnote")
                }
                if session.exercises.count > 1 || session.routineID != nil, !session.exercises.isEmpty {
                    // Order & sets (prompt 343): reorder what's left and change set counts in one list.
                    pagerGhostButton("Order & sets", symbol: "arrow.up.arrow.down") { quickEditing = true }
                        .accessibilityIdentifier("freeform.editOrder")
                }
                Button { finishTapped() } label: {
                    Text("Finish workout").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .accessibilityIdentifier("freeform.finishSession")
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    /// One overview row: discipline tile · name + metric line · plan segments (or a chevron).
    /// Tapping jumps the pager to that exercise's page.
    private func overviewRow(_ ex: SessionExercise) -> some View {
        Button { withAnimation { page = .exercise(ex.id) } } label: {
            HStack(spacing: 11) {
                Image(systemName: ex.discipline == .climb ? ex.climbType.symbol : ex.racketSport?.symbol ?? ex.discipline.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(SnappetColor.ink)
                    .frame(width: 34, height: 34)
                    .background(SnappetColor.surfaceMuted,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(ex.isRacketMatch ? RacketStats.matchRowTitle(ex) : resolver.name(for: ex.exerciseId, override: ex.displayName))
                        .font(.system(size: 15, weight: .medium)).lineLimit(1)
                        .foregroundStyle(SnappetColor.ink)
                    Text(overviewMetrics(ex))
                        .font(SnappetType.label).monospacedDigit()
                        .foregroundStyle(SnappetColor.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let plan = QuickSessionPager.planState(for: ex),
                   let planned = plan.planned, planned > 0 {
                    PlanSegmentsView(done: plan.done, planned: planned)
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SnappetColor.textTertiary)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pagerGlass(cornerRadius: 20)
        .accessibilityIdentifier("freeform.overviewRow")
    }

    /// The overview row's one-line roll-up, per discipline.
    private func overviewMetrics(_ ex: SessionExercise) -> String {
        switch ex.discipline {
        case .climb:
            var parts = [attemptCountLabel(ex)]
            if let status = ex.resolvedClimbStatus { parts.append(ex.climbType.statusLabel(status)) }
            return parts.joined(separator: " · ")
        case .run:
            let meters = RunStats.totalDistanceMeters(ex)
            guard meters > 0 else { return "Not started" }
            var s = SetMeasure.formatDistance(meters, unit: distanceUnit)
            if let pace = RunStats.avgPaceSecPerKm(ex) {
                s += " · " + SetMeasure.formatPace(secPerKm: pace, unit: distanceUnit)
            }
            return s
        case .racket:
            if ex.isRacketDrill { return RacketStats.drillLine(ex) ?? "Not started" }
            let state = ex.racketState
            guard state.playedUnits > 0 || state.end != nil else { return "Not started" }
            return [state.shortResult, RacketStats.unitsLine(ex)].filter { !$0.isEmpty }.joined(separator: " · ")
        case .strength:
            guard let top = StrengthStats.topSet(ex) else { return "Not started" }
            let plan = QuickSessionPager.planState(for: ex)
            let lead = plan?.label() ?? ""
            return "\(lead) · top \(SetMeasure.summary(top, kind: .repsWeight, unit: unit))"
        default:
            guard !ex.sets.isEmpty else { return "Not started" }
            var parts = ["\(ex.sets.count) \(ex.sets.count == 1 ? "set" : "sets")"]
            if let hold = timedHoldTotal(ex) { parts.append(hold) }
            return parts.joined(separator: " · ")
        }
    }

    // MARK: - Exercise pages (prompt 109)

    /// One full-screen page per exercise: header (identity + plan) · the current-effort hero ·
    /// media shelf + record · the ghost ledger. The hero is discipline-specific; everything else
    /// is one shared skeleton.
    private func exercisePage(_ ex: SessionExercise) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader(ex)
                pageHero(ex)
                ExerciseMediaShelf(
                    session: session, exerciseID: ex.id,
                    noun: QuickSessionPager.effortNoun(for: ex),
                    onEdit: { presentStudio($0) },
                    moveTargets: clipMoveTargets(for: ex),
                    moveTargetsLabel: moveTargetsLabel(ex),
                    onReassign: { reassignClip($0, to: $1, set: $2) },
                    onRequestDelete: { pendingClipDeletion = $0 })
                // The binding is scoped to THIS exercise's queue so the clip's owner is captured
                // when the recorder is presented, not when the async save lands (#273).
                // Recording IS the effort (prompt 195): "Record a set / an attempt" → the camera's "Stop & log set" /
                // "Stop attempt" logs it with the clip (a climb asks how it went). Done without logging leaves the clip
                // on the exercise for its next logged set (prompt 191); a set logged meanwhile (the watch) ends it.
                if ex.discipline == .racket {
                    // Prompt 244: a match / drill set to record everything (or not to film) has its own control.
                    racketRecordingControl(ex)
                } else {
                recordButton(ex, idPrefix: "freeform.page")
                }
                ghostLedger(ex)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    /// "Record a set / an attempt / a leg": the camera whose "Stop & log" logs the effort with its clip. One
    /// button for the pager's page and for focus mode (prompt 348), so both film and log the same way; they
    /// share the per-exercise clip queue. `blockedNotice` is focus mode's "the timer is running".
    private func recordButton(_ ex: SessionExercise, idPrefix: String,
                              blockedNotice: (() -> String?)? = nil) -> some View {
        let noun = QuickSessionPager.effortNoun(for: ex)
        return RecordClipButton(
            recordedClips: Binding(get: { pageClips[ex.id] ?? [] }, set: { pageClips[ex.id] = $0 }),
            savingClip: $savingPageClip,
            idPrefix: idPrefix,
            attachNoun: noun,
            title: QuickSessionPager.recordTitle(for: ex),
            context: CameraContext(title: resolver.name(for: ex.exerciseId, override: ex.displayName),
                                   detail: "\(noun) \(ex.sets.count + 1)",
                                   logLabel: ex.discipline == .climb ? "Stop attempt" : "Stop & log \(noun)",
                                   loggedCount: ex.sets.count,
                                   // A timed drill: the camera times the set while it records (prompt 350).
                                   setTimer: RecordedSetTimer.plan(for: ex, enabled: recordTimesSet)),
            logAction: { logRecordedEffort(exerciseID: ex.id) },
            blockedNotice: blockedNotice,
            timedLogAction: { logTimedRecording($0, exerciseID: ex.id) },
            onBusyChange: { busy in
                // Only focus mode moves by itself, so only its button is waited for.
                guard focusOn else { return }
                if busy { recordBusy.insert(ex.id) } else { recordBusy.remove(ex.id) }
            })
    }

    private func moveTargetsLabel(_ ex: SessionExercise) -> String {
        switch ex.discipline {
        case .climb: return "Move to attempt…"
        case .run:   return "Move to leg…"
        default:     return "Move to set…"
        }
    }

    /// The page header: discipline tag · name (+ ⓘ guide for catalog exercises, swatch/location
    /// for climbs) · the ⋯ menu · the plan row (or the climb's status line).
    @ViewBuilder
    private func pageHeader(_ ex: SessionExercise) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ex.discipline == .climb
                     ? "\(ex.climbType.label) · \(ex.gym?.isEmpty == false ? ex.gym! : "Climb")"
                     : ex.discipline == .racket ? racketTag(ex) : ex.discipline.label)
                    .snappetLabel()
                Spacer()
                pageMenu(ex)
            }
            HStack(spacing: 8) {
                Text(ex.isRacketMatch ? ex.racketMatchTitle : resolver.name(for: ex.exerciseId, override: ex.displayName))
                    .font(.system(size: 22, weight: .semibold)).lineLimit(2)
                    .accessibilityIdentifier(nameIdentifier(ex))
                if ex.discipline == .climb { colorSwatch(ex) }
                if ex.discipline == .strength, let catalog = resolver.exercise(id: ex.exerciseId) {
                    Button { guideFor = GuideTarget(exercise: catalog) } label: {
                        Image(systemName: "info.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("freeform.guide")
                    .accessibilityLabel("How to")
                }
                Spacer(minLength: 0)
            }
            if ex.discipline == .climb {
                climbLocationLine(ex)
                HStack(spacing: 8) {
                    statusBadge(ex)
                    Text(attemptCountLabel(ex)).font(.caption).foregroundStyle(.secondary)
                    if let time = climbTimeOnWall(ex) {
                        Text("· \(time)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if ex.isRacketMatch {
                if let event = ex.racketEvent, !event.isEmpty {
                    Label(event, systemImage: "trophy").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                planRow(ex)
            }
            if let key = activityIdentity?.key(for: ex), let count = pastClipCounts[key], count > 0 {
                PastClipsChip(count: count) {
                    pastClipsFor = ActivityClipsTarget(key: key,
                                                       title: resolver.name(for: ex.exerciseId, override: ex.displayName))
                }
            }
        }
    }

    /// The per-discipline name identifier the UITests already query.
    private func nameIdentifier(_ ex: SessionExercise) -> String {
        switch ex.discipline {
        case .climb: return "freeform.climbName"
        case .timed, .dance, .other: return "freeform.timedName"
        default: return "freeform.entityName"
        }
    }

    /// The ⋯ menu per discipline — same items/ids as the old card headers.
    @ViewBuilder
    private func pageMenu(_ ex: SessionExercise) -> some View {
        switch ex.discipline {
        case .climb:
            Menu {
                climbMenuContent(ex)
            } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                .accessibilityIdentifier("freeform.climbMenu")
                .accessibilityLabel("Climb options")
        case .strength:
            Menu {
                Button {
                    let pf = prefills[ex.exerciseId]
                    editingStrength = EditStrengthTarget(
                        exerciseID: ex.id,
                        catalogName: resolver.name(for: ex.exerciseId),
                        initial: AddStrengthParams(from: ex),
                        lastReps: pf?.reps, lastWeight: pf?.weight, lastUnit: pf?.unit)
                } label: {
                    Label("Edit details", systemImage: "pencil")
                }
                .accessibilityIdentifier("freeform.editEntity")
                Button(role: .destructive) { requestRemoval(ex) } label: {
                    Label("Remove exercise", systemImage: "trash")
                }
            } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                .accessibilityIdentifier("freeform.entityMenu")
                .accessibilityLabel("Exercise options")
        case .racket:
            Menu { racketMenuContent(ex) } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                .accessibilityIdentifier("freeform.entityMenu")
                .accessibilityLabel(ex.isRacketMatch ? "Match options" : "Drill options")
        default:
            Menu {
                Button(role: .destructive) { requestRemoval(ex) } label: {
                    Label("Remove exercise", systemImage: "trash")
                }
            } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                .accessibilityIdentifier("freeform.entityMenu")
                .accessibilityLabel("Exercise options")
        }
    }

    /// The plan row: segments + the tappable "set N of M ✎" label → the plan editor.
    private func planRow(_ ex: SessionExercise) -> some View {
        let plan = QuickSessionPager.planState(for: ex)
            ?? QuickSessionPager.PlanState(done: ex.completedSetCount, planned: nil)
        return HStack(spacing: 8) {
            if let planned = plan.planned, planned > 0 {
                PlanSegmentsView(done: plan.done, planned: planned)
            }
            Button { planEditing = PlanEditTarget(exerciseID: ex.id) } label: {
                HStack(spacing: 3) {
                    Text(plan.label(noun: QuickSessionPager.effortNoun(for: ex)))
                    Image(systemName: "pencil").font(.system(size: 9))
                }
                .font(SnappetType.label)
                .foregroundStyle(plan.isComplete ? SnappetColor.perfFresh : SnappetColor.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("freeform.planEdit")
            .accessibilityLabel("Edit planned \(QuickSessionPager.effortNoun(for: ex)) count")
            Spacer(minLength: 0)
        }
    }

    // MARK: - Discipline heroes

    /// Route the page's hero by discipline; a running rest morphs any plannable hero into the rest
    /// ring, and a met plan into the done-nudge.
    @ViewBuilder
    private func pageHero(_ ex: SessionExercise) -> some View {
        switch ex.discipline {
        case .strength: strengthHero(ex)
        case .climb:    climbHero(ex)
        case .run:      runHero(ex)
        case .timed, .dance, .other: timedHero(ex)
        case .racket:   racketHero(ex)
        }
    }

    @ViewBuilder
    private func strengthHero(_ ex: SessionExercise) -> some View {
        if restRunning, restExerciseID == ex.id {
            restHero(ex)
        } else if let plan = QuickSessionPager.planState(for: ex), plan.isComplete {
            planCompleteNudge(ex, plan: plan)
        } else {
            let seed = quickAddSeed(for: ex)
            let plan = QuickSessionPager.planState(for: ex)
            StrengthHeroCard(
                setLabel: heroSetLabel(done: ex.completedSetCount, planned: plan?.planned),
                reps: seed.reps, weight: seed.weight, unit: seed.unit, hint: seed.hint,
                onLog: { appendLog($0, toExerciseID: ex.id) },
                onTime: { reps, weight, unitSel in
                    timingSetFor = TimedSetTarget(exerciseID: ex.id, reps: reps,
                                                  weight: weight, unit: unitSel)
                },
                onLogDifferent: {
                    logging = LogTarget(exerciseID: ex.id, kind: .repsWeight, exerciseId: ex.exerciseId)
                })
                // Re-seed the steppers to the latest set after each log/delete (the QuickAddRow rule).
                .id("hero-\(ex.id)-\(ex.sets.count)")
            if let last = ex.sets.last {
                repeatButton(ex, last: last, kind: .repsWeight)
            }
        }
    }

    private func climbHero(_ ex: SessionExercise) -> some View {
        VStack(spacing: 12) {
            pageGradePill(ex)
            Text("Attempt #\(ex.sets.count + 1)").snappetLabel()
            OutcomeGridView(type: ex.climbType) { status in
                logAttempt(toExerciseID: ex.id, status: status, durationSec: nil)
            }
            HStack(spacing: 8) {
                pagerGhostButton("Timed attempt", symbol: "stopwatch") {
                    timingAttemptFor = TimedAttemptTarget(exerciseID: ex.id, type: ex.climbType)
                }
                .accessibilityIdentifier("freeform.timedAttempt")
                if let last = ex.sets.last {
                    pagerGhostButton("Repeat last", symbol: "arrow.clockwise") {
                        appendLog(SetMeasure.duplicate(last), toExerciseID: ex.id)
                    }
                    .accessibilityIdentifier("freeform.repeatSet")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func timedHero(_ ex: SessionExercise) -> some View {
        if restRunning, restExerciseID == ex.id {
            restHero(ex)
        } else if let plan = QuickSessionPager.planState(for: ex), plan.isComplete {
            planCompleteNudge(ex, plan: plan)
        } else {
            let structured = ex.timedSpec?.mode.isStructured == true
            VStack(spacing: 12) {
                if let spec = ex.timedSpec {
                    HStack(spacing: 6) {
                        Image(systemName: "timer").font(.caption)
                        Text(spec.summary).font(SnappetType.label)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .pagerGlass(cornerRadius: 999)
                }
                Text(heroSetLabel(done: ex.completedSetCount,
                                  planned: QuickSessionPager.planState(for: ex)?.planned,
                                  noun: QuickSessionPager.effortNoun(for: ex)))
                    .snappetLabel()
                if structured {
                    // Structured specs run the full-cover interval runner.
                    Button {
                        if let spec = ex.timedSpec {
                            runningInterval = IntervalRunTarget(
                                exerciseID: ex.id, spec: spec,
                                name: resolver.name(for: ex.exerciseId, override: ex.displayName))
                        }
                    } label: {
                        Label("Start intervals", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(SnappetWidePrimaryStyle())
                    .accessibilityIdentifier("freeform.addSet")
                } else {
                    // A simple hold / open effort: the full-screen timer is the main way in (prompt 342 — it
                    // was the stopwatch inside the half-height sheet). "Add set" keeps that sheet for typing
                    // a time by hand.
                    Button {
                        holdTimerFor = HoldTimerTarget(exerciseID: ex.id)
                    } label: {
                        Label("Start timer", systemImage: "timer")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(SnappetWidePrimaryStyle())
                    .accessibilityIdentifier("freeform.startTimer")
                    pagerGhostButton("Add set", symbol: "plus.circle") {
                        logging = LogTarget(exerciseID: ex.id, kind: .duration,
                                            exerciseId: ex.exerciseId, timedSpec: ex.timedSpec)
                    }
                    .accessibilityIdentifier("freeform.addSet")
                }
                if let last = ex.sets.last {
                    repeatButton(ex, last: last, kind: .duration)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func runHero(_ ex: SessionExercise) -> some View {
        if restRunning, restExerciseID == ex.id {
            restHero(ex)
        } else if let plan = QuickSessionPager.planState(for: ex), plan.isComplete {
            planCompleteNudge(ex, plan: plan)
        } else {
            VStack(spacing: 12) {
                Text(heroSetLabel(done: ex.completedSetCount,
                                  planned: QuickSessionPager.planState(for: ex)?.planned,
                                  noun: "leg"))
                    .snappetLabel()
                HStack(spacing: 10) {
                    runStat("Distance",
                            RunStats.totalDistanceMeters(ex) > 0
                                ? SetMeasure.formatDistance(RunStats.totalDistanceMeters(ex), unit: distanceUnit)
                                : "—")
                    runStat("Pace",
                            RunStats.avgPaceSecPerKm(ex).map {
                                SetMeasure.formatPace(secPerKm: $0, unit: distanceUnit)
                            } ?? "—")
                }
                Button { loggingRunLeg = RunLegTarget(exerciseID: ex.id) } label: {
                    Label("Log leg \(ex.sets.count + 1)", systemImage: "plus.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .accessibilityIdentifier("freeform.logLeg")
            }
        }
    }

    private func runStat(_ caption: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption).snappetLabel()
            Text(value)
                .font(.system(size: 26, weight: .light)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .pagerGlass(cornerRadius: 18)
    }

    /// "Set 3" / "Set 3 of 5" — the hero's current-effort label (sentence case since prompt 223).
    private func heroSetLabel(done: Int, planned: Int?, noun: String = "set") -> String {
        let n = noun.prefix(1).uppercased() + noun.dropFirst()
        if let planned, planned > 0 { return "\(n) \(min(done + 1, planned)) of \(planned)" }
        return "\(n) \(done + 1)"
    }

    /// The plan-met state: summary card + advance CTA (+1 extra set bumps the plan back open).
    private func planCompleteNudge(_ ex: SessionExercise,
                                   plan: QuickSessionPager.PlanState) -> some View {
        let nextID = QuickSessionPager.nextIncomplete(after: ex.id, in: session.exercises)
        let nextName = nextID
            .flatMap { nid in session.exercises.first { $0.id == nid } }
            .map { resolver.name(for: $0.exerciseId, override: $0.displayName) }
        return PlanCompleteNudge(
            headline: "Plan complete — \(plan.planned ?? plan.done) \(QuickSessionPager.effortNoun(for: ex))s",
            sublabel: heroSummaryLine(ex),
            nextTitle: nextName.map { "Next: \($0) →" } ?? "Finish workout",
            onNext: {
                // In focus mode by the same way out as ‹ › and Finish: a filmed set may still be being saved.
                if focusOn {
                    leaveFocusDrill(nextID.map { FocusLeave.Destination.step($0) } ?? .finish)
                } else if let nextID {
                    withAnimation { page = .exercise(nextID) }
                } else {
                    finishTapped()
                }
            },
            onExtraSet: { setPlan(ex.id, (ex.plannedSets ?? plan.done) + 1) })
    }

    /// The nudge's one-line best ("Best: 8 × 65 kg" / total hold / total distance).
    private func heroSummaryLine(_ ex: SessionExercise) -> String? {
        switch ex.discipline {
        case .strength:
            return StrengthStats.topSet(ex).map {
                "Best: \(SetMeasure.summary($0, kind: .repsWeight, unit: unit))"
            }
        case .run:
            let meters = RunStats.totalDistanceMeters(ex)
            return meters > 0 ? "Total: \(SetMeasure.formatDistance(meters, unit: distanceUnit))" : nil
        default:
            return timedHoldTotal(ex).map { "Total hold: \($0)" }
        }
    }

    private func restHero(_ ex: SessionExercise) -> some View {
        let seed = quickAddSeed(for: ex)
        let nextUp: String? = ex.kind == .repsWeight
            ? "Up next: \(seed.reps) × \(seed.weight > 0 ? "\(SetMeasure.formatWeight(seed.weight)) \(seed.unit.display)" : "body") prefilled"
            : nil
        return RestHeroView(
            remaining: restTimer.reading.remaining ?? 0,
            total: restTotalSec,
            done: restTimer.reading.reachedZero,
            nextUpText: nextUp,
            // Focus mode: the rest ring is the size of the hold timer's, so the screen does not jump (prompt 347).
            ringSize: RestRing.size(focusOn: focusOn),
            onMinus: { adjustRest(by: -RestTimerDefaults.stepSeconds) },
            onPlus: { adjustRest(by: RestTimerDefaults.stepSeconds) },
            onSkip: { dismissRest() })
    }

    /// The big grade pill on the climb page (the caption-sized `freeform.gradePill` grown to hero).
    private func pageGradePill(_ ex: SessionExercise) -> some View {
        // A light number on a neutral tile (prompt 223 — was a Kilter-amber / blue fill).
        Text(ex.climbGradeLabel ?? "—")
            .font(.system(size: 28, weight: .light))
            .foregroundStyle(SnappetColor.ink)
            .padding(.horizontal, 18).padding(.vertical, 6)
            .background(SnappetColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SnappetColor.hairline))
            .accessibilityIdentifier("freeform.gradePill")
    }

    private func repeatButton(_ ex: SessionExercise, last: SetLog, kind: SetKind) -> some View {
        pagerGhostButton(FreeformSummary.repeatLabel(for: last, kind: kind, unit: unit),
                         symbol: "arrow.clockwise") {
            repeatLastSet(ex)
        }
        .accessibilityIdentifier("freeform.repeatSet")
    }

    private func pagerGhostButton(_ title: String, symbol: String,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14))
                .frame(maxWidth: .infinity, minHeight: 42)
                .pagerOutline()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Ghost ledger + drawer rows

    private func ghostLedger(_ ex: SessionExercise) -> some View {
        let noun = QuickSessionPager.effortNoun(for: ex)
        return GhostLedgerView(
            title: "Previous \(noun)s",
            items: ex.sets.enumerated().map { i, set in
                .init(id: i, text: ledgerText(set, ex: ex), done: set.completedAt != nil)
            },
            onHistory: { historyFor = HistoryTarget(exerciseID: ex.id) })
    }

    /// One set's compact ledger text, per discipline (the row formats the old cards used).
    private func ledgerText(_ set: SetLog, ex: SessionExercise) -> String {
        switch ex.discipline {
        case .climb:    return SetMeasure.attemptRow(set, type: ex.climbType)
        case .run:      return SetMeasure.runSummary(set, unit: distanceUnit)
        case .strength: return SetMeasure.summary(set, kind: .repsWeight, unit: unit)
        case .racket:
            if ex.isRacketDrill { return RacketStats.blockLine(set, measure: ex.drillMeasure) }
            return set.racketScoreState?.label ?? "—"
        default:        return SetMeasure.summary(set, kind: .duration, unit: unit)
        }
    }

    private func drawerRows(_ ex: SessionExercise) -> [HistoryDrawerView.Row] {
        let previous = QuickSessionPager.lastSessionSets(
            exerciseId: ex.exerciseId, displayName: ex.displayName, history: history) ?? []
        let deltas = QuickSessionPager.deltas(current: ex.sets, previous: previous, kind: ex.kind)
        return ex.sets.enumerated().map { i, set in
            // A racket game / block with video can't be swiped away here (prompt 263, F3): the row says why.
            .init(id: i, summary: ledgerText(set, ex: ex), delta: deltas[i],
                  deleteReason: RacketLiveDrawer.deleteBlock(ex, index: i))
        }
    }

    // MARK: - Live stats ribbon (Phase 3 — content re-homed onto the overview page)

    /// The dominant non-climbing discipline's aggregate line, or `nil` when nothing's logged yet.
    private var disciplineRibbon: (icon: String, text: String)? {
        switch FreeformSummary.dominant(for: session) {
        case .lifting:
            let sets = session.completedSetCount
            guard sets > 0 else { return nil }
            let vol = WorkoutMath.formatVolume(kg: WorkoutMath.sessionVolumeKg(session), unit: unit)
            return ("scalemass.fill",
                    "\(vol) · \(sets) \(sets == 1 ? "set" : "sets")")
        case .running:
            var meters = 0.0, seconds = 0.0
            for ex in session.exercises where ex.discipline == .run {
                for set in ex.sets where set.completedAt != nil {
                    meters += set.distanceMeters ?? 0; seconds += set.durationSec ?? 0
                }
            }
            guard meters > 0 else { return nil }
            let pace = seconds > 0
                ? " · " + SetMeasure.formatPace(secPerKm: seconds / (meters / 1000), unit: distanceUnit) : ""
            return ("figure.run",
                    SetMeasure.formatDistance(meters, unit: distanceUnit) + pace)
        case .timed:
            let tut = FreeformSummary.holdTimeSeconds(session)
            guard tut > 0 else { return nil }
            let sets = session.completedSetCount
            return ("timer",
                    "TUT \(SetMeasure.formatDuration(tut)) · \(sets) \(sets == 1 ? "set" : "sets")")
        case .racket:
            guard let sum = RacketStats.summary(session.exercises) else { return nil }
            var parts: [String] = []
            if sum.matches > 0 { parts.append(sum.record.label) }
            if sum.units > 0 { parts.append("\(sum.units) \(sum.sport?.usesSets == true ? "sets" : "games")") }
            if sum.drills > 0 { parts.append("\(sum.drills) \(sum.drills == 1 ? "drill" : "drills")") }
            return parts.isEmpty ? nil : ("tennis.racket", parts.joined(separator: " · "))
        default:
            return nil   // climbing has its own ribbon; dance/other rely on the command-bar duration
        }
    }

    private var statsRibbonContent: some View {
        let s = climbStats
        let sends = s?.sends ?? 0
        return HStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis").foregroundStyle(SnappetColor.textSecondary)
            VStack(alignment: .leading, spacing: 4) {
                if sends == 0 {
                    // Pre-send teaching variant: there's logged climbing but no send yet.
                    Text("Send one to start your pyramid")
                        .font(.subheadline.weight(.medium))
                } else {
                    HStack(spacing: 8) {
                        Text("\(sends) \(sends == 1 ? "send" : "sends")")
                            .font(.system(size: 15, weight: .medium).monospacedDigit())
                        if let hardest = s?.hardestSendGrade {
                            Text("· hardest \(hardest)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if let s, !s.pyramid.isEmpty { miniPyramid(s.pyramid) }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    /// A compact inline pyramid: a tiny bar per grade (height ∝ sends), easiest→hardest. Purely a
    /// glanceable teaser of the full pyramid in the sheet.
    private func miniPyramid(_ pyramid: [KilterSessionStats.GradeCount]) -> some View {
        let maxSends = max(1, pyramid.map(\.sends).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(pyramid) { g in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(SnappetColor.brand)
                        .frame(width: 10, height: 6 + 18 * CGFloat(g.sends) / CGFloat(maxSends))
                    Text(g.gradeLabel)
                        .font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var statsRibbonAccessibilityLabel: String {
        let sends = climbStats?.sends ?? 0
        guard sends > 0 else { return "Climbing stats. Send a climb to start your pyramid." }
        var label = "Climbing stats. \(sends) \(sends == 1 ? "send" : "sends")"
        if let hardest = climbStats?.hardestSendGrade { label += ", hardest \(hardest)" }
        return label
    }

    /// The transient at-logging milestone banner (Phase 3 §3) — a glass headline pinned to the top of
    /// the logbook for a few seconds after a genuine new best. The `CelebrationBurst`/haptic fire via
    /// the screen-level `.celebrates(on:)`; this is just the text. Reduce Motion → static (no burst).
    @ViewBuilder
    private var milestoneBanner: some View {
        if let headline = liveMilestoneHeadline {
            HStack(spacing: 8) {
                Image(systemName: "trophy.fill").foregroundStyle(SnappetColor.brand)
                Text(headline).font(.headline)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(SnappetColor.brand.opacity(0.45)))
            .padding(.top, 8)
            .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("freeform.liveMilestone")
        }
    }

    /// Seed values for an exercise's inline quick-add (§B). The weight AND its unit come from the SAME
    /// source (this session's last set, else the cross-session prefill, else bodyweight) so the pair
    /// never crosses — e.g. a prefill weight recorded in lb is never shown beside this session's kg.
    private func quickAddSeed(for ex: SessionExercise) -> (reps: Int, weight: Double, unit: WeightUnit, hint: String?) {
        let last = ex.sets.last
        let pf = prefills[ex.exerciseId]
        // A ramped block (prompt 344): each set is seeded with its share of the target weight — warm-up
        // first, the target on the last — instead of repeating the previous set.
        if ex.rampSets == true, let top = ex.targetWeight, top > 0,
           let planned = QuickSessionPager.plannedCount(for: ex), planned > 1 {
            let rampUnit = ex.targetWeightUnit ?? unit
            let step = WeightEntry.step(stored: UserDefaults.standard.double(forKey: WeightEntry.stepKey(for: rampUnit)),
                                        unit: rampUnit)
            let index = ex.completedSetCount
            let weight = SetProgression.rampedWeight(top: top, index: index, sets: planned, step: step)
            let hint = SetProgression.rampHint(
                index: index, sets: planned,
                value: "\(SetMeasure.formatWeight(weight)) \(rampUnit.display)",
                top: "\(SetMeasure.formatWeight(top)) \(rampUnit.display)")
            return (Int(ex.targetReps) ?? last?.actualReps ?? pf?.reps ?? 8, weight, rampUnit, hint)
        }
        // Fall back to the exercise's default prescription (target*, set via "Edit details") before the
        // hardcoded default — so the hybrid-add default seeds the first set (Workout-Type Parity polish).
        let targetReps = Int(ex.targetReps)
        let reps = last?.actualReps ?? pf?.reps ?? targetReps ?? 8
        let hint = last == nil ? pf?.hint : nil
        if let w = last?.actualWeight {
            return (reps, w, last?.weightUnit ?? unit, hint)
        } else if let w = pf?.weight {
            return (reps, w, pf?.unit ?? unit, hint)
        } else if let w = ex.targetWeight, w > 0 {
            return (reps, w, ex.targetWeightUnit ?? unit, hint)
        }
        return (reps, 0, last?.weightUnit ?? pf?.unit ?? ex.targetWeightUnit ?? unit, hint)
    }

    /// Total logged hold time across this timed exercise's sets — the timed analogue of time-on-climb.
    private func timedHoldTotal(_ ex: SessionExercise) -> String? {
        let total = ex.sets.compactMap { $0.durationSec }.reduce(0, +)
        return total > 0 ? SetMeasure.formatDuration(total) : nil
    }

    /// The climb header ⋯ menu items (extracted to keep `climbHeader`'s opaque-result type-check fast):
    /// "Edit details" (the only rename path, prompt 09/10) · "Edit all clips" when the climb has video
    /// clips (prompt 10) · "Remove climb".
    @ViewBuilder
    private func climbMenuContent(_ ex: SessionExercise) -> some View {
        // Edit details (prompt 09): open the Add-a-climb sheet PREFILLED in edit mode so the
        // type/grade/scale/name/gym/wall/colour can all be changed — and it's now the ONLY way to rename
        // (the header name is a tap-to-expand label, prompt 10).
        Button {
            editingClimb = EditClimbTarget(exerciseID: ex.id, initial: AddClimbParams(from: ex))
        } label: {
            Label("Edit details", systemImage: "pencil")
        }
        .accessibilityIdentifier("freeform.editClimb")
        // Edit all clips (prompt 10): open the shared Studio editor scoped to ALL this climb's attempt
        // video clips together — only when the climb has ≥1 video clip to edit.
        if hasVideoClips(ex) {
            Button {
                presentStudioForClimb(ex)
            } label: {
                Label("Edit all clips", systemImage: "film.stack")
            }
            .accessibilityIdentifier("freeform.editAllClips")
        }
        Button(role: .destructive) { requestRemoval(ex) } label: {
            Label("Remove climb", systemImage: "trash")
        }
    }

    /// A small colour swatch (the climb's hold/tape colour) shown next to the grade pill; hidden when the
    /// climb has no colour tagged. A near-white swatch gets a hairline ring so it reads on the card.
    @ViewBuilder
    private func colorSwatch(_ ex: SessionExercise) -> some View {
        if let c = ex.climbColor {
            Circle()
                .fill(Color(hex: c.hexValue))
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.primary.opacity(c.needsRing ? 0.3 : 0.12), lineWidth: 1))
                .accessibilityIdentifier("freeform.colorSwatch")
                .accessibilityLabel("\(c.label) climb")
        }
    }

    /// The "📍 gym · wall" caption under the climb name; shown only when a gym and/or wall was captured.
    @ViewBuilder
    private func climbLocationLine(_ ex: SessionExercise) -> some View {
        let parts = [ex.gym, ex.wall].compactMap { $0?.isEmpty == false ? $0 : nil }
        if !parts.isEmpty {
            Label(parts.joined(separator: " · "), systemImage: "mappin.and.ellipse")
                .font(.caption2).foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("freeform.climbLocation")
        }
    }


    /// The rolled-up status badge from the climb's resolved (best) outcome, type-relabelled. Hidden
    /// until an attempt is logged.
    @ViewBuilder
    private func statusBadge(_ ex: SessionExercise) -> some View {
        if let status = ex.resolvedClimbStatus {
            // The climb meaning colours shared with Kilter (prompt 223): flash blue-green, sent green, project amber.
            let tint = KilterAscentStyle.color(status)
            let symbol: String = {
                switch status {
                case .flash:   return "bolt.fill"
                case .sent:    return "checkmark.seal.fill"
                case .project: return "hourglass"
                case .attempt: return "circle"
                }
            }()
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(ex.climbType.statusLabel(status))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .accessibilityIdentifier("freeform.climbStatus")
        }
    }

    private func attemptCountLabel(_ ex: SessionExercise) -> String {
        let n = ex.sets.count
        return n == 1 ? "1 attempt" : "\(n) attempts"
    }

    /// Total time-on-climb = span of the attempt completion stamps (first→last), or `nil` when there
    /// aren't two stamps to span. Mirrors the `FreeformClimbStats` time-on-climb convention (Phase 3).
    private func climbTimeOnWall(_ ex: SessionExercise) -> String? {
        let stamps = ex.sets.compactMap(\.completedAt).sorted()
        guard let first = stamps.first, let last = stamps.last, last > first else { return nil }
        return SetMeasure.formatDuration(last.timeIntervalSince(first))
    }

    // MARK: - Racket sports (prompt 203)

    /// "Table tennis · Match · R16" / "Badminton · Drill".
    private func racketTag(_ ex: SessionExercise) -> String {
        [ex.racketSport?.label ?? "Racket", ex.racketMode.label, ex.isRacketMatch ? ex.racketRound : nil]
            .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    @ViewBuilder
    private func racketHero(_ ex: SessionExercise) -> some View {
        if ex.isRacketMatch {
            RacketMatchHero(
                ex: ex,
                unitStartedAt: racketTimers[ex.id],
                headToHead: RacketStats.headToHead(opponent: ex.opponent, sport: ex.racketSport,
                                                   history: history, including: [ex]),
                clipUnits: Set(mediaRows(assignedTo: ex.id).compactMap(\.assignedSetIndex)),
                onStartUnit: {
                    racketTimers[ex.id] = .now
                    if racketWatch?.exerciseID == ex.id { racketWatch?.startedOnPhone(at: .now) }
                    Haptics.tap()
                },
                onEndUnit: {
                    let duration = racketTimers[ex.id].map { Date.now.timeIntervalSince($0) }
                    racketScoring = RacketScoreTarget(exerciseID: ex.id, unitIndex: ex.sets.count, durationSec: duration)
                },
                onEditUnit: { i in
                    racketScoring = RacketScoreTarget(exerciseID: ex.id, unitIndex: i, durationSec: nil)
                },
                onNextMatch: {
                    racketSetup = RacketSetupTarget(start: .nextMatch(RacketMatchParams(from: ex).next()))
                },
                onFinish: { withAnimation { page = .overview } })
        } else {
            let previous = QuickSessionPager.lastSessionSets(exerciseId: ex.exerciseId, displayName: ex.displayName,
                                                             history: history)
            let lastAcc = previous.flatMap { sets -> Double? in
                let made = sets.compactMap(\.drillMade).reduce(0, +), tried = sets.compactMap(\.drillTried).reduce(0, +)
                return RacketScoring.accuracy(made: made, tried: tried)
            }
            RacketDrillHero(
                ex: ex,
                seed: ex.sets.last ?? previous?.last,
                lastTimeAccuracy: lastAcc,
                blockStartedAt: racketTimers[ex.id],
                onLog: { log in
                    racketTimers[ex.id] = nil
                    appendLog(log, toExerciseID: ex.id)
                },
                onToggleTimer: { racketTimers[ex.id] = racketTimers[ex.id] == nil ? .now : nil })
                // Re-seed the steppers from the latest block after each log (the strength hero's rule).
                .id("drill-\(ex.id)-\(ex.sets.count)")
        }
    }

    @ViewBuilder
    private func racketMenuContent(_ ex: SessionExercise) -> some View {
        if ex.isRacketMatch {
            Button {
                racketSetup = RacketSetupTarget(start: .editMatch(RacketMatchParams(from: ex)), editingExerciseID: ex.id)
            } label: { Label("Match details", systemImage: "pencil") }
                .accessibilityIdentifier("racket.editMatch")
            Menu {
                ForEach(RacketMatchEnd.allCases, id: \.self) { end in
                    Button(end.label) { setRacketEnd(ex.id, end) }
                }
                if ex.racketEnd != nil {
                    Button("Played out (clear)") { setRacketEnd(ex.id, nil) }
                }
            } label: { Label("Retired / walkover", systemImage: "flag") }
        }
        Button(role: .destructive) { requestRemoval(ex) } label: {
            Label(ex.isRacketMatch ? "Remove match" : "Remove drill", systemImage: "trash")
        }
    }

    private func openRacketSetup() {
        racketSetup = RacketSetupTarget(start: .new(lastSport: RacketSport(rawValue: lastRacketSportRaw),
                                                    lastMode: RacketMode(rawValue: lastRacketModeRaw)))
    }

    /// Create a match entity: the sport's shared activity id + name, the match identity from the sheet.
    /// `start`: the Match board's "Set up camera" (→ Camera → Warmup) / "Play without video" (→ ScoreOnly), prompt 249.
    private func addRacketMatch(_ params: RacketMatchParams, start: RacketMatchStartAction? = nil) {
        var entity = SessionExercise(
            exerciseId: RacketStats.matchExerciseId(params.sport), targetSets: 0, targetReps: "",
            targetRestSeconds: 0, sets: [], displayName: RacketStats.matchActivityName(params.sport),
            kindRaw: SetKind.duration.rawValue)
        entity.disciplineRaw = WorkoutDiscipline.racket.rawValue
        params.apply(to: &entity)
        RacketStats.applyMatchIdentity(&entity)   // a partner files it under doubles
        session.exercises.append(entity)
        // A tournament day reads as its event (an untouched "Quick session" title only).
        if let event = entity.racketEvent, SessionToRoutine.isGenericName(session.routineName) {
            session.routineName = event
        }
        lastRacketSportRaw = params.sport.rawValue
        lastRacketModeRaw = RacketMode.match.rawValue
        persist()
        pushLiveActivity()
        if let start {
            let id = entity.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation { page = .exercise(id) }
                racketGameFor = RacketGameCoverTarget(exerciseID: id, start: start == .setUpCamera ? .camera : .scoreOnly)
            }
        } else if params.recording == .everything {
            openRacketStorage(entity.id, mode: .match)
        }
    }

    /// Warmup's "How to record this match" (prompt 249).
    private func setRacketRecording(_ exID: UUID, _ mode: RacketRecordingMode) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].racketRecordingRaw = mode == .byUnit ? nil : mode.rawValue
        persist()
    }

    /// Warmup's "Who serves first?" (prompt 249) and, in doubles, "Who serves first for us?" (prompt 252).
    private func setRacketFirstServer(_ exID: UUID, _ side: RacketServe.Side?, ours: RacketDoublesServe.Player?) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].racketFirstServerRaw = side?.rawValue
        session.exercises[idx].racketOurFirstServerRaw = session.exercises[idx].isDoubles ? ours?.rawValue : nil
        persist()
    }

    private func updateRacketMatch(_ exID: UUID, _ params: RacketMatchParams) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        params.apply(to: &session.exercises[idx])
        RacketStats.applyMatchIdentity(&session.exercises[idx])
        persist()
        pushLiveActivity()
    }

    private func addRacketDrill(sport: RacketSport, name: String, measure: RacketDrillMeasure, plan: RacketDrillPlan) {
        var entity = SessionExercise(
            exerciseId: RacketStats.drillExerciseId(sport), targetSets: 0, targetReps: "",
            targetRestSeconds: 0, sets: [], displayName: name, kindRaw: SetKind.duration.rawValue)
        entity.disciplineRaw = WorkoutDiscipline.racket.rawValue
        entity.racketSportRaw = sport.rawValue
        entity.racketModeRaw = RacketMode.drill.rawValue
        entity.drillMeasureRaw = measure.rawValue
        plan.apply(to: &entity)   // blocks × length, rest, auto-start, countdown, recording, details (prompts 244, 250)
        session.exercises.append(entity)
        lastRacketSportRaw = sport.rawValue
        lastRacketModeRaw = RacketMode.drill.rawValue
        persist()
        pushLiveActivity()
        // Setup → Storage → Camera (everything) or Setup → Camera / the countdown (prompt 250).
        if plan.recording == .everything {
            openRacketStorage(entity.id, mode: .drill)
        } else {
            let id = entity.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation { page = .exercise(id) }
                racketDrillFor = RacketDrillCoverTarget(exerciseID: id)
            }
        }
    }

    /// Setup → Storage (PracticeSetup "Set up camera", Warmup "Everything, split later"): recording everything goes
    /// straight to the storage check once the setup sheet has gone.
    private func openRacketStorage(_ exerciseID: UUID, mode: RacketMode) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            racketStorageFor = RacketStorageTarget(exerciseID: exerciseID, mode: mode)
        }
    }

    // MARK: - Racket on the Watch, game by game (prompt 245)

    /// The match the Watch scores: the current page's game-by-game (or unfilmed) match, while no recording screen is up.
    private var racketWatchMatchID: UUID? {
        guard case .exercise(let id) = page, racketRecordingFor == nil, racketGameFor == nil,
              let ex = session.exercises.first(where: { $0.id == id }),
              ex.isRacketMatch, ex.racketRecording != .everything else { return nil }
        return id
    }

    private var racketWatchUnitCount: Int {
        racketWatch.flatMap { w in session.exercises.first { $0.id == w.exerciseID }?.sets.count } ?? 0
    }

    private var racketWatchState: RacketWatchState? {
        guard let w = racketWatch, let ex = session.exercises.first(where: { $0.id == w.exerciseID }) else { return nil }
        return w.state(context: RacketWatchContext(ex))
    }

    /// The page changed: hand the Watch to the new match (or give it back its usual face).
    private func syncRacketWatch(from old: UUID?, to new: UUID?) {
        if let old, old != new { RacketWatchRelay.shared.detach(old) }
        guard let new, RacketWatchRelay.shared.isAvailable,
              let ex = session.exercises.first(where: { $0.id == new }) else { racketWatch = nil; return }
        if racketWatch?.exerciseID == new { return }
        let relay = RacketWatchRelay.shared
        relay.attach(new) { command, now in handleRacketWatch(command, now: now) }
        racketWatch = RacketWatchMatch(
            exerciseID: new, unitIndex: ex.sets.count,
            rules: ex.racketLiveRules(unitIndex: ex.sets.count),
            breakSec: RacketWatchMatch.defaultBreakSec(ex.racketSport ?? .tableTennis),
            startedAt: racketTimers[new])
    }

    private func handleRacketWatch(_ command: RacketWatchCommand, now: Date) {
        guard var w = racketWatch else { return }
        let effects = w.apply(command, now: now)
        racketWatch = w
        performRacketWatch(effects, exerciseID: w.exerciseID)
    }

    private func tickRacketWatch() {
        guard var w = racketWatch else { return }
        let effects = w.tick(now: .now)
        guard !effects.isEmpty else { return }
        racketWatch = w
        performRacketWatch(effects, exerciseID: w.exerciseID)
    }

    private func performRacketWatch(_ effects: [RacketWatchMatch.Effect], exerciseID id: UUID) {
        for e in effects {
            switch e {
            case .startUnitTimer(let at):
                racketTimers[id] = at
            case .logUnit(let result, let duration):
                let index = session.exercises.first { $0.id == id }?.sets.count ?? 0
                saveRacketUnit(SetLog(watchResult: result, durationSec: duration),
                               target: RacketScoreTarget(exerciseID: id, unitIndex: index, durationSec: duration))
                racketWatchUnitsChanged(fromWatch: true)
            case .endMatch:
                racketTimers[id] = nil
            }
        }
    }

    /// A unit was logged (on the Watch or with the phone's score sheet): the Watch moves to the next one.
    private func racketWatchUnitsChanged(fromWatch: Bool) {
        guard let w = racketWatch, let ex = session.exercises.first(where: { $0.id == w.exerciseID }) else { return }
        let count = ex.sets.count
        racketWatch?.logged(unitCount: count, rules: ex.racketLiveRules(unitIndex: count),
                            lastLabel: ex.sets.last?.racketScore.map(\.label), decided: ex.racketState.isDecided,
                            fromWatch: fromWatch, now: .now)
    }

    // MARK: - Racket recording (prompt 244)

    /// The page's recording control for a match / drill that records everything or isn't filmed. "Game / block by
    /// block" keeps prompt 203's record button.
    @ViewBuilder
    private func racketRecordingControl(_ ex: SessionExercise) -> some View {
        let mode = ex.racketMode
        let unit = ex.racketFormat.sport.unit
        if mode == .drill {
            racketDrillControl(ex)
        } else if mode == .match && ex.racketRecording != .everything {
            racketMatchControl(ex)
        } else if ex.racketRecording == .off {
            Text(mode == .match ? "Not filming this match. Change it in ⋯ → Match details." : "Not filming this drill.")
                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("racket.recording.offNote")
        } else {
            let log = ex.racketRecordingLog
            // One recording per entry (prompt 263, F1): a second one would replace this one's split, rallies and tags.
            let blocked = RacketRecordingGuard.recordEverythingBlock(ex)
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    racketStorageFor = RacketStorageTarget(exerciseID: ex.id, mode: mode)
                } label: {
                    Label("Record everything", systemImage: "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .disabled(blocked != nil)
                .accessibilityIdentifier("racket.recordEverything")
                if let blocked {
                    Text(blocked)
                        .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("racket.recordEverything.reason")
                }
                Text(log.map { l in
                    mode == .drill ? l.drillSummaryLine
                        : "1 recording · \(RacketClock.elapsed(l.recordedSec(now: l.endedAt ?? .now))) · \(l.userMarkCount) marks"
                } ?? RacketRecordingMode.everything.helper(for: mode, unit: unit))
                    .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("racket.recording.line")
                if log != nil {
                    // Your videos (prompt 246): split, play, mark and tag.
                    Button { racketVideos = RacketVideosTarget(start: .videos) } label: {
                        Label("Your videos", systemImage: "film.stack").frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.plain)
                    .pagerOutline()
                    .accessibilityIdentifier("racket.yourVideos")
                }
                // "What works for <sport>" (TtCapabilities, prompt 248).
                Button("What works for \(ex.racketFormat.sport.label.lowercased())") {
                    racketVideos = RacketVideosTarget(start: .capabilities(ex.racketFormat.sport))
                }
                .font(SnappetType.detail.weight(.semibold))
                .accessibilityIdentifier("racket.whatWorks")
            }
        }
    }

    /// A drill in any recording mode (prompt 250): "Set up camera" (or "Start drill" without video; "Continue drill" once
    /// a block is logged) → the drill cover; "Review drill" (PracticeReview from the page); Your videos; What works.
    @ViewBuilder
    private func racketDrillControl(_ ex: SessionExercise) -> some View {
        let sport = ex.racketFormat.sport
        let plan = RacketDrillPlan(from: ex, defaults: racketRecordingDefaults)
        let filming = ex.racketRecording != .off
        // One recording per entry (prompt 263, F1): same mode continues the drill's log; another mode over a recording
        // would replace it, so it is off with the reason.
        let blocked: String? = {
            if case .blocked(let reason) = RacketRecordingGuard.drillStart(ex, recording: plan.recording) { return reason }
            return nil
        }()
        VStack(alignment: .leading, spacing: 6) {
            if ex.sets.count < plan.blocks {
                Button {
                    if ex.racketRecording == .everything {
                        racketStorageFor = RacketStorageTarget(exerciseID: ex.id, mode: .drill)
                    } else {
                        racketDrillFor = RacketDrillCoverTarget(exerciseID: ex.id)
                    }
                } label: {
                    Label(ex.sets.isEmpty ? (filming ? "Set up camera" : "Start drill") : "Continue drill",
                          systemImage: filming ? "video" : "timer")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .disabled(blocked != nil)
                .accessibilityIdentifier("racket.page.drillStart")
                if let blocked {
                    Text(blocked)
                        .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("racket.page.drillStart.reason")
                }
            }
            Text(ex.racketRecordingLog.map(\.drillSummaryLine) ?? ex.racketRecording.helper(for: .drill))
                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("racket.recording.line")
            if !ex.sets.isEmpty {
                Button { racketDrillFor = RacketDrillCoverTarget(exerciseID: ex.id, reviewOnly: true) } label: {
                    Label("Review drill", systemImage: "chart.bar").frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
                .pagerOutline()
                .accessibilityIdentifier("racket.page.drillReview")
            }
            if ex.racketRecordingLog != nil {
                Button { racketVideos = RacketVideosTarget(start: .drillVideos(ex.id)) } label: {
                    Label("Drill videos", systemImage: "film.stack").frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
                .pagerOutline()
                .accessibilityIdentifier("racket.yourVideos")
            }
            Button("What works for \(sport.label.lowercased())") {
                racketVideos = RacketVideosTarget(start: .capabilities(sport))
            }
            .font(SnappetType.detail.weight(.semibold))
            .accessibilityIdentifier("racket.whatWorks")
        }
    }

    /// Rest logging on the drill cover: change a logged block in place.
    private func editRacketBlock(_ exID: UUID, index: Int, _ change: (inout SetLog) -> Void) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }),
              index < session.exercises[idx].sets.count else { return }
        change(&session.exercises[idx].sets[index])
        persist()
    }

    /// A game-by-game / unfilmed match (prompt 249): "Set up camera" (→ Camera → Warmup → the game screen) or "Score
    /// without video" (→ ScoreOnly), Your videos once a game was filmed, and "What works for <sport>" in every mode.
    @ViewBuilder
    private func racketMatchControl(_ ex: SessionExercise) -> some View {
        let sport = ex.racketFormat.sport
        let filming = ex.racketRecording == .byUnit
        VStack(alignment: .leading, spacing: 6) {
            if !ex.racketState.isDecided {
                Button {
                    racketGameFor = RacketGameCoverTarget(exerciseID: ex.id, start: filming ? .camera : .scoreOnly)
                } label: {
                    Label(filming ? "Set up camera" : "Score without video",
                          systemImage: filming ? "video" : "plusminus")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(SnappetWidePrimaryStyle())
                .accessibilityIdentifier(filming ? "racket.page.setUpCamera" : "racket.page.scoreOnly")
            }
            Text(filming ? RacketRecordingMode.byUnit.helper(for: .match, unit: sport.unit)
                         : "Not filming this match. Change it in ⋯ → Match details.")
                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(filming ? "racket.recording.line" : "racket.recording.offNote")
            if ex.racketRecordingLog != nil {
                Button { racketVideos = RacketVideosTarget(start: .videos) } label: {
                    Label("Your videos", systemImage: "film.stack").frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
                .pagerOutline()
                .accessibilityIdentifier("racket.yourVideos")
            }
            Button("What works for \(sport.label.lowercased())") {
                racketVideos = RacketVideosTarget(start: .capabilities(sport))
            }
            .font(SnappetType.detail.weight(.semibold))
            .accessibilityIdentifier("racket.whatWorks")
        }
    }

    /// A Photos part of a record-everything recording: on the entity's media shelf, never claimed by one block / game
    /// (`claimFilmedClips` skips the recording's own parts).
    private func attachRacketRecordingPart(_ clip: RecordedClip, exerciseID: UUID) {
        attachRecordedClips([clip], toExerciseID: exerciseID, setIndex: nil)
        persist()
    }

    private func saveRacketRecordingLog(_ log: RacketRecordingLog, exerciseID: UUID) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        // One recording per entry (prompt 263, F1): a recorded log is never replaced by another recording (the page
        // and the covers block a second one; this is the last line of defence).
        guard RacketRecordingGuard.mayReplace(session.exercises[idx].racketRecordingLog, with: log) else {
            Self.recordingLog.error("Kept the existing recording of \(exerciseID, privacy: .public): refused a log started at \(log.startedAt, privacy: .public)")
            return
        }
        // The recording screen owns runs / parts / marks; the split, rallies, derived videos and other-AI sends /
        // replies and rally scans are written by the videos screens (prompts 246–248) and must survive a late part save.
        var merged = log
        if let old = session.exercises[idx].racketRecordingLog, old.startedAt == log.startedAt {
            merged.split = log.split ?? old.split
            merged.keptAsOne = log.keptAsOne ?? old.keptAsOne
            merged.rallies = log.rallies ?? old.rallies
            merged.derived = log.derived ?? old.derived
            merged.originalDeleted = log.originalDeleted ?? old.originalDeleted
            merged.aiRequests = log.aiRequests ?? old.aiRequests
            merged.aiImports = log.aiImports ?? old.aiImports
            merged.scans = log.scans ?? old.scans
            merged.scanOffered = log.scanOffered ?? old.scanOffered
        }
        session.exercises[idx].racketRecordingLog = merged
        persist()
    }

    /// A drill block timed by the recording screen: logged with its length and last block's counts (like a filmed
    /// block, prompt 203); the counts can be corrected on the drill page.
    private func logRacketRecordedBlock(exerciseID: UUID, durationSec: TimeInterval) {
        guard let ex = session.exercises.first(where: { $0.id == exerciseID }) else { return }
        var log = SetLog(durationSec: durationSec)
        log.drillMade = ex.sets.last?.drillMade
        log.drillTried = ex.sets.last?.drillTried
        log.longestRally = ex.sets.last?.longestRally
        racketTimers[exerciseID] = nil
        appendLog(log, toExerciseID: exerciseID)
    }

    /// Save a unit's score: a new unit appends through `appendLog` (stamp + clip claim + haptic); an edit
    /// rewrites the score in place, keeping when it was logged. Celebrates the moment a match is decided.
    private func saveRacketUnit(_ log: SetLog, target: RacketScoreTarget) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == target.exerciseID }) else { return }
        let wasDecided = session.exercises[idx].racketState.isDecided
        if target.unitIndex < session.exercises[idx].sets.count {
            var set = session.exercises[idx].sets[target.unitIndex]
            set.scoreFor = log.scoreFor
            set.scoreAgainst = log.scoreAgainst
            set.tiebreakFor = log.tiebreakFor
            set.tiebreakAgainst = log.tiebreakAgainst
            set.superTiebreak = log.superTiebreak
            set.scoreUnconfirmed = nil   // confirmed now (prompt 244)
            set.scoreFromWatch = nil     // a Watch tally is confirmed by saving it here (prompt 245)
            session.exercises[idx].sets[target.unitIndex] = set
            persist()
            pushLiveActivity()
        } else {
            racketTimers[target.exerciseID] = nil
            appendLog(log, toExerciseID: target.exerciseID)
        }
        let state = session.exercises[idx].racketState
        if !wasDecided, let won = state.result {
            celebrateRacket("\(won ? "Match won" : "Match lost") \(state.scoreLabel)", won: won)
        }
    }

    private func setRacketEnd(_ exID: UUID, _ end: RacketMatchEnd?) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].racketEndRaw = end?.rawValue
        racketTimers[exID] = nil
        persist()
        pushLiveActivity()
    }

    /// The match-decided moment: a win gets the burst + banner; a loss just the banner.
    private func celebrateRacket(_ headline: String, won: Bool) {
        withAnimation { liveMilestoneHeadline = headline }
        if won { milestoneTrigger += 1 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if liveMilestoneHeadline == headline { withAnimation { liveMilestoneHeadline = nil } }
        }
    }

    // MARK: - Completion moment (§D)

    /// The post-workout summary — the **type-adaptive** `FreeformDoneSummaryView` (Quick Session redesign
    /// Phase 7): a scrollable recap whose hero strip + cards adapt to `FreeformSummary.dominant` (climbing
    /// pyramid + timeline + Effort / timed per-exercise / strength PRs + volume), keeping the milestone
    /// seal + `CelebrationBurst` and the Done / View detail / Keep going / Discard actions. All figures
    /// are derived from the pure `FreeformSummary` + `FreeformClimbStats` — no model change. The Studio
    /// CTA (shown when video clips exist) opens the whole session in the shared editor.
    private var doneScreen: some View {
        FreeformDoneSummaryView(
            session: session, resolver: resolver, unit: unit,
            milestones: doneMilestones, maxHR: zoneMaxHR, history: history,
            onDone: { finish(saved: true) },
            onViewDetail: { onViewDetail(session) },
            onKeepGoing: { showingSummary = false },
            onDiscard: { finish(saved: false) },
            onOpenStudio: { presentSessionStudio() })
        // The summary's "Turn N clips into a reel" CTA opens the whole session in Studio — hosted here so
        // the cover is mounted on the completion screen (the logging screen's cover isn't in this branch).
        .fullScreenCover(item: $studioClip) { p in
            StudioEditorView(project: p.project, context: context,
                             focusClipMediaID: p.focusClipMediaID, visibleClipMediaIDs: p.visibleClipMediaIDs,
                             suggestedClimbCaption: p.climbCaption,
                             suggestedAttemptNumber: p.suggestedAttemptNumber)
        }
    }

    /// Finish from the command bar: a logged session opens the completion summary (computing milestones
    /// against prior history first); a session with nothing worth keeping just exits (discarded); one with a recording,
    /// photos / videos or logged sets but no completed set asks (prompt 263, F2: never a silent delete).
    private func finishTapped() {
        switch LiveFinish.decide(exercises: session.exercises, completedSets: session.completedSetCount,
                                 mediaCount: sessionMediaCount) {
        case .summary:
            doneMilestones = FreeformSummary.milestones(for: session, history: history)
            showingSummary = true
        case .discard:
            finish(saved: false)
        case .ask(let lost):
            finishAsk = lost
        }
    }

    /// Every photo / video row of this session (assigned or not), for the finish rule.
    private var sessionMediaCount: Int {
        let sid = session.id
        return (try? context.fetchCount(FetchDescriptor<SessionMedia>(predicate: #Predicate { $0.sessionID == sid }))) ?? 0
    }

    /// Remove from the ⋯ menu (prompt 263, F5): an exercise holding nothing goes at once; anything else is confirmed.
    private func requestRemoval(_ ex: SessionExercise) {
        let name = resolver.name(for: ex.exerciseId, override: ex.displayName)
        if let prompt = LiveRemoval.prompt(for: ex, name: name, mediaCount: mediaRows(assignedTo: ex.id).count) {
            pendingRemoval = PendingRemoval(exerciseID: ex.id, prompt: prompt)
        } else {
            removeExercise(ex)
        }
    }

    /// A recording left open by an app kill (prompt 263, F14): close it at its last saved part, for every entry whose
    /// cover isn't open right now (a live recording is never touched).
    private func recoverOpenRecordings() {
        guard let fixed = RacketRecordingRecovery.recoverAll(session.exercises,
                                                            live: Set(RacketLiveCovers.shared.open.keys)) else { return }
        session.exercises = fixed
        persist()
    }

    // MARK: - Mutations

    private func indexOf(_ ex: SessionExercise) -> Int? {
        session.exercises.firstIndex { $0.id == ex.id }
    }

    /// The picker's entities (prompt 187): catalog lifts start blank, yours come set up as you left them.
    private func addPicked(_ entities: [SessionExercise]) {
        session.exercises.append(contentsOf: entities)
        persist()
        pushLiveActivity()   // the new exercise becomes the current one → refresh the Lock Screen label
    }

    /// Create a running entity (Workout-Type Parity Phase 4): a `.duration`-kind `SessionExercise` tagged
    /// with the `.run` discipline (so it routes to the run card and its legs carry `distanceMeters`).
    /// Auto-expanded like the other cards; legs are logged via the run card's "Log a leg".
    private func addRun() {
        var entity = SessionExercise(
            exerciseId: "adhoc-run", targetSets: 0, targetReps: "", targetRestSeconds: 0,
            sets: [], displayName: "Run", kindRaw: SetKind.duration.rawValue)
        entity.disciplineRaw = WorkoutDiscipline.run.rawValue
        session.exercises.append(entity)
        persist()
        pushLiveActivity()
    }

    /// Create a lightweight open-effort entity for the Dance / Other disciplines (Workout-Type Parity
    /// Phase 5): a `.duration`-kind `SessionExercise` tagged with the discipline. Renders via the
    /// (discipline-aware) timed card — its efforts are open count-up durations logged with "Add set".
    private func addOpenEffort(_ discipline: WorkoutDiscipline) {
        var entity = SessionExercise(
            exerciseId: "adhoc-\(discipline.rawValue)", targetSets: 0, targetReps: "", targetRestSeconds: 0,
            sets: [], displayName: discipline.label, kindRaw: SetKind.duration.rawValue)
        entity.disciplineRaw = discipline.rawValue
        session.exercises.append(entity)
        persist()
        pushLiveActivity()
    }

    /// The most recent climb's gym in this session — inherited as the default for the next "Add a climb"
    /// sheet (captured once, never re-entered per climb).
    private var lastClimbGym: String? {
        session.exercises.last { $0.kind == .climbAttempt && ($0.gym?.isEmpty == false) }?.gym
    }

    /// Create a climb from the "Add a climb" sheet (Quick Session redesign Phase 1): a `.climbAttempt`
    /// `SessionExercise` carrying the captured type/grade/scale/gym, auto-expanded; when `logFirstAttempt`
    /// the card also opens its inline outcome strip so the first attempt is one tap away.
    private func addClimbFromSheet(_ params: AddClimbParams, logFirstAttempt: Bool) {
        var climb = SessionExercise(
            exerciseId: "adhoc-\(SetKind.climbAttempt.rawValue)", targetSets: 0, targetReps: "",
            targetRestSeconds: 0, sets: [], displayName: params.name,
            kindRaw: SetKind.climbAttempt.rawValue)
        climb.climbTypeRaw = params.type.rawValue
        climb.climbGradeLabel = params.grade
        climb.climbGradeScaleRaw = params.scale.rawValue
        climb.gym = params.gym
        climb.wall = params.wall
        climb.climbColorRaw = params.color?.rawValue
        climb.setter = params.setter
        session.exercises.append(climb)
        // The pager auto-advances to the new climb's page, where the outcome grid is always
        // visible — `logFirstAttempt` needs no extra state (prompt 109).
        _ = logFirstAttempt
        // File the photos the user attached in the sheet as climb-level media now that the climb has an id.
        // The sheet can't mint the id, so it returned `localIdentifier`s; resolve kind/offset via the same
        // mapping the per-set strip uses, and pin `.manual` so the post-session auto-assigner leaves them put.
        attachClimbPhotos(params.photoLocalIdentifiers, toExerciseID: climb.id)
        persist()
        pushLiveActivity()
    }

    /// File `localIdentifier`s as climb-level `SessionMedia` (`assignedExerciseID == climb.id`,
    /// `assignedSetIndex == nil` — the whole climb, not a specific attempt; `source == .manual`). Only photos
    /// resolve (the sheet's picker is `.images`); the bytes stay in Photos (only the id is stored). No-op on
    /// the simulator / when nothing resolves.
    private func attachClimbPhotos(_ identifiers: [String], toExerciseID exID: UUID) {
        guard !identifiers.isEmpty else { return }
        // Dedup against media already tagged to this session (auto-discovered clips + per-attempt picks) so
        // re-picking an asset that's already on the session is a no-op, not a duplicate row — mirrors
        // `SetMediaStrip.attach`.
        let sid = session.id
        let existing = Set((try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid })))?.map(\.localIdentifier) ?? [])
        let cands = app.sessionMedia.candidates(
            forIdentifiers: identifiers, startedAt: session.startedAt, existingIdentifiers: existing)
        for c in cands where c.kind == .photo {
            context.insert(SessionMedia(
                sessionID: session.id, localIdentifier: c.localIdentifier, kind: .photo,
                offsetSec: c.offsetSec, durationSec: nil, addedManually: true,
                assignedExerciseID: exID, assignedSetIndex: nil, source: .manual))
        }
    }

    /// File clips recorded in-app during a timed set / attempt (already saved to Photos by the cover) against
    /// `(exerciseID, setIndex)` — the set/attempt that was just logged. Each row is `.manual` (sticky, so the
    /// auto-reconciler never re-places it) and built through the pure `SessionMediaService.candidate(for:)`
    /// (same offset-clamp + `.video` mapping as auto-discovery / manual picks). `setIndex == nil` tags the
    /// exercise as a whole.
    ///
    /// **Upsert, not insert-or-skip:** a clip is saved to Photos at record-time but only attached here at
    /// commit-time, so the live `discoverClips` tick can race ahead and insert the same asset as a window-placed
    /// `.auto` row first. If we merely skipped existing identifiers, the user's clip would stay on whatever set
    /// the timeline guessed — breaking the "filmed for THIS set" promise. So when a row already exists we
    /// re-pin it to `(exID, setIndex)` as `.manual` (authoritative); otherwise we insert. The in-call `seen`
    /// set also guards against the same identifier appearing twice in one batch.
    ///
    /// `exID == nil` (#273: a page clip whose exercise was deleted during the save) files the clip to the
    /// session **unassigned** — insert-only: an existing row keeps whatever placement it already has (a
    /// timeline guess beats un-pinning to nowhere), but the clip is never dropped.
    private func attachRecordedClips(_ clips: [RecordedClip], toExerciseID exID: UUID?, setIndex: Int?) {
        guard !clips.isEmpty else { return }
        let sid = session.id
        let existing = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        var byID = Dictionary(existing.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        for clip in clips {
            let c = SessionMediaService.candidate(for: clip, startedAt: session.startedAt)
            if let row = byID[c.localIdentifier] {
                // Already on the session (auto-discovery raced ahead, or a duplicate in this batch) — re-pin it
                // to the set it was filmed for instead of leaving a stale auto placement. With no target
                // (deleted owner) the existing placement stands.
                guard let exID else { continue }
                row.assignedExerciseID = exID
                row.assignedSetIndex = setIndex
                row.assignmentSource = .manual
                row.addedManually = true
                if row.durationSec == nil { row.durationSec = c.durationSec }
            } else {
                // No target ⇒ the sticky General bucket (the reassign-to-nil convention), so the
                // auto-assigner won't later guess a set for a clip whose exercise is gone.
                let row = SessionMedia(
                    sessionID: sid, localIdentifier: c.localIdentifier, kind: c.kind,
                    offsetSec: c.offsetSec, durationSec: c.durationSec, addedManually: true,
                    assignedExerciseID: exID, assignedSetIndex: setIndex,
                    source: exID == nil ? .general : .manual)
                context.insert(row)
                byID[c.localIdentifier] = row
            }
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Overwrite an existing climb's identity fields IN PLACE from the edit sheet (prompt 09): the same
    /// `SessionExercise` keeps its `id` and its logged attempts (the `sets`) — only the climb-level
    /// type/grade/scale/name/gym/wall/colour change. An empty NAME falls back to the type label (the
    /// sheet's `resolvedName` already supplies that), mirroring the add path. No duplicate is created.
    /// Note: existing attempts keep the grade they were stamped with at log time (the per-`SetLog` source
    /// of truth for send/pyramid reads); the card's grade pill re-derives from the climb immediately.
    private func updateClimb(_ exID: UUID, _ params: AddClimbParams) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].displayName = params.name
        session.exercises[idx].climbTypeRaw = params.type.rawValue
        session.exercises[idx].climbGradeLabel = params.grade
        session.exercises[idx].climbGradeScaleRaw = params.scale.rawValue
        session.exercises[idx].gym = params.gym
        session.exercises[idx].wall = params.wall
        session.exercises[idx].climbColorRaw = params.color?.rawValue
        session.exercises[idx].setter = params.setter
        persist()
        pushLiveActivity()
    }

    /// Apply the strength "Edit details" sheet (Workout-Type Parity polish): overwrite the display-name
    /// override + the default prescription (`target*`) in place. An empty name clears the override (the
    /// catalog name shows); the default seeds the card's quick-add for a fresh exercise.
    private func updateStrength(_ exID: UUID, _ params: AddStrengthParams) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].displayName = params.name.isEmpty ? nil : params.name
        session.exercises[idx].targetSets = params.sets
        session.exercises[idx].targetReps = "\(params.reps)"
        session.exercises[idx].targetWeight = params.weight
        session.exercises[idx].targetWeightUnit = params.unit
        persist()
        pushLiveActivity()
    }

    /// Create a timed exercise from the "Pick or create" sheet (Quick Session redesign Phase 5): a named
    /// `.duration` `SessionExercise` carrying the chosen structure (`timedSpec`) and category. Its timed
    /// sets log underneath it like a climb's attempts. Every Timed entry point (the empty-state card + the
    /// add-menu item) now routes through the pick sheet → here, so a timed card is always named.
    private func addTimedFromSheet(_ params: AddTimedParams) {
        var timed = SessionExercise(
            exerciseId: "adhoc-\(SetKind.duration.rawValue)", targetSets: 0, targetReps: "",
            targetRestSeconds: 0, sets: [], displayName: params.name,
            kindRaw: SetKind.duration.rawValue)
        timed.timedSpec = params.spec
        timed.timedCategory = params.category.rawValue
        session.exercises.append(timed)
        persist()
        pushLiveActivity()
    }

    /// Append an attempt under a climb: a `SetLog` carrying the chosen outcome, optional captured
    /// duration, and **stamped with the climb's grade** (so the pure send/pyramid/milestone reads stay
    /// per-`SetLog` and old data still renders). Routed through the one `appendLog` funnel (stamp + haptic).
    private func logAttempt(toExerciseID id: UUID, status: KilterAscentStatus, durationSec: Double?) {
        guard let ex = session.exercises.first(where: { $0.id == id }) else { return }
        appendLog(SetLog(durationSec: (durationSec ?? 0) > 0 ? durationSec : nil,
                         climbGradeLabel: ex.climbGradeLabel,
                         climbStatusRaw: status.rawValue, climbAttempts: 1),
                  toExerciseID: id)
    }

    /// Set / clear an exercise's per-session planned count (prompt 109). Values ≤ 0 clear the plan.
    private func setPlan(_ exID: UUID, _ planned: Int?) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == exID }) else { return }
        session.exercises[idx].plannedSets = planned.flatMap { $0 > 0 ? $0 : nil }
        persist()
    }

    private func removeExercise(_ ex: SessionExercise) {
        guard let idx = indexOf(ex) else { return }
        session.exercises.remove(at: idx)
        // Untie the removed exercise's media back to General: a dangling `assignedExerciseID` keeps
        // the clip out of every shelf while still counting as "assigned" everywhere else. Same
        // convention as the deep-tap "Remove from attempt only" (`reassignClip(_, to: nil, set: nil)`).
        for row in mediaRows(assignedTo: ex.id) {
            row.assignedExerciseID = nil
            row.assignedSetIndex = nil
            row.assignmentSource = .general
        }
        persist()
        pushLiveActivity()   // the current (last) exercise may have changed
    }

    private func appendLog(_ log: SetLog, toExerciseID id: UUID) {
        guard let idx = session.exercises.firstIndex(where: { $0.id == id }) else { return }
        var entry = log
        entry.completedAt = .now
        let ex = session.exercises[idx]
        session.exercises[idx].sets.append(entry)
        claimFilmedClips(exerciseID: id)
        persist()
        recomputeClimbStats()
        pushLiveActivity()
        Haptics.success()
        // At-logging milestone (Phase 3 §3): after the append, diff the session's milestones against
        // the prior history and celebrate any NEW genuine best (first-of-grade send / new hardest /
        // flash). Fires once per milestone — never on every attempt. Reduce Motion → haptic + static
        // text only (handled by `.celebrates(on:)`).
        checkLiveMilestones()
        // Remembered rest timer (Phase 7): opt-in, NON-blocking — after the log lands, auto-start a
        // count-down rest in the command bar at the duration remembered for this exercise's context.
        // Never gates logging (the append already happened); off by default.
        // Focus mode (prompt 343) runs a routine's prescribed rests whatever the dock's switch says.
        let focusRest = RoutineFocus.startsRest(focusOn: focusOn, prescribedRest: ex.targetRestSeconds,
                                                anythingLeft: RoutineFocus.anythingLeft(in: session.exercises))
        if restAutoStart || focusRest, QuickSessionPager.startsRestAfterLog(ex) { startRest(for: ex) }
        // …and moves on by itself once this drill's plan is met (after the rest, when one runs).
        focusAdvance()
    }

    /// The camera's "Stop & log" from an exercise page (prompt 195): the clip just filmed is the effort. Its clips
    /// are filed to the exercise first (so the claim below sees them, whichever of the two onChange paths ran), then
    /// a lift / hold / leg logs at once — reps × weight from the quick-add seed + the clip's length — and a climb asks
    /// how it went. The new effort claims the clip (`claimFilmedClips`).
    private func logRecordedEffort(exerciseID id: UUID) {
        if let queued = pageClips[id], !queued.isEmpty {
            pageClips[id] = []
            attachRecordedClips(queued, toExerciseID: id, setIndex: nil)
        }
        guard let ex = session.exercises.first(where: { $0.id == id }) else { return }
        let duration = mediaRows(assignedTo: id)
            .filter { $0.assignedSetIndex == nil && $0.addedManually }
            .max { $0.offsetSec < $1.offsetSec }?.durationSec
        if ex.discipline == .climb {
            recordedAttemptFor = RecordedAttemptTarget(exerciseID: id, type: ex.climbType, durationSec: duration)
            return
        }
        // A filmed game asks for its score; a filmed drill block logs with last block's counts (prompt 203).
        if ex.isRacketMatch {
            racketTimers[id] = nil
            racketScoring = RacketScoreTarget(exerciseID: id, unitIndex: ex.sets.count, durationSec: duration)
            return
        }
        if ex.isRacketDrill {
            var log = SetLog(durationSec: duration)
            log.drillMade = ex.sets.last?.drillMade
            log.drillTried = ex.sets.last?.drillTried
            log.longestRally = ex.sets.last?.longestRally
            racketTimers[id] = nil
            appendLog(log, toExerciseID: id)
            return
        }
        switch ex.kind {
        case .repsWeight:
            let seed = quickAddSeed(for: ex)
            appendLog(SetLog(actualReps: seed.reps, actualWeight: seed.weight > 0 ? seed.weight : nil,
                             weightUnit: seed.unit, durationSec: duration), toExerciseID: id)
        case .duration, .climbAttempt:
            appendLog(SetLog(durationSec: duration), toExerciseID: id)
        }
    }

    /// The set just logged claims the clips filmed for it (prompt 191): ones recorded from this exercise's page, or
    /// left behind by a timed set / attempt closed without logging, since the previous set (`ClipSetClaim`).
    private func claimFilmedClips(exerciseID id: UUID) {
        guard let ex = session.exercises.first(where: { $0.id == id }), !ex.sets.isEmpty else { return }
        // A record-everything recording's parts span many blocks / games: never claimed by one (prompt 244).
        let recordingParts = Set(ex.racketRecordingLog?.assets.map(\.localIdentifier) ?? [])
        let pending = mediaRows(assignedTo: id).filter {
            $0.assignedSetIndex == nil && $0.addedManually && $0.assignmentSource == .manual
                && !recordingParts.contains($0.localIdentifier)
        }
        guard !pending.isEmpty else { return }
        let start = session.startedAt
        let claimed = Set(ClipSetClaim.claims(pending.map { .init(id: $0.id, offsetSec: $0.offsetSec) },
                                              completions: ex.sets.map { $0.completedAt?.timeIntervalSince(start) },
                                              setIndex: ex.sets.count - 1))
        for row in pending where claimed.contains(row.id) { row.assignedSetIndex = ex.sets.count - 1 }
    }

    // MARK: - Routine focus mode (prompt 343)

    /// The drill in focus: the current page's exercise, else the first unfinished one.
    private var focusExercise: SessionExercise? {
        guard let id = RoutineFocus.currentID(page: page, exercises: session.exercises) else { return nil }
        return session.exercises.first { $0.id == id }
    }

    private func focusName(_ ex: SessionExercise) -> String {
        ex.isRacketMatch ? ex.racketMatchTitle : resolver.name(for: ex.exerciseId, override: ex.displayName)
    }

    /// The focus shell around `ex`: the chrome is `RoutineFocusShell`, the hero is the player's own.
    private func focusShell(_ ex: SessionExercise) -> some View {
        let position = RoutineFocus.position(of: ex.id, in: session.exercises)
            ?? RoutineFocus.Position(index: 1, count: 1, doneCount: 0, previousID: nil, nextID: nil)
        let thenName = RoutineFocus.thenID(after: ex.id, in: session.exercises)
            .flatMap { id in session.exercises.first { $0.id == id } }
            .map { focusName($0) }
        return RoutineFocusShell(
            routineName: session.routineName, startedAt: session.startedAt,
            drillName: focusName(ex), position: position, thenName: thenName,
            onNormalView: { leaveFocusDrill(.normalView(ex.id)) },
            onFinish: { leaveFocusDrill(.finish) },
            onEdit: { quickEditing = true },
            onStep: { id in leaveFocusDrill(.step(id)) },
            hero: {
                focusHero(ex)
                // Film a set without leaving focus mode (prompt 348). The same button as the pager's page.
                if RoutineFocus.showsRecord(for: ex) {
                    recordButton(ex, idPrefix: "focus") {
                        RoutineFocus.recordBlockedNotice(timerHasRun: focusTimer.hasRun)
                    }
                    // A fresh button per drill: a notice or a queued-clip line never carries to the next one.
                    .id("focus-record-\(ex.id)")
                }
            })
            .overlay(alignment: .top) { milestoneBanner }
            .confirmationDialog("The timer is still running", isPresented: leavingRunShown,
                                titleVisibility: .visible, presenting: leavingRun) { leave in
                Button("Log \(SetMeasure.formatDuration(leave.seconds)) and go on") {
                    focusTimer.stopAndLog()
                    follow(leave.to)
                }
                Button("Don't log it", role: .destructive) { follow(leave.to) }
                Button("Keep timing", role: .cancel) {}
            }
    }

    private var leavingRunShown: Binding<Bool> {
        Binding(get: { leavingRun != nil }, set: { if !$0 { leavingRun = nil } })
    }

    /// Finish, Normal view or ‹ › in focus mode. With a run on the inline timer it asks first, because the
    /// timer goes with its drill. With a filmed set still being saved it waits for the set (the button reads
    /// "Saving clip…" meanwhile).
    private func leaveFocusDrill(_ to: FocusLeave.Destination) {
        if !recordBusy.isEmpty {
            leaveWhenLanded = to
        } else if let seconds = focusTimer.runSeconds {
            leavingRun = FocusLeave(to: to, seconds: seconds)
        } else {
            follow(to)
        }
    }

    /// The camera has closed and its clip and set have landed: go where the person asked to go meanwhile, or
    /// move on if the drill's plan was met.
    private func recordingLanded() {
        if let to = leaveWhenLanded {
            leaveWhenLanded = nil
            // A filmed climb asks how it went first; the person leaves after answering.
            if recordedAttemptFor == nil { leaveFocusDrill(to) }
        } else {
            focusAdvance()
        }
    }

    private func follow(_ to: FocusLeave.Destination) {
        switch to {
        case .finish:             finishTapped()
        case .normalView(let id): withAnimation { page = .exercise(id); focusOn = false }
        case .step(let id):       withAnimation { page = .exercise(id) }
        }
    }

    /// The hero in focus mode. A simple timed drill gets the hold timer INLINE — the ring is the screen, with
    /// no cover to open; a rest or a met plan, and every other discipline, show the pager's own hero.
    @ViewBuilder
    private func focusHero(_ ex: SessionExercise) -> some View {
        if HoldTimer.usesHoldTimer(ex), !(restRunning && restExerciseID == ex.id),
           QuickSessionPager.planState(for: ex)?.isComplete != true {
            VStack(spacing: 16) {
                Text(holdSetLabel(ex))
                    .snappetLabel()
                    .accessibilityIdentifier("focus.setLabel")
                HoldTimerPanel(targetSec: HoldTimer.targetSeconds(for: ex, setIndex: ex.completedSetCount),
                               ringSize: RestRing.focusSize, control: focusTimer) { seconds, speakCue in
                    if let seconds { logHold(seconds, speakCue: speakCue, exerciseID: ex.id) }
                }
                // A fresh timer for each set of each drill.
                .id("focus-hold-\(ex.id)-\(ex.sets.count)")
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                pageHero(ex)
            }
        }
    }

    /// Enter focus mode from the pager's nav, on the page's drill (or the first unfinished one).
    private func enterFocus() {
        guard let ex = focusExercise else { return }
        withAnimation {
            page = .exercise(ex.id)
            focusOn = true
        }
        Haptics.tap()
    }

    /// Move focus to the next unfinished drill once the one in focus has met its plan and no rest runs.
    private func focusAdvance() {
        guard focusOn, let current = focusExercise,
              let next = RoutineFocus.advanceTarget(from: current.id, in: session.exercises,
                                                    restRunning: restRunning,
                                                    recordBusy: !recordBusy.isEmpty) else { return }
        withAnimation { page = .exercise(next) }
    }

    /// A rest count-down that has reached zero while focus mode is on.
    private var focusRestOver: Bool {
        RoutineFocus.endsRestNow(focusOn: focusOn, restRunning: restRunning,
                                 reachedZero: restTimer.reading.reachedZero, recordBusy: !recordBusy.isEmpty)
    }

    /// The rest ran out in focus mode: clear it, move on if this drill is done, and say what starts now.
    private func focusRestEnded() {
        // Back from a locked phone the rest may have ended minutes ago; then nothing is said.
        var restTarget: TimeInterval?
        if case .countDown(let target) = restTimer.mode { restTarget = target }
        let fresh = HoldTimer.speaksCue(reachedTarget: true, elapsed: restTimer.reading.elapsed, target: restTarget)
        let leaving = leaveWhenLanded != nil
        dismissRest()   // also advances focus
        guard fresh, !leaving, !showingSummary, spokenTimerCues, let ex = focusExercise, QuickSessionPager.isUnfinished(ex) else { return }
        let planned = QuickSessionPager.plannedCount(for: ex)
        app.spokenCues.speak(TimerCue.restOverLine(drillName: focusName(ex),
                                                   set: planned == nil ? nil : ex.completedSetCount + 1,
                                                   of: planned))
    }

    // MARK: - Order & sets (prompt 343)

    /// The quick edit for the running session: reorder its exercises and change their planned set counts, and
    /// (by default, when it was started from a routine) make the same edit to that saved routine.
    private var quickEditSheet: some View {
        RoutineQuickEditSheet(
            title: "Order & sets",
            rows: RoutineQuickEdit.rows(forSession: session.exercises) { focusName($0) },
            routineName: routineForSession()?.name) { rows, alsoRoutine in
                // Read now, not when the sheet opened: a count-down can log a set while it is up.
                let before = session.exercises
                session.exercises = RoutineQuickEdit.apply(rows, toSession: before)
                if alsoRoutine, let routine = routineForSession() {
                    routine.exercises = RoutineQuickEdit.apply(sessionRows: rows, session: before,
                                                               toRoutine: routine.exercises)
                    routine.updatedAt = .now
                    // Editing a starter makes it a user routine (the routine editor's rule).
                    if routine.isStarter { routine.isStarter = false }
                }
                persist()
                pushLiveActivity()
            }
    }

    // MARK: - Full-screen hold timer (prompt 342)

    /// The cover for one timed set of `target`'s exercise: its name, "Set 2 of 3", the count-down target (or
    /// none, for a count-up) and what the voice will say comes next.
    @ViewBuilder
    private func holdTimerCover(_ target: HoldTimerTarget) -> some View {
        if let ex = session.exercises.first(where: { $0.id == target.exerciseID }) {
            HoldTimerCover(
                exerciseName: resolver.name(for: ex.exerciseId, override: ex.displayName),
                setLabel: holdSetLabel(ex),
                targetSec: HoldTimer.targetSeconds(for: ex, setIndex: ex.completedSetCount),
                nextUp: holdNextUpCaption(ex),
                onLog: { seconds, speakCue in
                    logHold(seconds, speakCue: speakCue, exerciseID: target.exerciseID)
                })
        }
    }

    /// "Set 2 of 4", plus "· Build · 0:20 of 0:30" on a ramped block (prompt 344).
    private func holdSetLabel(_ ex: SessionExercise) -> String {
        let label = heroSetLabel(done: ex.completedSetCount,
                                 planned: QuickSessionPager.planState(for: ex)?.planned,
                                 noun: QuickSessionPager.effortNoun(for: ex))
        guard let ramp = HoldTimer.rampHint(for: ex, setIndex: ex.completedSetCount) else { return label }
        return "\(label) · \(ramp)"
    }

    /// "Next up: …" for the set about to be timed — what follows once it is logged.
    private func holdNextUpCaption(_ ex: SessionExercise) -> String? {
        var after = session.exercises
        guard let idx = after.firstIndex(where: { $0.id == ex.id }) else { return nil }
        after[idx].sets.append(SetLog(completedAt: .now))
        return TimerCue.caption(TimerCue.nextUp(afterLogOn: ex.id, in: after) {
            resolver.name(for: $0.exerciseId, override: $0.displayName)
        })
    }

    /// Log a set timed on the hold timer through the one `appendLog` funnel, then — when the count-down ran
    /// out and the cue is on — say "Time's up" and what is next.
    private func logHold(_ seconds: TimeInterval, speakCue: Bool, exerciseID: UUID) {
        appendLog(SetLog(durationSec: seconds), toExerciseID: exerciseID)
        guard speakCue, spokenTimerCues else { return }
        let next = TimerCue.nextUp(afterLogOn: exerciseID, in: session.exercises) {
            resolver.name(for: $0.exerciseId, override: $0.displayName)
        }
        app.spokenCues.speak(TimerCue.timeUpLine(next))
    }

    /// A set the camera timed while filming it (prompt 350): its clips are filed to the exercise first, so the
    /// set claims them (`claimFilmedClips`), then it logs like any timed set, and "Time's up" is said now that
    /// the recording has ended.
    private func logTimedRecording(_ result: RecordedSetTimer.Result, exerciseID id: UUID) {
        if let queued = pageClips[id], !queued.isEmpty {
            pageClips[id] = []
            attachRecordedClips(queued, toExerciseID: id, setIndex: nil)
        }
        logHold(result.seconds, speakCue: result.speakCue, exerciseID: id)
    }

    // MARK: - Remembered rest timer (Phase 7)

    /// The rest-timer context for an exercise — climbs key by `ClimbType`, timed by category, lifting one
    /// bucket — so the remembered duration recalls the right length for the next rest of that kind.
    private func restContext(for ex: SessionExercise) -> RestTimerDefaults.Context {
        switch ex.kind {
        case .climbAttempt: return .climb(ex.climbType)
        case .duration:     return .timed(TimedExerciseCategory(rawValue: ex.timedCategory ?? "") ?? .other)
        case .repsWeight:   return .lifting
        }
    }

    /// Arm + start the rest count-down at the remembered duration for the exercise's context. Reuses the
    /// shared `StopwatchViewModel(.countDown)` (one success `Haptics` at zero); the chip is dismissable
    /// and never blocks the next log.
    private func startRest(for ex: SessionExercise) {
        let ctx = restContext(for: ex)
        // Honor a routine's prescribed rest (`targetRestSeconds`) as this exercise's first rest, until
        // the user remembers their own ±adjustment for the context. `nil` for freeform (no prescription).
        let seconds = RestTimerDefaults.remembered(
            for: ctx, in: restDefaults,
            prescribed: ex.targetRestSeconds > 0 ? ex.targetRestSeconds : nil)
        restContext = ctx
        restExerciseID = ex.id      // the page whose hero morphs into the rest ring (prompt 109)
        restTotalSec = TimeInterval(seconds)
        restTimer.reset()
        restTimer.arm(target: TimeInterval(seconds))
        restTimer.start()
        restRunning = true
    }

    /// Nudge the active rest by ±`RestTimerDefaults.stepSeconds`, re-arming from the time remaining, and
    /// remember the new total per context so the next rest of this kind starts there. Clamped in band.
    private func adjustRest(by delta: Int) {
        guard let ctx = restContext else { return }
        let remaining = restTimer.reading.remaining ?? 0
        let next = RestTimerDefaults.clamp(Int(remaining.rounded()) + delta)
        restTotalSec = TimeInterval(next)
        restTimer.reset()
        restTimer.arm(target: TimeInterval(next))
        restTimer.start()
        restRunning = true
        restDefaultsJSON = RestTimerDefaults.encode(
            RestTimerDefaults.remembering(next, for: ctx, in: restDefaults))
        Haptics.tap()
    }

    /// Dismiss the rest chip (stop the count-down). The remembered duration is untouched — only the live
    /// timer ends.
    private func dismissRest() {
        restTimer.reset()
        restRunning = false
        restContext = nil
        restExerciseID = nil
        focusAdvance()   // focus mode: the rest is over (ran out or skipped), on to what's next
    }

    // MARK: - Keep a mid-run protocol adjustment (prompt 143)

    private func routineForSession() -> Routine? {
        guard let rid = session.routineID else { return nil }
        return try? context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == rid })).first
    }

    /// The routine block this run came from: same exercise, still the protocol the run started with.
    private func routineBlockIndex(_ routine: Routine, exerciseId: String, original: TimedExerciseSpec) -> Int? {
        routine.exercises.firstIndex { $0.exerciseId == exerciseId && $0.timedSpec == original }
    }

    private func keepTarget(for target: IntervalRunTarget) -> ProtocolKeepTarget {
        let ex = session.exercises.first { $0.id == target.exerciseID }
        let exerciseId = ex?.exerciseId ?? ""
        let routine = routineForSession()
        let hasBlock = routine.map { routineBlockIndex($0, exerciseId: exerciseId, original: target.spec) != nil } ?? false
        return ProtocolKeepTarget.resolve(routineName: routine?.name, routineHasBlock: hasBlock,
                                          presetID: ProtocolKeepTarget.presetID(fromExerciseId: exerciseId),
                                          exerciseName: target.name)
    }

    /// "Keep for next time": the rest of this session always uses it; plus the routine block or preset.
    private func keepAdjusted(_ spec: TimedExerciseSpec, original: TimedExerciseSpec,
                              target: IntervalRunTarget, to keep: ProtocolKeepTarget) {
        guard let i = session.exercises.firstIndex(where: { $0.id == target.exerciseID }) else { return }
        session.exercises[i].timedSpec = spec
        let exerciseId = session.exercises[i].exerciseId
        switch keep {
        case .routine:
            if let routine = routineForSession(),
               let b = routineBlockIndex(routine, exerciseId: exerciseId, original: original) {
                var blocks = routine.exercises
                blocks[b].timedSpec = spec
                routine.exercises = blocks
                routine.updatedAt = .now
            }
        case .preset:
            if let pid = ProtocolKeepTarget.presetID(fromExerciseId: exerciseId),
               let preset = try? context.fetch(FetchDescriptor<TimedExerciseCatalog>(
                   predicate: #Predicate { $0.id == pid })).first {
                preset.spec = spec
            }
        case .session:
            break
        }
        try? context.save()
    }

    /// Recompute milestones against prior history and celebrate each one not yet celebrated this
    /// session. `FreeformSummary.milestones` already gates to genuine new bests (a first weighted PR / a
    /// first send of a grade with no prior send in history); the `celebratedMilestones` set dedupes so a
    /// repeated send of an already-celebrated grade is silent. The most recent fresh headline shows as a
    /// banner (auto-dismissed) and bumps the burst/haptic trigger.
    private func checkLiveMilestones() {
        let milestones = FreeformSummary.milestones(for: session, history: history)
        var fresh: FreeformSummary.Milestone?
        for m in milestones {
            let key = milestoneKey(m)
            if celebratedMilestones.insert(key).inserted { fresh = m }
        }
        guard let fresh else { return }
        withAnimation { liveMilestoneHeadline = FreeformSummary.milestoneHeadline(fresh) }
        milestoneTrigger += 1   // drives `.celebrates(on:)` (burst + Haptics.success, RM-aware)
        // Auto-dismiss the banner after a beat so it doesn't linger over the logbook.
        let shown = fresh
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if liveMilestoneHeadline == FreeformSummary.milestoneHeadline(shown) {
                withAnimation { liveMilestoneHeadline = nil }
            }
        }
    }

    /// A stable string key per milestone so `celebratedMilestones` dedupes across re-derivations.
    private func milestoneKey(_ milestone: FreeformSummary.Milestone) -> String {
        switch milestone {
        case .personalRecord(let exerciseId, _, _): return "pr:\(exerciseId)"
        case .firstSend(let grade):                 return "send:\(grade)"
        }
    }

    /// One-tap "Repeat set": append a copy of `ex`'s most recent set (all kind-specific fields via the
    /// pure `SetMeasure.duplicate`) WITHOUT opening `LogSetSheet`, then reuse the same append+persist+haptic
    /// path the sheet commits through — `appendLog` stamps the fresh `completedAt`. No-op when the exercise
    /// has no sets (the control is hidden in that case). (workout-with-timer PR 3)
    private func repeatLastSet(_ ex: SessionExercise) {
        guard let last = ex.sets.last else { return }
        appendLog(SetMeasure.duplicate(last), toExerciseID: ex.id)
    }

    private func deleteSets(_ ex: SessionExercise, at offsets: IndexSet) {
        guard let idx = indexOf(ex) else { return }
        if session.exercises[idx].discipline == .racket {
            deleteRacketUnits(at: idx, offsets: offsets)
            return
        }
        session.exercises[idx].sets.remove(atOffsets: offsets)
        // Keep pinned media honest across the deletion: a clip pinned to a deleted set falls back to
        // the exercise as a whole; clips pinned to later sets shift down with them. Without this,
        // every pin above a deleted index silently points at (and labels itself with) the wrong set.
        for row in mediaRows(assignedTo: ex.id) {
            guard let pinned = row.assignedSetIndex else { continue }
            let remapped = SessionMediaAssignment.reindexAfterDeletion(pinned, removing: offsets)
            if remapped != pinned { row.assignedSetIndex = remapped }
        }
        persist()
    }

    /// The drawer's delete on a racket match / drill (prompt 263, F3): through `RacketLiveDrawer` (a match through
    /// `RacketMatchEditor`), so the recording's base, split links, game / block marks and every photo / clip pinned to
    /// a game stay right. A game / block with video is never removed here (its row can't be swiped; a stray offset is
    /// skipped).
    private func deleteRacketUnits(at idx: Int, offsets: IndexSet) {
        var current = session.exercises[idx]
        var moved: [Int: Int] = Dictionary(uniqueKeysWithValues: current.sets.indices.map { ($0, $0) })
        for i in offsets.sorted(by: >) {
            guard let r = RacketLiveDrawer.remove(current, at: i) else { continue }
            current.sets = r.sets
            current.racketRecordingLog = r.log
            moved = moved.compactMapValues { r.remap[$0] }
        }
        session.exercises[idx].sets = current.sets
        session.exercises[idx].racketRecordingLog = current.racketRecordingLog
        for row in mediaRows(assignedTo: current.id) {
            guard let pinned = row.assignedSetIndex else { continue }
            let now = moved[pinned]
            if now != pinned { row.assignedSetIndex = now }
        }
        persist()
    }

    /// This session's media rows assigned to `exerciseID` (any set or the exercise as a whole).
    private func mediaRows(assignedTo exerciseID: UUID) -> [SessionMedia] {
        let sid = session.id
        let exID: UUID? = exerciseID
        return (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid && $0.assignedExerciseID == exID }))) ?? []
    }

    private func finish(saved: Bool) {
        onClose(saved && session.completedSetCount > 0)
    }

    private func persist() { try? context.save() }

    /// Cache the cross-session prefill per `exerciseId` once (history is fixed for the live session), so
    /// the ~1 Hz body re-render never re-scans history. (§B; the guided player caches the same way.)
    private func recomputePrefills() {
        var map: [String: LastSetLookup.LastTime] = [:]
        for ex in session.exercises where ex.kind == .repsWeight {
            guard map[ex.exerciseId] == nil else { continue }
            if let lastTime = LastSetLookup.lastTime(exerciseId: ex.exerciseId, history: history) {
                map[ex.exerciseId] = lastTime
            }
        }
        prefills = map
    }

    /// Cache the climbing stats for the ribbon (Phase 3). Pure + cheap, but cached the same way as
    /// `prefills` so the ~1 Hz command-bar re-render (HR/timer) never re-derives the pyramid. `nil` when
    /// there's no climbing yet (the ribbon is hidden via `hasClimbing`). Live "end" = now; the ribbon
    /// shows sends/hardest/pyramid only (no HR), so the empty `hrSeries` default is fine here.
    private func recomputeClimbStats() {
        climbStats = FreeformClimbStats.hasClimbing(session)
            ? FreeformClimbStats.stats(for: session, now: .now)
            : nil
    }

    /// Rebuild the distinct previous-climbs catalog for the "Add a climb" re-log picker. Flattens the live
    /// session's climbs (most-recent first) then completed history (already reverse-sorted), pairing each
    /// climb with the time it was logged (its session's `startedAt`), and resolves a photo map (any climb's
    /// attached photos, grouped by `assignedExerciseID`) for the row previews. Pure dedup/ordering lives in
    /// `PreviousClimb.catalog`. Runs on appear + exercises-change only (never the ~1 Hz re-render). (prompt 81)
    private func rebuildPreviousClimbs() {
        var entries: [(exercise: SessionExercise, loggedAt: Date)] = []
        for ex in session.exercises.reversed() where ex.kind == .climbAttempt {
            entries.append((ex, session.startedAt))
        }
        for past in history where !past.isActive {
            for ex in past.exercises.reversed() where ex.kind == .climbAttempt {
                entries.append((ex, past.startedAt))
            }
        }
        // Photo map: a climb's attached photos, keyed by its `SessionExercise.id`, most-relevant first.
        var photoMap: [UUID: [String]] = [:]
        let photoRaw = SessionMedia.Kind.photo.rawValue
        let descriptor = FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.kindRaw == photoRaw && $0.assignedExerciseID != nil },
            sortBy: [SortDescriptor(\SessionMedia.offsetSec, order: .forward)])
        if let media = try? context.fetch(descriptor) {
            for m in media {
                guard let exID = m.assignedExerciseID else { continue }
                photoMap[exID, default: []].append(m.localIdentifier)
            }
        }
        previousClimbs = PreviousClimb.catalog(from: entries, photoLookup: { photoMap[$0] ?? [] })
    }

    /// The zone ceiling for the live stats sheet's Effort block: the session's own snapshot, else the
    /// live profile, else the fixed default. Mirrors `KilterSessionDetailView.zoneMaxHR`.
    private var zoneMaxHR: Double {
        session.maxHR ?? app.userProfile.profile.resolvedMaxHR ?? HeartRateZone.defaultMaxHR
    }

    // MARK: - Live clips (§F)

    /// Discover clips filmed during the live session and auto-tag them to the set they fall in. Device
    /// -only: a no-op unless Photos is fully authorized (`canAutoDiscover`). Mirrors the post-session
    /// SessionDetailView path (discover → insert auto rows → reconcile) with the live window
    /// (`completedAt: nil` ⇒ "up to now").
    @MainActor private func discoverClips() async {
        guard app.sessionMedia.canAutoDiscover else { return }
        let sid = session.id
        // Auto-discovery dedups GLOBALLY (any session, not just this one) so a clip in the ±90s pad overlap
        // of two adjacent sessions is auto-tagged into one, not both (R2/R4). Re-discovery of this session's
        // own clips still skips them (the global set is a superset of the session's own). Identifier-only
        // fetch — this runs every 20 s on the MainActor for the whole live session (prompt 114).
        let existingIDs = SessionMedia.allIdentifiers(in: context)
        guard let found = try? await app.sessionMedia.discover(
            startedAt: session.startedAt, completedAt: nil, existingIdentifiers: existingIDs) else { return }
        for c in found {
            context.insert(SessionMedia(
                sessionID: sid, localIdentifier: c.localIdentifier, kind: c.kind,
                offsetSec: c.offsetSec, durationSec: c.durationSec, addedManually: false))
        }
        if !found.isEmpty { try? context.save() }
        reconcileAssignments()
    }

    /// Re-place ONLY the auto-assigned clips against the running set-completion timeline (sticky manual /
    /// general rows are never touched). The pure `SessionMediaAssignment` owns the clip→set mapping.
    @MainActor private func reconcileAssignments() {
        let sid = session.id
        let media = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        let autoRows = media.filter { $0.assignmentSource == .auto }
        guard !autoRows.isEmpty else { return }
        let completions = SessionMediaAssignment.completions(from: session.exercises, startedAt: session.startedAt)
        guard !completions.isEmpty else { return }
        let assigned = SessionMediaAssignment.assign(
            clips: autoRows.map { .init(id: $0.id, offsetSec: $0.offsetSec) },
            completions: completions)
        var changed = false
        for row in autoRows {
            let ref = assigned[row.id]
            if row.assignedExerciseID != ref?.exerciseID || row.assignedSetIndex != ref?.setIndex {
                row.assignedExerciseID = ref?.exerciseID
                row.assignedSetIndex = ref?.setIndex
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    // MARK: - Clip lifecycle (deep-tap: reassign / remove / delete) — prompt 11

    /// Reassign a clip to `(exerciseID, setIndex)` — the move-to-attempt and remove-from-attempt paths of
    /// the deep-tap menu (prompt 11). Ported from `SessionDetailView.reassign`: a `nil` exerciseID untie it
    /// to the **General** bucket (it leaves the strip but keeps the file); any target pins `.manual` so the
    /// auto-reconciler (`reconcileAssignments`, which only re-places `.auto` rows) never clobbers the choice.
    private func reassignClip(_ item: SessionMedia, to exerciseID: UUID?, set setIndex: Int?) {
        item.assignedExerciseID = exerciseID
        item.assignedSetIndex = setIndex
        item.assignmentSource = exerciseID == nil ? .general : .manual
        try? context.save()
    }

    /// Permanently delete a clip — the deep-tap menu's destructive "Delete clip…" → the confirmation's
    /// "Delete from Photos too". Ported VERBATIM from `SessionDetailView.deleteFromPhotos`: delete the
    /// Photos asset FIRST (iOS shows its own confirmation), and only drop the session tag if that
    /// succeeds, so a denied/cancelled delete doesn't orphan the tag from a still-present asset.
    private func deleteClipFromPhotos(_ item: SessionMedia) {
        let id = item.localIdentifier
        Task {
            do {
                try await mediaLibrary.deleteAssets(localIdentifiers: [id])
                context.delete(item)
                try? context.save()
            } catch {
                // Asset not deleted (denied/cancelled) — keep the tag so the clip still shows.
            }
        }
    }

    // MARK: - Clip → Studio (§G)

    /// Open a freeform video clip in the shared multi-clip Studio editor, scoped to that clip. Reuses the
    /// session's one `StudioProject` (`StudioEntry.resolveProject`) — the same project the post-session
    /// detail and the module-level entry resolve — so the clip is editable now and as a reel later. The
    /// editor's own HR-load handles a still-live session (live watch+BLE fallback), so no manual flush.
    @MainActor private func presentStudio(_ clip: SessionMedia) {
        guard clip.kind == .video else { return }
        let sid = session.id
        let media = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        let project = StudioEntry.resolveProject(for: session, media: media, scope: [clip.id], context: context)
        studioClip = FreeformStudioPresentation(
            project: project, visibleClipMediaIDs: [clip.id], focusClipMediaID: clip.id,
            climbCaption: freeformClimbCaption(for: clip),
            // The clip is attached to a specific attempt (`assignedSetIndex` is 0-based) — thread the
            // 1-based attempt number so the editor can offer the "Attempt #" climb-tag option (prompt 10).
            suggestedAttemptNumber: clip.assignedSetIndex.map { $0 + 1 })
    }

    /// Whether this climb has ≥1 video clip (a `SessionMedia` assigned to it, `kind == .video`) — gates
    /// the "Edit all clips" menu item (prompt 10). Reads the session's persisted media for the exercise.
    private func hasVideoClips(_ ex: SessionExercise) -> Bool {
        let sid = session.id
        let exID = ex.id
        let media = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        return media.contains { $0.assignedExerciseID == exID && $0.kind == .video }
    }

    /// Open the shared Studio editor scoped to ALL of a climb's attempt video clips together (prompt 10).
    /// Gathers the climb's video `SessionMedia.id`s, resolves the session's single shared `StudioProject`
    /// (`StudioEntry.resolveProject`), and presents it scoped to those ids — so the per-clip edits already
    /// living on that shared project show together. `suggestedAttemptNumber` is nil here (the combined
    /// view spans many attempts, so there's no single attempt number to tag). No-op without a video clip.
    @MainActor private func presentStudioForClimb(_ ex: SessionExercise) {
        let sid = session.id
        let exID = ex.id
        let media = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        let clips = media.filter { $0.assignedExerciseID == exID && $0.kind == .video }
        guard let first = clips.first else { return }
        let project = StudioEntry.resolveProject(for: session, media: media, scope: Set(clips.map(\.id)),
                                                 context: context)
        let parts = [ex.displayName, ex.climbGradeLabel].compactMap { $0?.isEmpty == false ? $0 : nil }
        studioClip = FreeformStudioPresentation(
            project: project, visibleClipMediaIDs: Set(clips.map(\.id)), focusClipMediaID: first.id,
            climbCaption: parts.isEmpty ? nil : parts.joined(separator: " · "),
            suggestedAttemptNumber: nil)
    }

    /// The climb-name caption ("Cave Roof · V5") for a clip assigned to a freeform `.climbAttempt`
    /// exercise (prompt 09): name · grade, dropping either piece when blank. `nil` when the clip isn't
    /// assigned to a climb — so the editor's Kilter (`resolvedClimbUUID`) path is untouched.
    private func freeformClimbCaption(for clip: SessionMedia) -> String? {
        guard let exID = clip.assignedExerciseID,
              let ex = session.exercises.first(where: { $0.id == exID && $0.kind == .climbAttempt })
        else { return nil }
        let parts = [ex.displayName, ex.climbGradeLabel].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Open the WHOLE session in the shared Studio editor — the completion summary's "Turn N clips into a
    /// reel" CTA (Phase 7). Reuses the same one `StudioProject` (`StudioEntry.resolveProject`) the
    /// per-clip path and the post-session detail resolve, with no clip filter so every clip is on the
    /// reel timeline. No-op when the session has no video clip (the CTA is hidden in that case anyway).
    @MainActor private func presentSessionStudio() {
        let sid = session.id
        let media = (try? context.fetch(FetchDescriptor<SessionMedia>(
            predicate: #Predicate { $0.sessionID == sid }))) ?? []
        guard media.contains(where: { $0.kind == .video }) else { return }
        let project = StudioEntry.resolveProject(for: session, media: media, context: context)
        studioClip = FreeformStudioPresentation(
            project: project, visibleClipMediaIDs: nil, focusClipMediaID: nil)
    }

    // MARK: - Live Activity

    /// Push the current freeform state to the Live Activity so the Lock Screen / Dynamic Island show
    /// live HR, the exercise being worked (the most recently added), and the paused state — instead of
    /// the stale seed. The exercise label is the latest non-skipped exercise (a freeform logbook has no
    /// fixed cursor); `setProgress` stays empty since there's no "Set N of M" target. No-op where Live
    /// Activities are unavailable; the controller diffs/throttles so a ~1 Hz HR stream is rate-limited.
    private func pushLiveActivity() {
        let current = session.exercises.last { !$0.skipped }
        let name = current.map { resolver.name(for: $0.exerciseId, override: $0.displayName) } ?? "Workout"
        let profile = app.userProfile.profile
        let ready = RecoveryReadiness.evaluate(currentBpm: app.liveWorkout.latestHR,
                                               restBpm: profile.restingBound,
                                               maxBpm: profile.resolvedMaxHR).state == .ready
        app.liveActivity.update(WorkoutLiveSnapshot(
            startedAt: session.startedAt,
            hrBpm: app.liveWorkout.latestHR.map { Int($0.rounded()) },
            exerciseName: name,
            setProgress: "",
            paused: app.liveWorkout.isPaused,
            recoveryReady: ready))
    }

    // MARK: - Pause

    private var isPaused: Bool { app.liveWorkout.isPaused }
    private func togglePause() {
        if isPaused { app.liveWorkout.resume() } else { app.liveWorkout.pause() }
        Haptics.tap()
    }
}

/// A freeform clip opened in the shared Studio editor (§G), scoped to that one clip. Mirrors the
/// session-detail / Kilter presentation structs; held in `@State` and presented via `fullScreenCover`.
private struct FreeformStudioPresentation: Identifiable {
    let id = UUID()
    let project: StudioProject
    /// `nil` = whole session; `[clip.id]` = one clip (filters the timeline by `TimelineClip.sessionMediaID`).
    let visibleClipMediaIDs: Set<UUID>?
    /// Pre-selects the tapped clip on open.
    let focusClipMediaID: UUID?
    /// The freeform climb's caption ("Cave Roof · V5") when the tapped clip belongs to a `.climbAttempt`
    /// exercise (prompt 09) — threaded to the editor so the user can drop the climb's NAME as a lower-third
    /// overlay even without a Kilter `KilterLogEntry`. `nil` for non-climb clips / the whole-session reel.
    var climbCaption: String? = nil
    /// The 1-based attempt number the focused clip belongs to (prompt 10), threaded so the editor can offer
    /// a user-toggleable "Attempt #" option on the climb-name tag. `nil` when the clip isn't a single climb
    /// attempt (whole-session reel / non-climb / the combined "Edit all clips" view spanning many attempts).
    var suggestedAttemptNumber: Int? = nil
}

/// Remove match / drill / exercise / climb waiting for its confirmation (prompt 263).
private struct PendingRemoval {
    let exerciseID: UUID
    let prompt: LiveRemovalPrompt
}

/// A climb being EDITED (prompt 09): the climb's `id` to overwrite + the prefill snapshot for the sheet.
/// `Identifiable` so it drives a `.sheet(item:)` (re-presents per climb without a stale binding).
private struct EditClimbTarget: Identifiable {
    let exerciseID: UUID
    let initial: AddClimbParams
    var id: UUID { exerciseID }
}

/// The "Edit details" target for a strength exercise (Workout-Type Parity, strength polish) — the catalog
/// name (placeholder), the prefilled params, and the cross-session last set (the "Last time" chip).
private struct EditStrengthTarget: Identifiable {
    let exerciseID: UUID
    let catalogName: String
    let initial: AddStrengthParams
    let lastReps: Int?
    let lastWeight: Double?
    let lastUnit: WeightUnit?
    var id: UUID { exerciseID }
}

/// Which exercise a new set/attempt is being logged into (drives the `LogSetSheet`). Carries the
/// catalog `exerciseId` too so the sheet can pull the cross-session prefill for that exercise. (§B)
private struct LogTarget: Identifiable {
    let exerciseID: UUID
    let kind: SetKind
    let exerciseId: String
    /// The timed exercise's structure (Phase 5) — lets the `.duration` log sheet arm the stopwatch to
    /// count DOWN for a max-hang / count-down target instead of always counting up. `nil` for non-timed.
    var timedSpec: TimedExerciseSpec? = nil
    var id: UUID { exerciseID }
}

/// Which structured timed exercise the interval runner is open for (drives `StructuredTimedRunner`, Quick
/// Session redesign Phase 6). Carries the resolved display name + the spec the runner unrolls.
private struct IntervalRunTarget: Identifiable {
    let exerciseID: UUID
    let spec: TimedExerciseSpec
    let name: String
    var id: UUID { exerciseID }
}

/// What the person tapped in focus mode while the inline timer was running, and the seconds on its clock.
private struct FocusLeave {
    enum Destination {
        case finish
        case normalView(UUID)
        case step(UUID)
    }
    let to: Destination
    let seconds: TimeInterval
}

/// Which simple timed exercise the full-screen hold timer is open for (prompt 342). `id` is per
/// presentation, so timing the same exercise again presents the cover afresh.
private struct HoldTimerTarget: Identifiable {
    let id = UUID()
    let exerciseID: UUID
}

/// Which climb a timed attempt is being logged into (drives the `TimedAttemptCover`). Carries the
/// climb's type so the cover's outcome buttons relabel for routes; the name/grade/attempt-number are
/// resolved from the session at presentation. (Quick Session redesign Phase 2)
private struct TimedAttemptTarget: Identifiable {
    let exerciseID: UUID
    let type: ClimbType
    var id: UUID { exerciseID }
}

/// The "Time this set" target for a strength/generic exercise (Workout-Type Parity Phase 3) — the
/// exercise to time + the reps/weight seed the `TimedSetCover` opens with. `id` is per-presentation (not
/// the exercise id) so re-timing the same exercise re-presents the cover.
private struct TimedSetTarget: Identifiable {
    let id = UUID()
    let exerciseID: UUID
    let reps: Int
    let weight: Double
    let unit: WeightUnit
}

/// The "Log a leg" target for a running entity (Workout-Type Parity Phase 4).
private struct RunLegTarget: Identifiable {
    let id = UUID()
    let exerciseID: UUID
}

/// The exercise a plan-editor sheet is open for (prompt 109).
private struct PlanEditTarget: Identifiable {
    let exerciseID: UUID
    var id: UUID { exerciseID }
}

/// The exercise a history drawer is open for (prompt 109).
private struct HistoryTarget: Identifiable {
    let exerciseID: UUID
    var id: UUID { exerciseID }
}

/// The catalog exercise a guide drawer (photos + how-to) is open for (prompt 109).
private struct GuideTarget: Identifiable {
    let exercise: Exercise
    var id: String { exercise.id }
}

/// How a `.duration` set's seconds are entered: time it live with the stopwatch (default), or type
/// minutes/seconds. Both write the same `minutes`/`seconds` state the save path reads. (workout-with-timer PR 2)
private enum DurationInputMode: String, CaseIterable, Identifiable {
    case timer, manual
    var id: String { rawValue }
    var label: String {
        switch self {
        case .timer: return "Timer"
        case .manual: return "Manual"
        }
    }
}

/// A focused sheet to log one set/attempt, with fields that adapt to the exercise's `SetKind`. Builds a
/// `SetLog` and hands it back; the player stamps `completedAt` and appends it.
private struct LogSetSheet: View {
    let kind: SetKind
    let unit: WeightUnit
    /// The timed exercise's structure (Phase 5) — arms the duration stopwatch to count DOWN for a
    /// max-hang / count-down target; `nil` (or an open count-up) keeps the count-up behavior.
    let timedSpec: TimedExerciseSpec?
    let onAdd: (SetLog) -> Void

    @Environment(\.dismiss) private var dismiss

    // reps & weight
    @State private var reps = ""
    @State private var weight = ""
    @State private var unitSel: WeightUnit
    // duration — Timer (live `StopwatchView`) or Manual (Min/Sec fields); a Stop capture fills the same
    // `minutes`/`seconds` the Manual fields write, so `build()` stays one expression. (workout-with-timer PR 2)
    @State private var durationMode: DurationInputMode = .timer
    @State private var timerRunning = false
    @State private var minutes = ""
    @State private var seconds = ""
    // climb
    @State private var grade = ""
    @State private var status: KilterAscentStatus = .sent
    @State private var tries = 1
    // climb — OPTIONAL per-attempt timer (workout-with-timer PR 4): off by default so quick logging is
    // unchanged. When on, a StopwatchView(.countUp) Stop capture fills `climbDurationSec`, which `build()`
    // writes into the (otherwise-unused-for-climbs) SetLog.durationSec. `climbTimerRunning` gates the
    // disclosure toggle while running so it can't be collapsed mid-run (tearing down the timer without a
    // Stop, silently dropping the capture — the timed-set lesson).
    @State private var climbTimed = false
    @State private var climbTimerRunning = false
    @State private var climbDurationSec: Double?

    init(kind: SetKind, unit: WeightUnit, prefill: LastSetLookup.LastTime?,
         timedSpec: TimedExerciseSpec? = nil,
         onAdd: @escaping (SetLog) -> Void) {
        self.kind = kind
        self.unit = unit
        self.timedSpec = timedSpec
        self.onAdd = onAdd
        // Prefill the reps/weight/unit from the last time this exercise was done (§B) so the "log
        // something different" sheet opens on the user's last values to tweak, not blank.
        _unitSel = State(initialValue: prefill?.unit ?? unit)
        _reps = State(initialValue: prefill?.reps.map(String.init) ?? "")
        _weight = State(initialValue: prefill?.weight.map(SetMeasure.formatWeight) ?? "")
    }

    @FocusState private var keypadFocused: Bool

    /// The stopwatch mode for the duration timer: count DOWN from the target for a max-hang / count-down
    /// spec (so the dial shows the prescribed hold draining), else count up (the open default).
    private var durationStopwatchMode: StopwatchTiming.Mode {
        guard let spec = timedSpec, spec.mode == .maxHang || spec.mode == .countDown, spec.workSec > 0
        else { return .countUp }
        return .countDown(targetSec: TimeInterval(spec.workSec))
    }

    var body: some View {
        NavigationStack {
            Form {
                switch kind {
                case .repsWeight:
                    TextField("Reps", text: $reps).keyboardType(.numberPad)
                        .focused($keypadFocused)
                        .accessibilityIdentifier("logset.reps")
                    HStack {
                        TextField("Weight", text: $weight).keyboardType(.decimalPad)
                            .focused($keypadFocused)
                            .accessibilityIdentifier("logset.weight")
                        Picker("Unit", selection: $unitSel) {
                            ForEach(WeightUnit.allCases) { Text($0.display).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(width: 110).labelsHidden()
                    }
                case .duration:
                    Picker("Input", selection: $durationMode) {
                        ForEach(DurationInputMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    // Lock the mode while the stopwatch runs: switching to Manual would remove the
                    // StopwatchView, whose onDisappear cancels the ticker without a Stop — silently
                    // dropping the capture. The user must Stop first (onStop fills Min/Sec).
                    .disabled(timerRunning)
                    .accessibilityIdentifier("logset.durationMode")
                    switch durationMode {
                    case .timer:
                        // Press Start → do the hold → Stop captures the ELAPSED seconds held into the same
                        // minutes/seconds the save path reads (PR 1's StopwatchView). For a max-hang /
                        // count-down target the dial counts DOWN from `workSec` (Phase 5) — the captured
                        // value is still the elapsed time held, so logging is unchanged; the structured
                        // repeaters/tabata/emom runner is Phase 6.
                        StopwatchView(mode: durationStopwatchMode) { elapsed in
                            let split = SetMeasure.splitDuration(elapsed)
                            minutes = split.minutes
                            seconds = split.seconds
                        } onRunningChange: { timerRunning = $0 }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        // NOTE: no .accessibilityIdentifier on the StopwatchView itself — on iOS 26 that
                        // collapses the composite view into one accessibility element and hides its inner
                        // `stopwatch.toggle` button from XCUITest. The test queries the child ids directly.
                    case .manual:
                        HStack {
                            TextField("Min", text: $minutes).keyboardType(.numberPad)
                                .focused($keypadFocused)
                            Text(":").foregroundStyle(.secondary)
                            TextField("Sec", text: $seconds).keyboardType(.numberPad)
                                .focused($keypadFocused)
                        }
                        .accessibilityIdentifier("logset.duration")
                    }
                case .climbAttempt:
                    TextField("Grade (e.g. V4, 6c)", text: $grade)
                        .accessibilityIdentifier("logset.grade")
                    Picker("Outcome", selection: $status) {
                        ForEach(KilterAscentStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Stepper("Attempts: \(tries)", value: $tries, in: 1...50)
                    // Optional: time how long the attempt took (the climb-side analogue of the timed-set
                    // timer, PR 2). Off by default → existing quick-logging is unchanged; the leaf Toggle
                    // is locked while the stopwatch runs so it can't tear the timer down without a Stop.
                    Toggle("Time the attempt", isOn: $climbTimed)
                        .disabled(climbTimerRunning)
                        .accessibilityIdentifier("logset.climbTimerToggle")
                    if climbTimed {
                        // Stop captures the elapsed seconds into `climbDurationSec`, which `build()` writes
                        // into SetLog.durationSec (the count-up StopwatchView from PR 1; same consumer
                        // shape as the timed-set Timer mode). NOTE: no .accessibilityIdentifier on the
                        // StopwatchView itself — on iOS 26 that collapses the composite into one element
                        // and hides its inner `stopwatch.toggle`; the test queries the child ids directly.
                        StopwatchView(mode: .countUp) { elapsed in
                            climbDurationSec = elapsed > 0 ? elapsed : nil
                        } onRunningChange: { climbTimerRunning = $0 }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(kind.addLabel)
            .keypadDoneToolbar($keypadFocused)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { onAdd(build()); dismiss() }
                        .disabled(!SetMeasure.hasInput(build(), kind: kind))
                        .accessibilityIdentifier("logset.add")
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func build() -> SetLog {
        switch kind {
        case .repsWeight:
            return SetLog(actualReps: Int(reps.trimmingCharacters(in: .whitespaces)),
                          actualWeight: Double(weight.replacingOccurrences(of: ",", with: ".")
                            .trimmingCharacters(in: .whitespaces)),
                          weightUnit: unitSel)
        case .duration:
            let total = (Double(minutes) ?? 0) * 60 + (Double(seconds) ?? 0)
            return SetLog(durationSec: total > 0 ? total : nil)
        case .climbAttempt:
            let g = grade.trimmingCharacters(in: .whitespaces)
            // Reuse `durationSec` for the optional per-attempt time (PR 4): nil unless the timer was used
            // and captured a non-zero hold, so untimed attempts log exactly as before.
            return SetLog(durationSec: climbTimed ? climbDurationSec : nil,
                          climbGradeLabel: g.isEmpty ? nil : g,
                          climbStatusRaw: status.rawValue, climbAttempts: tries)
        }
    }
}

/// Hosts the game-by-game Watch match on the pager (prompt 245): follows the current page, publishes each new state,
/// follows units logged on the phone, and ticks the break timer. A modifier so the pager's long body type-checks.
private struct RacketWatchHosting: ViewModifier {
    let matchID: UUID?
    let unitCount: Int
    let state: RacketWatchState?
    let sync: (UUID?, UUID?) -> Void
    let logged: (Bool) -> Void
    let tick: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: matchID, initial: true) { old, new in sync(old, new) }
            .onChange(of: unitCount) { _, _ in logged(false) }
            .onChange(of: state) { _, s in if let s { RacketWatchRelay.shared.publish(s) } }
            .onDisappear { sync(matchID, nil) }
            .task(id: matchID) {
                guard matchID != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    tick()
                }
            }
    }
}
