import Foundation
import Observation
import Photos
import OSLog
import SwiftData
import HighlightEngine

private let tuningLog = Logger(subsystem: "com.snappet.app", category: "FeedbackReplay")

/// App-wide state + the single place the engine and services are wired together.
/// Swapping the selector (HR → fusion) or config is a one-line change here.
@MainActor
@Observable
final class AppModel {
    /// Current Photo Library access. `.limited` means we can't auto-scan the library
    /// and must fall back to a manual picker (#60 §C).
    var photoAccess: PHAuthorizationStatus = .notDetermined
    var photosLimited: Bool { photoAccess == .limited }

    let health = HealthKitService()
    let photos = PhotoLibraryService()
    /// WorkoutTracker session-scoped media tagging (B1): auto-discovery by capture-time
    /// window + manual PHPicker add. Distinct from `photos`, the flagship reels path.
    let sessionMedia = SessionMediaService()
    let feedback = FeedbackStore.make(arguments: CommandLine.arguments)   // FeedbackSink → disk (training data); scratch on a test launch
    /// On-device Vision scene scorer (#83 Step 1): saliency + sharpness + face/body presence per sampled
    /// frame → a scalar `visualScore` for the fusion's scene term. Platform I/O lives here; only the
    /// scalar crosses into the engine.
    let sceneScorer = SceneScorer()

    /// The user's on-device HR profile (age / resting / max / weight / sex), shared by **both** apps
    /// (WorkoutTracker + Kilter) so personalized zones, `%HRR`, effort, and the HR-based calorie
    /// estimate are computed off one source of truth. Empty until the user fills it in Settings →
    /// then `resolvedMaxHR` replaces the fixed `HeartRateZone.defaultMaxHR` (fitness-band Phase 2).
    let userProfile = UserProfileStore()

    /// Live workout metrics for WorkoutTracker, behind a pluggable `MetricsSource` (A3).
    /// The coordinator holds an Apple-Watch source (A1, `WCSession`) **and** a generic BLE
    /// heart-rate-band source (`0x180D`/`0x2A37`, CoreBluetooth) and forwards the active
    /// one — HR can come from either, picked in `WorkoutSettingsView`. The property keeps
    /// its A1 name so A2/A4 call sites don't churn. Distinct from `health`, which is the
    /// post-hoc (completed-workout) path.
    let liveWorkout = LiveMetricsCoordinator()

    /// Drives the WorkoutTracker **Live Activity** (Lock Screen + Dynamic Island): overall
    /// timer + live HR + current exercise. Started/ended alongside `liveWorkout` from the
    /// session lifecycle in `WorkoutHomeView`; updated as HR/exercise change. No-ops where
    /// ActivityKit/Live Activities are unavailable or unauthorized (live-workout-studio A2).
    let liveActivity = LiveActivityController()

    /// Speaks a workout timer's end aloud ("Time's up. Next up, …" — prompt 342). The player decides what
    /// to say with the pure `TimerCue`; this only speaks it.
    let spokenCues = SpokenCueService()

    /// Drives the **Kilter climbing-session Live Activity** (Lock Screen + Dynamic Island):
    /// overall timer + live HR + current climb. Started/ended alongside `liveWorkout` from the
    /// Kilter session lifecycle (`KilterSessionManager`). A dedicated controller (not the workout
    /// one) so the two activity types stay separate (decisions.md 2026-06-06). No-ops where
    /// ActivityKit/Live Activities are unavailable or unauthorized.
    let kilterLiveActivity = KilterLiveActivityController()

    /// Tracks the **active Kilter board session** (grouping, per-climb timing, live HR + Live Activity).
    /// Owned here — not as `@State` on `KilterRootView` — so it survives navigating out of and back into
    /// the Kilter module (the root is a `navigationDestination` that SwiftUI destroys on pop); combined
    /// with `recover(in:)` on appear/relaunch, the persisted open session never goes stale. Bound to the
    /// live services once, in `init` below — NOT in `KilterRootView.onAppear`, because deep links can
    /// land past the root (Home's "Plan tonight's session" → `KilterPlanView`) and a session started
    /// there must never run unbound (no live HR / Live Activity / media) (#71 pre-merge review).
    let kilterSessions = KilterSessionManager()

    /// Household sync between phones on the local network (household prompt 02). Configured with the
    /// store once the container exists; started/stopped by the shell's scene phase.
    let householdSync = HouseholdPeerService()
    @ObservationIgnored private var householdStoreInstance: HouseholdStore?

    /// The app's one household store (created with the household on first open of the mini-app).
    func householdStore() -> HouseholdStore? {
        if let householdStoreInstance { return householdStoreInstance }
        guard let context = modelContainer?.mainContext else { return nil }
        let store = HouseholdStore(context: context)
        householdStoreInstance = store
        // The widget, watch and power-hour Live Activity follow every change (household prompt 04).
        store.onReload = { HouseholdSurfaces.shared.publishSoon() }
        HouseholdSurfaces.shared.publishSoon()
        householdSync.evaluate()
        return store
    }

    /// The store only if a household already exists: the sync service must never create one.
    func existingHouseholdStore() -> HouseholdStore? {
        if let householdStoreInstance { return householdStoreInstance }
        guard let context = modelContainer?.mainContext, HouseholdStore.active(context: context) != nil else { return nil }
        return householdStore()
    }

    /// After a backup restore swaps the rows underneath it.
    func resetHouseholdStore() {
        householdStoreInstance = nil
        householdSync.evaluate()
    }

    /// Local notifications for a backgrounded / minimized workout (e.g. "rest complete"), so the
    /// session can still reach the notification bar alongside the Live Activity. No-ops when
    /// unauthorized (live-workout-studio next pass).
    let workoutNotifications = WorkoutNotifications()

    /// The single owner of the screen's auto-lock override during a workout (prompt 135): the player
    /// and every running timer take named holds; the flag is derived from them + the user's mode.
    let screenAwake = ScreenAwakeController()

    /// The force sensor (prompt 145): a Tindeq Progressor over Bluetooth — or a fake under UI tests, since
    /// the simulator has no Bluetooth. Idle (radio off) until the user pairs one or a hang protocol starts
    /// with one remembered.
    let forceSensor: any ForceSensorSource =
        CommandLine.arguments.contains("-uiTestFakeForceSensor") ? FakeForceSensor() : TindeqProgressorSource()
    /// Measured (or typed) max per hand for "% of max" targets (prompt 145). UI-test launches write to a
    /// scratch suite, so a test run on a real phone can never overwrite the user's max (the prompt-133 rule).
    /// The scratch suite starts empty on every such launch (prompt 289): it used to keep what the last test run
    /// typed, so a max left by an interrupted run was already in the field of the next one ("52" became "525").
    let forceMax = ForceMaxStore(defaults: UITestStore.onTestLaunch
                                 ? ForceMaxStore.emptyScratchDefaults() : .standard)
    /// Scheduled-routine reminders (prompt 136) — and the app's notification delegate, installed in
    /// `init` so a cold start from a tapped "Start now" / "Skip today" action is delivered.
    let routineReminders = RoutineReminders()

    /// The Pomodoro countdown engine. Owned here — not as `@State` on `PomodoroRootView` —
    /// so popping back to the Apps grid no longer kills a running focus session (the same
    /// stale-on-pop fix as `kilterSessions`, issue #70). The view still wires its
    /// store-dependent `onFocusCompleted` on appear.
    let pomodoro = PomodoroTimer()
    /// Phase-end alerts for a backgrounded / locked phone (scheduled at phase start,
    /// cancelled on pause/reset) + the Lock Screen / Dynamic Island countdown. Driven
    /// entirely off `pomodoro.onScheduleChanged` in `init` so they can't drift from the timer.
    let pomodoroNotifications = PomodoroNotifications()
    let pomodoroLiveActivity = PomodoroLiveActivityController()
    /// Whether `PomodoroRootView` is on screen — hides the App Library's "focus running"
    /// re-entry chip while the user is already looking at the timer.
    var pomodoroScreenVisible = false

    /// Whether any Kilter module screen is on screen (the root stays in the nav stack while deeper
    /// Kilter screens are pushed) — hides the App Library's Kilter "session running" re-entry chip
    /// while the user is already inside Kilter (where the in-module session bar / plan-home own the
    /// lifecycle). Set by `KilterRootView` on appear/disappear, mirroring `pomodoroScreenVisible`.
    var kilterScreenVisible = false

    init() {
        // Mirror the current Photos grant on launch (synchronous, cheap) so `.limited`-aware UI
        // (the reel toolbar's add-clips button, session-detail hints) is right from first render.
        // Requests still update it (`photos.requestAccess()` call sites).
        photoAccess = photos.currentStatus
        routineReminders.install()

        // Wire the Kilter session manager to its sibling live services HERE, where all four are
        // constructed — not in a view's `onAppear` — so binding can't depend on appear order:
        // every path that can start a session (root entry, the Home plan deep link, future QR
        // links) gets live HR + the Live Activity + media discovery (#71 pre-merge review).
        kilterSessions.bind(liveWorkout: liveWorkout,
                            liveActivity: kilterLiveActivity,
                            media: sessionMedia,
                            userProfile: userProfile,
                            health: health)

        // Capture the services (not self), and the timer weakly — the closure is stored on
        // the timer itself, so a strong capture would be a retain cycle.
        pomodoro.onScheduleChanged = { [pomodoroNotifications, pomodoroLiveActivity, weak pomodoro] phase, endDate in
            if let endDate, let pomodoro {
                // Two boundaries stay scheduled (this phase's end + the next phase's end):
                // the app can't schedule while suspended, so a phone locked through a whole
                // focus block still gets the "break's over" alert that follows it.
                let nextPhase: PomodoroPhase = phase == .focus ? .breakTime : .focus
                let nextLength = TimeInterval((phase == .focus ? pomodoro.breakMinutes : pomodoro.focusMinutes) * 60)
                pomodoroNotifications.scheduleBoundaries([
                    (phase, endDate),
                    (nextPhase, endDate.addingTimeInterval(nextLength)),
                ])
                pomodoroLiveActivity.sync(isFocus: phase == .focus, endDate: endDate,
                                          phaseSeconds: pomodoro.phaseDuration)
            } else {
                pomodoroNotifications.clear()
                pomodoroLiveActivity.end()
            }
        }

        // Relaunch after termination mid-session: the Lock Screen may still hold a live,
        // correct countdown (the OS owns it). Re-attach and rebuild the timer from its
        // absolute end while the phase is still ahead; past the end, clean up the orphan
        // (the elapsed focus can't be retro-logged — the store isn't reachable here).
        // Not on a test launch (prompt 320): the running focus on the Lock Screen is the person's, and adopting
        // it would let the test pause or end it.
        if !UITestStore.onTestLaunch, let orphan = pomodoroLiveActivity.adoptRunning() {
            if orphan.endDate.timeIntervalSinceNow > 0 {
                pomodoro.restore(phase: orphan.isFocus ? .focus : .breakTime, endDate: orphan.endDate)
            } else {
                pomodoroLiveActivity.end()
                pomodoroNotifications.clear()
            }
        }
    }

    /// Replay-derived fusion weighting, recomputed on launch (`RootShell`) from the user's OWN
    /// `highlight-feedback.jsonl` (`FeedbackStore.exportAll()` — its first caller). `nil` until enough
    /// endorsed feedback exists, so the blend changes ONLY from replayed data, never from intuition
    /// (project.md invariant). Consumed by the scene fusion once a real vision signal exists (#83 Step 1).
    private(set) var feedbackTuning: FeedbackReplay.TunedWeighting?

    /// Re-run the offline tuner ON DEVICE over the local feedback log: read every logged event, replay
    /// it into per-config stats, and derive the data-driven weighting. Pure engine logic (`FeedbackReplay`,
    /// parity-tested vs the Python harness); this method is the thin on-device I/O edge.
    func recomputeFeedbackTuning() {
        let stats = FeedbackReplay.replay(feedback.exportAll())
        guard !stats.isEmpty else { return }
        feedbackTuning = FeedbackReplay.tunedWeighting(from: stats)
        tuningLog.info("On-device feedback replay: \(FeedbackReplay.recommend(stats), privacy: .public)")
    }

    /// The active engine. Default = best-guess HR selector + per-activity presets.
    /// Later: `FusionSelector.hrLeaning(scene:)` once a vision pipeline exists.
    /// Computed (HighlightEngine is a cheap Sendable value) so callers get a copy —
    /// no stored main-actor property to trip Swift 6 isolation across the view layer.
    var engine: HighlightEngine {
        HighlightEngine(
            selector: HRHighlightSelector(),
            // Uncapped: reels keep every featured clip. Paired with the `.fullLength()` config the
            // reel paths pass to `generate`, clips also play in full (no per-clip trim) — the user
            // didn't want a length limit on session videos (decisions.md 2026-06-05).
            planner: ReelPlanner(targetDuration: nil),
            feedback: feedback
        )
    }

    /// The engine variant that **boosts achievement windows** (fitness-band Phase 4): sent-climb
    /// windows (Kilter) / peak-effort set windows (WorkoutTracker), in seconds from session start, so
    /// the auto-reel features the achievement, not just the raw HR peak. Empty `windows` ⇒ the
    /// effort term is 0 everywhere ⇒ identical to `engine` (HR-only) — the gated, no-change default.
    /// `scene` carries the real Vision visual scores (#83 Step 1). The scene term is added to the fusion
    /// ONLY when `feedbackTuning` exists — i.e. once the user's replayed feedback justifies a weighting
    /// (project.md: weights change only from replayed feedback). Without tuning the blend is exactly
    /// today's HR + effort, so adding the seam is a no-op until the data earns it.
    func engine(boosting windows: [ClosedRange<Double>],
                scene: SceneHighlightSelector = SceneHighlightSelector()) -> HighlightEngine {
        var parts: [(any HighlightSelector, Double)] = [
            (HRHighlightSelector(), feedbackTuning?.hrWeight ?? 0.6),
            (EffortAlignedSelector(windows: windows), 0.4),
        ]
        if let tuning = feedbackTuning {
            parts.append((scene, tuning.sceneWeight))
        }
        return HighlightEngine(
            selector: FusionSelector(parts),
            planner: ReelPlanner(targetDuration: nil),
            feedback: feedback
        )
    }

    /// Build the scene selector for a workout's media. Runs the Vision scorer ONLY when a replay-derived
    /// weighting exists (else the scene term wouldn't be added anyway — skip the cost). The resulting
    /// scalar `visualScore` is the only thing that crosses into the platform-free engine.
    /// Bounded (prompt 323): a few frames per clip, a cap per reel and a wall-clock limit
    /// (`SceneSampling.Budget.standard`), off the main actor, cached per asset version — a reel with
    /// feedback tuning used to wait minutes here.
    func sceneSelector(for workout: Workout) async -> SceneHighlightSelector {
        guard feedbackTuning != nil else { return SceneHighlightSelector() }
        guard let score = await sceneScorer.visualScore(for: workout.media) else { return SceneHighlightSelector() }
        return SceneHighlightSelector(visualScore: score)
    }

    // MARK: - Apple Watch workouts → Clips (watch-workouts-clips)

    /// The shared store, handed in by `SnappetApp` after the container is built — so the Apple Watch
    /// import can reconcile from a background HealthKit callback (P2), where no SwiftUI environment
    /// context is available. `nil` only in the brief window before `SnappetApp` attaches it.
    var modelContainer: ModelContainer?
    /// Guards against registering the HealthKit observer more than once across foreground cycles.
    private var watchObserverStarted = false

    /// Keep every clip's link to its Photos asset alive (cloud-connect P1, prompt 265): stamp the
    /// cross-device identifier + fingerprint while the asset resolves, and re-link rows whose
    /// `localIdentifier` died (deleted / freed-up asset, restore onto a new phone). Idempotent;
    /// no-ops without full Photos access and never prompts. Runs on launch, foreground and restore.
    func reconcileMediaLinks() async {
        guard let context = modelContainer?.mainContext else { return }
        guard !sessionIsRunning() else { return }   // a library scan can wait for the session to end (prompt 279)
        let report = await MediaLinkService().reconcile(context: context)
        // Only a pass that could SEE the library knows what is missing; a no-op pass (no / limited
        // Photos access) leaves the last answer alone.
        // A clip with a copy in the vault still plays, so it is not "missing" (prompt 269).
        if report.libraryVisible { mediaLinks.missing = report.missing.filter { !mediaVault.contains($0.id) } }
    }

    /// A workout or board session is on right now (prompt 279): its Live Activity is up, or the store
    /// holds an unfinished session that started recently. Cloud work waits for it to end.
    func sessionIsRunning() -> Bool {
        var starts: [Date] = []
        if let context = modelContainer?.mainContext {
            var workouts = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.completedAt == nil },
                                                           sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
            workouts.fetchLimit = 1
            var boards = FetchDescriptor<KilterSession>(predicate: #Predicate { $0.endedAt == nil },
                                                        sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
            boards.fetchLimit = 1
            starts += ((try? context.fetch(workouts)) ?? []).map(\.startedAt)
            starts += ((try? context.fetch(boards)) ?? []).map(\.startedAt)
        }
        return SessionQuietTime.isRunning(unfinishedStarts: starts,
                                          liveActivityRunning: liveActivity.isRunning || kilterLiveActivity.isRunning,
                                          now: .now)
    }

    // MARK: - Clip vault (cloud-connect P4, prompt 269)

    /// Opt-in copies of clips in the person's Google Drive, and footage brought back from Google Photos.
    let mediaVault = AppModel.makeMediaVault(arguments: CommandLine.arguments, google: GoogleAccount.shared)

    /// How the app builds its clip copies for these arguments (prompt 320; unit-tested: `TestLaunchWiringTests`).
    /// On a test launch: the test's own Google account (never signed in to the person's, no network), an emptied
    /// scratch suite instead of the real copies index, and scratch cache and poster folders. So "Move to trash",
    /// "Remove all copies", per-clip remove and free-up space cannot reach the person's Drive, and their index is
    /// never compared with the test store. Photos changes are limited further by `TestLaunchAssets`.
    static func makeMediaVault(arguments: [String], google: GoogleAccount) -> MediaVaultService {
        guard UITestStore.isTestLaunch(arguments) else { return MediaVaultService() }
        let suite = "uitest.mediavault"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-mediavault", isDirectory: true)
        try? FileManager.default.removeItem(at: scratch)
        return MediaVaultService(
            defaults: UserDefaults(suiteName: suite) ?? .standard,
            account: .init(isSignedIn: { google.isSignedIn }, grants: { google.grants($0) }),
            google: GoogleAuthorizedHTTP(accessToken: { force in try await google.accessToken(forceRefresh: force) },
                                         http: OfflineGoogleHTTP()),
            network: { .wifi },
            cacheDirectory: scratch.appendingPathComponent("ClipVault", isDirectory: true),
            posterDirectory: scratch.appendingPathComponent("ClipPosters", isDirectory: true))
    }

    private let networkWatch = CloudBackupNetworkWatch()

    /// Set by the shell from the scene phase. A network change in the background starts nothing: a
    /// backup cannot finish there (prompt 279).
    @ObservationIgnored var appIsActive = true

    /// The connection became a different kind while the app is open: look again (prompt 293). The
    /// passes keep their own rules — Wi-Fi only, Low Data Mode, a running session.
    func startNetworkWatch() {
        guard TestLaunchIsolation.cloudCopiesRun(CommandLine.arguments) else { return }   // prompt 320
        networkWatch.start { [weak self] in
            guard let self else { return }
            await self.mediaVault.stopIfNoLongerAllowed()   // the clip being sent, if this network is not allowed
            await self.cloudBackup.stopIfNoLongerAllowed()   // and the backup
            guard self.appIsActive else { return }
            await self.runCloudBackup()
            await self.runMediaVault()
        }
    }

    private let sessionEndWatch = SessionEndWatch()

    /// The backup and the clip copies were held for a running session: run them once it has ended
    /// (prompt 292). Before this they stayed "paused" until the app next came to the front.
    private func resumeCloudWorkWhenTheSessionEnds() {
        sessionEndWatch.start(isRunning: { [weak self] in self?.sessionIsRunning() ?? false },
                              onEnd: { [weak self] in
                                  await self?.runCloudBackup()
                                  await self?.runMediaVault()
                              })
    }

    func runMediaVault() async {
        // Never on a test launch (prompt 320): copies go to the person's real Google Drive.
        guard TestLaunchIsolation.cloudCopiesRun(CommandLine.arguments) else { return }
        guard google.isConfigured, google.isSignedIn, let context = modelContainer?.mainContext else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-vaultStreamProbe") {   // device check, read-only (prompt 276)
            await mediaVault.streamProbe()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-vaultExtrasProbe") {   // device check on throwaway data only
            await mediaVault.extrasProbe(context: context)
            await reconcileMediaLinks()
            return
        }
        if UserDefaults.standard.bool(forKey: "vaultHoldCopies") {   // device UI checks: look, do not start a copy pass
            await mediaVault.refreshIndex()
            await mediaVault.refreshCoverage(context: context)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-vaultRoundTripProbe") {   // device check, frees ONE clip and brings it back
            await mediaVault.roundTripProbe(context: context)
            await reconcileMediaLinks()
            return
        }
        #endif
        if sessionIsRunning() {   // no listing, no copying while a session is on (prompt 279)
            if mediaVault.settings.keepCopies, mediaVault.settings.started {
                mediaVault.sayPausedForSession()
            }
            resumeCloudWorkWhenTheSessionEnds()
            return
        }
        if mediaVault.settings.keepCopies, mediaVault.settings.started {
            await mediaVault.runIfNeeded(context: context, sessionRunning: { [weak self] in self?.sessionIsRunning() ?? false })
            if sessionIsRunning() { resumeCloudWorkWhenTheSessionEnds() }   // a session started mid-pass and stopped it
        } else {
            await mediaVault.refreshIndex()
        }
        await mediaVault.refreshCoverage(context: context)
        mediaLinks.missing.removeAll { mediaVault.contains($0.id) }
    }

    /// Copy the Google Photos picks that match a missing clip into the vault.
    func importGooglePicks(_ picks: [GooglePickedItem]) async -> MediaVaultService.ImportResult {
        guard let context = modelContainer?.mainContext else { return .init() }
        let rows = MediaLinkService.rows(for: mediaLinks.missingIDs, context: context)
        let result = await mediaVault.importFromGoogle(picks, missing: rows,
                                                       placements: mediaVault.placements(context: context))
        mediaLinks.missing.removeAll { mediaVault.contains($0.id) }
        await mediaVault.refreshCoverage(context: context)
        return result
    }

    // MARK: - Cloud backup (cloud-connect P2, prompt 267)

    /// Automatic encrypted backup to the person's own cloud. OFF until they choose a destination.
    /// UI tests swap in a local folder + fixed key (`-uiTestCloudVault`): the simulator under test
    /// has no iCloud account.
    /// Any other test launch (prompt 320) gets a backup that cannot reach a cloud at all: no vault, an emptied
    /// scratch suite for its settings (so the real `cloudBackup.lastManifest` is never read or written) and a fixed
    /// key. On 2026-11-26 a seeded device run uploaded its test store to the person's Google Drive.
    let cloudBackup: CloudBackupService = AppModel.makeCloudBackup(arguments: CommandLine.arguments)

    /// How the app builds its backup for these launch arguments (unit-tested: `TestLaunchWiringTests`).
    static func makeCloudBackup(arguments: [String]) -> CloudBackupService {
        let testKey = FixedBackupKeyStore(key: .init(data: Data(repeating: 7, count: 32)))
        guard arguments.contains(TestLaunchIsolation.cloudVaultArgument) else {
            guard UITestStore.isTestLaunch(arguments) else { return CloudBackupService() }
            let suite = "uitest.cloudbackup.none"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            return CloudBackupService(defaults: UserDefaults(suiteName: suite) ?? .standard, vaultFor: { _ in nil },
                                      keys: testKey, network: { .wifi }, deviceName: "Test iPhone")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-cloud-vault")
        if arguments.contains("-uiTestCloudVaultReset") { try? FileManager.default.removeItem(at: folder) }
        let defaults = UserDefaults(suiteName: "uitest.cloudbackup") ?? .standard
        if arguments.contains("-uiTestCloudVaultReset") {
            defaults.removePersistentDomain(forName: "uitest.cloudbackup")
        }
        return CloudBackupService(defaults: defaults, vaultFor: { _ in FolderVault(directory: folder) },
                                  keys: testKey, network: { .wifi }, deviceName: "Test iPhone")
    }

    /// The Google account behind the Google Drive backup destination (prompt 268). Signed out, and
    /// hidden entirely, unless the build carries a Google client ID.
    let google = GoogleAccount.shared

    /// Set by `SnappetApp`: false while running on the in-memory fallback store (nothing to back up).
    var storeIsHealthy = true

    /// Upload a backup if one is due. Called on launch, foreground and background; cheap when off.
    func runCloudBackup(manual: Bool = false) async {
        guard TestLaunchIsolation.cloudBackupRuns(CommandLine.arguments) else { return }   // prompt 320
        guard let context = modelContainer?.mainContext else { return }
        if !manual, sessionIsRunning() { resumeCloudWorkWhenTheSessionEnds() }
        await cloudBackup.runIfNeeded(context: context, storeHealthy: storeIsHealthy, manual: manual,
                                      sessionRunning: sessionIsRunning(),
                                      stillInSession: { [weak self] in self?.sessionIsRunning() ?? false })
    }

    /// On launch: if this install holds no records yet and a backup exists, offer it.
    func checkCloudRestoreOffer() async {
        guard TestLaunchIsolation.cloudBackupRuns(CommandLine.arguments) else { return }   // prompt 320
        guard storeIsHealthy, let context = modelContainer?.mainContext,
              let file = try? SnappetBackup.snapshot(of: context) else { return }
        await cloudBackup.checkRestoreOffer(localUserRecordCount: file.userRecordCount)
    }

    /// Replace everything in the store with `file` — the one restore path, shared by the file
    /// importer and cloud restore. Detaches live `@Model` holders first (#68 review fix 2).
    func applyRestore(_ file: SnappetBackup.File, into context: ModelContext) throws {
        kilterSessions.detachForStoreRestore()
        try SnappetBackup.restore(file, into: context)
        mediaVault.storeWasReplaced()   // clips missing after a restore were not deleted by the person (prompt 274)
        HouseholdStore.rerollDevices(context: context)   // two phones restored from one backup must not collide
        HouseholdXP.shared.load(context: context)        // chore XP from the restored log (household 01)
        resetHouseholdStore()
        // Restored rows carry another install's Photos identifiers — re-link them now through
        // the cloud identifier / fingerprint the backup carried (prompt 265).
        Task { await reconcileMediaLinks() }
    }

    /// Download, open and apply a cloud backup. When it was made without heart-rate samples, re-read
    /// what Apple Health still holds for the restored sessions (best effort, never prompts).
    func restoreFromCloud(_ manifest: CloudBackupManifest, into context: ModelContext) async throws -> Int {
        let file = try await cloudBackup.download(manifest)
        try applyRestore(file, into: context)
        cloudBackup.noteRestored(manifest)
        if !manifest.includesHeartRate { Task { await refillHeartRateFromHealth(in: context) } }
        return file.recordCount
    }

    /// Sessions restored without samples get them back from Apple Health where it still has them.
    private func refillHeartRateFromHealth(in context: ModelContext) async {
        var wrote = false
        for session in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        where session.hrSeries.isEmpty {
            guard let end = session.completedAt, end > session.startedAt,
                  let samples = try? await health.heartRateSamples(start: session.startedAt, end: end),
                  !samples.isEmpty, !session.isDeleted else { continue }
            session.hrSeries = samples.map { HRPoint(t: $0.t, bpm: $0.bpm) }
            wrote = true
        }
        for session in (try? context.fetch(FetchDescriptor<KilterSession>())) ?? []
        where session.hrSeries.isEmpty {
            guard let end = session.endedAt, end > session.startedAt,
                  let samples = try? await health.heartRateSamples(start: session.startedAt, end: end),
                  !samples.isEmpty, !session.isDeleted else { continue }
            session.hrSeries = samples.map { HRPoint(t: $0.t, bpm: $0.bpm) }
            wrote = true
        }
        if wrote { try? context.save() }
    }

    /// Clips whose Photos asset is gone, as of the last reconcile pass (prompt 266) — what the Clips
    /// feed's "aren't on this phone" row and the "Find missing clips" sheet read.
    let mediaLinks = MediaLinkStatus()

    /// Attach hand-picked library assets to missing clips (prompt 266), then refresh `mediaLinks`.
    func relinkMissingClips(pickedIdentifiers: [String]) async -> MediaRelinkPlanner.Result {
        guard let context = modelContainer?.mainContext else { return .init() }
        let result = await MediaLinkService().attach(pickedIdentifiers: pickedIdentifiers, context: context)
        await reconcileMediaLinks()
        return result
    }

    /// Reconcile completed Apple Watch workouts into Clips — mint media-bearing anchors + attach late
    /// clips. Safe to call repeatedly (idempotent); drives the launch, foreground, and background paths.
    func reconcileWatchWorkouts() async {
        guard let context = modelContainer?.mainContext else { return }
        // NOTE (highlights P3): the retired Workout Reels onboarding was the fresh-install surface
        // that primed HealthKit read access; without a grant this import silently returns nothing.
        // Requesting HERE was tried and reverted — it fires on every launch until answered, which
        // pops an unsolicited system sheet at first open (against the value-first permissions rule)
        // and races UI tests. The remaining ask surfaces are the Gym Tracker's HR features
        // (`UserHRProfileView`); a contextual "Connect Apple Health" offer in Clips is the
        // follow-up that closes the gap intentionally.
        await WatchWorkoutImportService(health: health, sessionMedia: sessionMedia)
            .reconcile(context: context, profileMaxHR: userProfile.profile.resolvedMaxHR)
        // Same wake-ups: a wearable that synced since (Fitbit / Google Health …) fills in HR (prompt 203).
        await backfillWorkoutHR()
        fileRacketDoublesOnce()
    }

    /// Once (2026-10-26): matches logged before singles and doubles were split are re-filed — a match with a
    /// partner moves to "<sport> doubles". New and edited matches are filed as they're saved.
    func fileRacketDoublesOnce() {
        let flag = "racket.doublesSplit.v1"
        guard !UserDefaults.standard.bool(forKey: flag), let context = modelContainer?.mainContext else { return }
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        var changed = false
        for s in sessions where s.exercises.contains(where: \.isRacketMatch) {
            var exercises = s.exercises
            var touched = false
            for i in exercises.indices where RacketStats.applyMatchIdentity(&exercises[i]) { touched = true }
            if touched { s.exercises = exercises; changed = true }
        }
        if changed { try? context.save() }
        UserDefaults.standard.set(true, forKey: flag)
    }

    /// Back-fill finished gym sessions' heart rate from Apple Health (prompt 203): any wearable that writes
    /// HR to Health — not just an Apple Watch streaming live — ends up on the session, its per-game splits
    /// and its clips. Runs on launch / foreground / HealthKit wake (via `reconcileWatchWorkouts`) and when a
    /// session's detail opens (`sessionID`). Idempotent: `WorkoutHRBackfill` skips dense, imported, BLE and
    /// stale sessions (a BLE session only has its gaps filled), and only saves when Health added samples. A no-op without Health read access.
    func backfillWorkoutHR(sessionID: UUID? = nil) async {
        guard let context = modelContainer?.mainContext else { return }
        let now = Date.now
        let cutoff = now.addingTimeInterval(-WorkoutHRBackfill.lookbackDays * 86_400)
        let finished = (try? context.fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.completedAt != nil }))) ?? []
        var changed = false
        for s in finished where (sessionID == nil || s.id == sessionID) && (s.completedAt ?? .distantPast) >= cutoff {
            let candidate = WorkoutHRBackfill.Candidate(
                startedAt: s.startedAt, completedAt: s.completedAt, metricsSourceRaw: s.metricsSourceRaw,
                isImportedFromHealth: s.isImportedFromHealth, hrSeries: s.hrSeries)
            guard WorkoutHRBackfill.wants(candidate, now: now), let end = s.completedAt else { continue }
            let samples = (try? await health.heartRateSamples(start: s.startedAt, end: end)) ?? []
            guard let merged = WorkoutHRBackfill.merged(stored: s.hrSeries,
                                                        health: WorkoutHRStats.points(from: samples),
                                                        keepLive: s.metricsSourceRaw == "ble",
                                                        duration: end.timeIntervalSince(s.startedAt)) else { continue }
            // A session with no live source now has Health's HR — say so, and zone it off the profile.
            if s.hrSeries.isEmpty {
                s.metricsSourceRaw = WorkoutHRBackfill.healthSourceRaw
                s.maxHR = s.maxHR ?? userProfile.profile.resolvedMaxHR
                s.restHR = s.restHR ?? userProfile.profile.restingBound
            }
            s.hrSeries = merged
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Register HealthKit background delivery for workouts (P2): the watch finishing a workout wakes the
    /// app and reconciles it into Clips WITHOUT a foreground launch. Idempotent — registers once. Needs
    /// the HealthKit background-delivery entitlement + granted read authorization (both no-op otherwise).
    func startWatchWorkoutObserver() {
        guard !watchObserverStarted else { return }
        watchObserverStarted = true
        health.enableWorkoutBackgroundDelivery { [weak self] in
            Task { @MainActor in await self?.reconcileWatchWorkouts() }
        }
    }

    /// Map manually-picked asset identifiers (limited-access fallback) to engine media.
    func media(forIdentifiers ids: [String], workoutStart: Date) -> [MediaItem] {
        photos.media(forIdentifiers: ids, workoutStart: workoutStart)
    }

    /// Assemble a reel plan from chosen highlights (keeps engine access on the main actor).
    /// `pinnedIds` force-include user-kept moments; `order` applies a manual reel order.
    func reelPlan(for highlights: [Highlight], media: [MediaItem],
                  pinnedIds: Set<String> = [], order: [String]? = nil) -> ReelPlan {
        engine.planner.plan(highlights: highlights, media: media, pinnedIds: pinnedIds, order: order)
    }
}
