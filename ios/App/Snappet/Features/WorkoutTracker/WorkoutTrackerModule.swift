import SwiftUI
import PhotosUI
import SwiftData

/// The **Gym Tracker** mini-app: a full gym/strength tracker — browse 870+ exercises, build
/// routines, run a guided session with set logging + a rest timer, and review history,
/// PRs, progress and the multi-clip Video Studio. Ported from the web Snappet suite's
/// `workout` app. (Distinct from the flagship "Workout Reels" module, which cuts highlight
/// videos from completed Apple Watch workouts — the dashboard cross-links there, #74.)
///
/// Persists to Snappet Core (SwiftData) and logs meaningful actions so the Home dashboard
/// aggregates workout activity across the suite. Fully offline — the exercise catalog is
/// bundled.
enum WorkoutTrackerModule {
    /// Stable persisted id (`UsageRecord.module`, routes, accent mapping). The *display* title was
    /// renamed "Workout" → "Gym Tracker" to disambiguate from "Workout Reels" (#74); the id must
    /// never follow a display rename or historical usage records / deep links would orphan.
    static let id = "workout-log"

    @MainActor
    static var module: AppModule {
        AppModule(
            id: id,
            title: "Gym Tracker",
            subtitle: "Routines, sets, PRs & a video studio",
            systemImage: "dumbbell.fill",
            tint: SnappetColor.moduleAccent(id),
            category: .fitness
        ) { WorkoutHomeView() }
    }
}

/// Which section of the gym tracker is showing. A top segmented control switches between
/// them — a bottom tab bar would collide with the suite's own Home/Apps tab bar. Segments are
/// **text-labelled** (#74: the icon-only symbols made the module learnable only by trial-and-error);
/// Settings is no longer a segment — it pushes from the toolbar gear (`WorkoutSettingsRoute`).
enum WorkoutSection: String, CaseIterable, Identifiable {
    case dashboard, browse, routines, history
    var id: String { rawValue }
    /// The navigation-bar title while the section is showing. The `browse` segment now reads **Library**
    /// (workout-redesign E3 — it's no longer a flat strength catalog but a discipline-spined library of all
    /// workout types); the `browse` *case id* and the `workout.sectionPicker` a11y id stay stable so
    /// historical state / deep links / the XCUITest segment query never orphan (the #74 id-vs-display rule).
    var title: String {
        switch self {
        case .dashboard: return "Gym Tracker"
        case .browse: return "Library"
        case .routines: return "Routines"
        case .history: return "History"
        }
    }
    /// The segmented-control label — same as `title` except the root section, whose nav title is
    /// the module name (too wide for a segment).
    var segmentTitle: String { self == .dashboard ? "Dashboard" : title }
}

/// Routing payload for the Settings screen, pushed from the toolbar gear (#74 — Settings used to
/// be a fifth icon-only segment, which both hid it and crowded the section control).
struct WorkoutSettingsRoute: Hashable {}

/// Routing payload for pushing an exercise's progress screen (kept distinct from pushing
/// the exercise detail, which routes on `Exercise` itself).
struct ProgressRoute: Hashable { let exerciseId: String }

/// Routing payload for a workout **library** item's discipline-adaptive detail (workout-redesign E3). A
/// `LibraryItem` is `Hashable` on its `id`, so it pushes directly; the destination renders the strength
/// detail or the climb/run/timed adaptive detail. Kept distinct from pushing `Exercise` (which the routine
/// builder / progress still use) so both routes coexist.
struct LibraryItemRoute: Hashable { let item: LibraryItem }

/// Routing payload for a completed session's detail. Pushed by id rather than the `WorkoutSession`
/// object so it never collides with the live-player `fullScreenCover(item:)`, which is also keyed on
/// `WorkoutSession` — pushing the model type directly while that cover exists wedges the push.
struct SessionRoute: Hashable { let id: UUID }

/// A pending "Save as routine" pre-fill handed from the smart planner (E7) to the routine editor sheet —
/// the plan's `[RoutineExercise]` + a suggested name. `Identifiable` so it drives a `sheet(item:)`.
/// Which Library ＋ create sheet is open (prompt 186).
enum LibraryCreateKind: String, Identifiable {
    case climb, timed, run, other
    var id: String { rawValue }
}

struct PlannerRoutinePrefill: Identifiable {
    let id = UUID()
    let name: String
    let exercises: [RoutineExercise]
}

struct WorkoutHomeView: View {
    @Environment(\.modelContext) private var context
    @Environment(SnappetCore.self) private var core
    @Environment(SuiteRouter.self) private var router
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \Routine.updatedAt, order: .reverse) private var routines: [Routine]
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var customExercises: [CustomExercise]
    /// All tagged session media — feeds the module-level Video Studio entry (#74): the dashboard's
    /// "Open in Studio" candidates and the History rows' studio shortcut both derive from it via
    /// the pure `StudioEntry`.
    @Query private var sessionMedia: [SessionMedia]

    @AppStorage("workoutlog.preferredUnit") private var preferredUnitRaw = WeightUnit.kg.rawValue
    @AppStorage("workoutlog.dismissedStarters") private var dismissedStartersRaw = ""

    @State private var section: WorkoutSection = .dashboard
    /// History opened on a date window from Home (prompt 212); cleared by its chip.
    @State private var historyRange: HistoryDateRange?
    @State private var showingNewRoutine = false
    @State private var showingNewExercise = false
    /// The Library's ＋ (prompt 186): which create sheet is open, and the new activity's page to push once it closes
    /// (pushing while the sheet dismisses drops the push — the stash-and-promote rule).
    @State private var libraryCreate: LibraryCreateKind?
    @State private var createdRoute: ActivityRoute?
    /// A planner "Save as routine" pre-fill — opens the routine editor seeded with the plan (E7). `nil` ⇒
    /// the plain "New Routine" path (no pre-fill).
    @State private var plannerPrefill: PlannerRoutinePrefill?
    @State private var playing: WorkoutSession?
    @State private var startConflict: Routine?
    /// A gym start refused because a Kilter board session is live (prompt 264, F7).
    @State private var boardRefusal: OwnershipNotice?
    /// A reminder's Start now for a routine that's gone or empty (prompt 265, F13): said, not skipped silently.
    @State private var routineStartNotice: RoutineStartNotice?
    /// A routine arriving over QR / a `snappet://routine/v1/…` link (E6) awaiting the import-confirm
    /// preview. Set by `consumePendingImport` from the router one-shot; cleared when the sheet closes.
    @State private var importingRoutine: SharedRoutine?
    /// Routines ＋ → Scan QR code (prompt 138). A found code is stashed and promoted to `importingRoutine`
    /// in the scan sheet's onDismiss — presenting the import sheet in the same mutation that dismisses the
    /// scanner drops it (the festival P5/P6 sheet race).
    @State private var scanningRoutine = false
    @State private var scannedRoutine: SharedRoutine?
    /// Routines ＋ → Import from Photos (prompt 138).
    @State private var pickingRoutinePhoto = false
    @State private var routinePhoto: PhotosPickerItem?
    @State private var routinePhotoError: SnappetCodeImport.Failure?
    /// The Video Studio opened from the module level (#74) — dashboard candidates or a History
    /// row's swipe shortcut. Same find-or-create + full-screen presentation as the session detail.
    @State private var studioProject: StudioProject?
    /// Drives the zoom transition between the live-workout banner and the full-screen player.
    @Namespace private var playerZoom

    private var unit: WeightUnit { WeightUnit(rawValue: preferredUnitRaw) ?? .kg }
    private var resolver: ExerciseResolver { ExerciseResolver(custom: customExercises) }
    // Tracked gym history excludes Apple Watch imports (watch-workouts-clips): those anchors carry no
    // exercises/sets, so they'd render as broken empty rows here and pollute the set-based analytics,
    // plan, dashboard, and Studio candidates this list feeds. They surface in Clips + their own
    // "From Apple Watch" section (P3), never in the tracked-workout pipeline.
    private var history: [WorkoutSession] { sessions.filter { !$0.isActive && !$0.isImportedFromHealth } }
    /// Completed imports from Apple Health — the Watch's own recordings AND anything another app
    /// (Google Health, Strava…) wrote into Health. Surfaced only in the History screen's imported
    /// section, never in `history` (the tracked-gym pipeline). Newest first (`sessions` is sorted).
    private var watchSessions: [WorkoutSession] { sessions.filter { !$0.isActive && $0.isImportedFromHealth } }
    private var activeSession: WorkoutSession? { sessions.first { $0.isActive } }

    /// Changes whenever the reminder plan could: a session starts/finishes/is deleted, or any routine's
    /// schedule changes (prompt 136).
    private var scheduleReplanKey: [String] {
        let s = "\(sessions.count)|\(activeSession?.id.uuidString ?? "-")"
        return [s] + routines.compactMap { r in r.scheduleData.map { "\(r.id.uuidString):\($0.hashValue)" } }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Text segments (#74): every section is identifiable without tapping. Staying on the
            // native segmented style keeps the control under `segmentedControls` for the XCUITests.
            Picker("Section", selection: $section) {
                ForEach(WorkoutSection.allCases) { s in
                    Text(s.segmentTitle).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("workout.sectionPicker")
            .padding(.horizontal)
            .padding(.bottom, 8)

            sectionContent
                .id(section)
                .transition(.sectionSwap(reduceMotion: reduceMotion))
                .snappetAnimation(SnappetMotion.standard, value: section)
        }
        // While a workout runs but the player is minimized, keep a live banner pinned to the
        // bottom (live metrics in-app + a one-tap way back in — the background-workout ask).
        .safeAreaInset(edge: .bottom) { liveWorkoutBanner }
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        // A catalog exercise opens its Activity page (Library L2, prompt 184) — How-to lives on its About tab.
        .navigationDestination(for: Exercise.self) { ex in
            ActivityDashboardView(key: ActivityKey(exerciseId: ex.id, nameKey: ""), title: ex.name,
                                  history: history, unit: unit, catalogExercise: ex)
        }
        .navigationDestination(for: LibraryItemRoute.self) { route in
            LibraryItemDetailView(item: route.item, history: history, unit: unit)
        }
        .navigationDestination(for: Routine.self) { r in
            RoutineDetailView(routine: r, resolver: resolver, unit: unit,
                              start: { startWorkout(from: r) })
        }
        .navigationDestination(for: SessionRoute.self) { route in
            if let s = sessions.first(where: { $0.id == route.id }) {
                // The routine's sport feeds the B4 highlight engine's activity mapping (it may
                // have since been deleted → nil, then the bridge falls back to the dominant
                // exercise category / a generic gym default).
                let routine = routines.first(where: { $0.id == s.routineID })
                SessionDetailView(session: s, resolver: resolver, unit: unit, sport: routine?.sport,
                                  history: history.filter { $0.id != s.id }, schedule: routine?.schedule)
            }
        }
        // The per-activity dashboard (activity progress P2, prompt 179): the library/dashboard "progress"
        // entry (`ProgressRoute`, a catalog exercise) and `ActivityRoute` (any activity, e.g. a named climb
        // from a session's detail) render the same screen. It replaced `ExerciseProgressView`.
        .navigationDestination(for: ProgressRoute.self) { route in
            ActivityDashboardView(key: ActivityKey(exerciseId: route.exerciseId, nameKey: ""),
                                  title: resolver.name(for: route.exerciseId), history: history, unit: unit,
                                  catalogExercise: resolver.exercise(id: route.exerciseId))
        }
        .navigationDestination(for: LibraryKilterRoute.self) { route in
            LibraryKilterClimbView(uuid: route.uuid)
        }
        .navigationDestination(for: ActivityRoute.self) { route in
            ActivityDashboardView(key: route.key, title: route.title, history: history, unit: unit,
                                  catalogExercise: route.key.nameKey.isEmpty ? resolver.exercise(id: route.key.exerciseId) : nil)
        }
        // Smart workout planning (workout-redesign E7): the pure WorkoutRecommender + per-muscle
        // WorkoutHistoryStats fed by the @MainActor resolver join, surfaced as an editable draft.
        .navigationDestination(for: WorkoutPlanRoute.self) { _ in
            WorkoutPlanView(history: history, resolver: resolver, unit: unit,
                            running: activeSession?.routineName,
                            goToRunning: { if let s = activeSession { resume(s) } },
                            start: { exercises, name in startPlannedSession(exercises, name: name) },
                            saveAsRoutine: { exercises, name in
                                plannerPrefill = PlannerRoutinePrefill(name: name, exercises: exercises)
                            })
        }
        // Settings is pushed from the toolbar gear (#74) — it used to be a fifth segment.
        .navigationDestination(for: WorkoutSettingsRoute.self) { _ in
            WorkoutSettingsView(unitRaw: $preferredUnitRaw, customExercises: customExercises,
                                history: history, open: { router.push($0) },
                                deleteCustom: deleteCustomExercise)
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $showingNewRoutine) {
            RoutineEditorView(routine: nil, resolver: resolver, defaultUnit: unit)
        }
        // The planner's "Save as routine" → the routine editor pre-filled with the plan for review/rename
        // (E7), through the SAME `prefill: RoutineDraft?` seam E5 uses (unified, was prefillExercises/Name).
        .sheet(item: $plannerPrefill) { prefill in
            RoutineEditorView(routine: nil,
                              prefill: RoutineDraft(name: prefill.name, sport: nil, level: nil,
                                                    detail: nil, exercises: prefill.exercises),
                              resolver: resolver, defaultUnit: unit)
        }
        .sheet(isPresented: $showingNewExercise) {
            ExerciseEditorView(existing: nil)
        }
        // The Library's ＋ (prompt 186): create a climb / timed protocol / run route / other before logging it.
        .sheet(item: $libraryCreate, onDismiss: {
            if let r = createdRoute { createdRoute = nil; router.push(r) }
        }) { kind in
            switch kind {
            case .climb:
                AddClimbSheet(inheritedGym: nil) { params, _ in created(LibraryCreate.climb(params)) }
            case .timed:
                NavigationStack {
                    CreateTimedExerciseForm(initialName: "", ctaTitle: "Add to Library") { created(LibraryCreate.timed($0)) }
                }
            case .run:
                NewRunRouteSheet(unit: unit == .lb ? .mi : .km) { name, meters in
                    created(LibraryCreate.named(name, discipline: .run), meters: meters)
                }
            case .other:
                NewNamedActivitySheet { name, d in created(LibraryCreate.named(name, discipline: d)) }
            }
        }
        // The import-confirm preview for a routine arriving over QR / a snappet:// link (E6). Never
        // silent: the user reviews it (incl. the "not in your library" landing) and confirms an insert.
        .sheet(item: $importingRoutine) { shared in
            RoutineImportSheet(shared: shared, resolver: resolver, unit: unit,
                               onImport: { blocks, schedule, link in
                                   importRoutine(shared, blocks: blocks, schedule: schedule, habitLink: link)
                               })
        }
        .sheet(isPresented: $scanningRoutine, onDismiss: {
            if let found = scannedRoutine { scannedRoutine = nil; importingRoutine = found }
        }) {
            RoutineScanSheet { scannedRoutine = $0 }
        }
        .photosPicker(isPresented: $pickingRoutinePhoto, selection: $routinePhoto, matching: .images,
                      photoLibrary: .shared())
        .onChange(of: routinePhoto) { _, item in
            guard let item else { return }
            routinePhoto = nil
            Task { await importRoutinePhoto(item) }
        }
        .alert("Couldn't import", isPresented: Binding(get: { routinePhotoError != nil },
                                                       set: { if !$0 { routinePhotoError = nil } })) {
            Button("Scan instead") { scanningRoutine = true }
            Button("OK", role: .cancel) {}
        } message: {
            Text(routinePhotoError?.message ?? "")
        }
        .fullScreenCover(item: $playing) { session in
            // One player for every session — routine and freeform alike. The saved routine's
            // prescription (planned sets from `targetSets`, reps/weight, prescribed rest, climb grade)
            // is seeded into the same grow-as-you-go pager, so both flows render from one source of
            // truth and a routine stays expandable (extra sets, add exercise, history). The old guided
            // set-by-set `WorkoutPlayerView` was retired here. (routine-in-pager convergence)
            FreeformPlayerView(session: session, resolver: resolver, history: history,
                               defaultUnit: unit,
                               onClose: { saved in finishWorkout(session, saved: saved) },
                               onMinimize: { minimizeWorkout() },
                               onViewDetail: { s in
                                   finishWorkout(s, saved: true)   // sets playing = nil (dismiss cover)
                                   // Defer the push one runloop tick: dismissing the fullScreenCover
                                   // and appending to the NavigationStack path in the same
                                   // transaction can drop the push (the SwiftUI hazard the
                                   // pendingWorkoutResume/Kilter deferrals already work around).
                                   let id = s.id
                                   Task { @MainActor in router.push(SessionRoute(id: id)) }
                               })
            .navigationTransition(.zoom(sourceID: "workoutPlayer", in: playerZoom))
        }
        // Keep the screen on while the player is up (prompt 135) — keyed on the cover's presence, not the
        // player's onAppear, because the player "disappears" under every timed cover / Studio it
        // presents. Minimizing drops `playing`, which releases the hold and lets the phone lock.
        .onChange(of: playing?.id, initial: true) { _, id in
            app.screenAwake.set("workoutPlayer", reason: .workout, active: id != nil)
            router.workoutPlayerOpen = id != nil   // prompt 265: the Live Activity's tap stays on an open player
        }
        // The module-level Video Studio (#74): presented from the dashboard's "Open in Studio"
        // rows / a History row's swipe shortcut, on this stable host (the session detail keeps
        // its own identical cover for the in-detail entry).
        .fullScreenCover(item: $studioProject) { project in
            StudioEditorView(project: project, context: context)
        }
        .confirmationDialog("A workout is already in progress.",
                            isPresented: Binding(get: { startConflict != nil },
                                                 set: { if !$0 { startConflict = nil } }),
                            titleVisibility: .visible) {
            Button("Resume current workout") {
                if let s = activeSession { resume(s) }
                startConflict = nil
            }
            Button("Discard it & start new", role: .destructive) {
                if let conflict = startConflict { replaceActiveAndStart(with: conflict) }
                startConflict = nil
            }
            Button("Cancel", role: .cancel) { startConflict = nil }
        }
        // F7 (prompt 264): a Kilter board session owns the heart-rate source; the gym start was refused.
        .alert(boardRefusal?.title ?? "", isPresented: Binding(get: { boardRefusal != nil },
                                                               set: { if !$0 { boardRefusal = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(boardRefusal?.message ?? "")
        }
        .task {
            seedStarters()
            consumePendingResume()
        }
        // The same one-shot when this view is ALREADY the Gym Tracker (prompt 265, F15): the shell's `open(module:)`
        // then sets an equal path, nothing is rebuilt and `.task` never runs again, so the Live Activity's tap did
        // nothing (seen on a phone). One tick later, so the tab switch settles before the player presents.
        .onChange(of: router.pendingWorkoutResume) { _, pending in
            guard pending else { return }
            Task { @MainActor in consumePendingResume() }
        }
        // Consume the one-shot routine-import intent (E6, the `pendingKilterClimb` pattern): `initial: true`
        // covers cold start (the intent was set before this view existed), the change closure the warm case
        // (the shell replaced the path with this root, then set a new intent). Clearing the router flag
        // before presenting makes it one-shot even if the sheet re-renders us.
        .onChange(of: router.pendingRoutineImport, initial: true) { _, pending in
            guard let pending else { return }
            router.pendingRoutineImport = nil
            section = .routines
            importingRoutine = pending
        }
        // Scheduled-routine reminder → Start now (prompt 136). Through the normal start path, so a
        // workout already in progress still gets the resume / replace choice. A routine that's gone or has no
        // exercises says so and lands on the workout home (prompt 265, F13) instead of doing nothing.
        .onChange(of: router.pendingRoutineStart, initial: true) { _, id in
            guard let id else { return }
            router.pendingRoutineStart = nil
            let routine = routines.first(where: { $0.id == id })
            switch ReminderStart.outcome(routine: routine.map { ($0.name, $0.exercises.count) }) {
            case .start:
                section = .routines
                if let routine { startWorkout(from: routine) }
            case .notice(let notice):
                section = .dashboard
                routineStartNotice = notice
            }
        }
        .alert(routineStartNotice?.title ?? "",
               isPresented: Binding(get: { routineStartNotice != nil },
                                    set: { if !$0 { routineStartNotice = nil } })) {
            Button("OK", role: .cancel) { routineStartNotice = nil }
                .accessibilityIdentifier("workout.routineStartNotice.ok")
        } message: {
            Text(routineStartNotice?.message ?? "")
        }
        // "Log it now" from an Activity page (prompt 184): add to the running session, or start a Quick Session
        // with it — the same paths Quick Start / resume use (live metrics, Live Activity, the player).
        // The Activity page pops back here as it sets the intent; consume on change AND on reappearing (a view
        // under a pushed page doesn't run change handlers). Present on the next tick — the pop is still animating.
        .onChange(of: router.pendingQuickLog?.id, initial: true) { _, _ in consumeQuickLog() }
        // Shortcuts / Siri / links (prompt 199): a blank Quick Session, or finish the running one.
        .onChange(of: router.pendingQuickStart, initial: true) { _, _ in consumeQuickStart() }
        .onChange(of: router.pendingFinishSession, initial: true) { _, _ in consumeFinishSession() }
        .onAppear { consumeQuickLog() }
        .onChange(of: router.pendingShowRoutines, initial: true) { _, show in
            guard show else { return }
            router.pendingShowRoutines = false
            section = .routines
        }
        // Home's week card / a day's bar (prompt 212): History, narrowed to that week / day.
        .onChange(of: router.pendingHistoryRange, initial: true) { _, range in
            guard let range else { return }
            router.pendingHistoryRange = nil
            historyRange = range
            section = .history
        }
        // Re-plan reminders whenever a session starts or ends (a started day plans no nudge) or a
        // routine's schedule changes elsewhere (import, backup restore). Cheap: a handful of routines.
        .onChange(of: scheduleReplanKey) { _, _ in
            RoutineScheduleSync.replan(context: context, reminders: app.routineReminders)
        }
    }

    private func consumeQuickLog() {
        guard let entity = router.pendingQuickLog, router.path.count <= 1 else { return }
        router.pendingQuickLog = nil
        Task { @MainActor in startQuickLog(entity) }
    }

    private func consumeQuickStart() {
        guard router.pendingQuickStart, router.path.count <= 1 else { return }
        router.pendingQuickStart = false
        Task { @MainActor in if let s = activeSession { resume(s) } else { startFreeform() } }
    }

    /// Finish the running workout from Shortcuts / Siri / `snappet://finish` (prompt 263):
    /// - a racket recording, drill or game screen is open ⇒ finish nothing: the screen stays (its recording keeps going)
    ///   and says to stop it there first (F4; finishing would tear it down without ending the recording);
    /// - nothing worth keeping ⇒ discarded, like the player's Finish;
    /// - otherwise saved, even with no completed set (F2: an intent can't ask, so it never deletes work).
    private func consumeFinishSession() {
        guard router.pendingFinishSession else { return }
        router.pendingFinishSession = false
        guard let s = activeSession else { return }
        Task { @MainActor in
            if RacketLiveCovers.shared.refuseFinishIfOpen() {
                if playing == nil { resume(s) }
                return
            }
            let sid = s.id
            let decision = LiveFinish.decide(exercises: s.exercises, completedSets: s.completedSetCount,
                                             mediaCount: sessionMedia.filter { $0.sessionID == sid }.count)
            finishWorkout(s, saved: LiveFinish.intentSaves(decision))
        }
    }

    /// "Log it now" (prompt 184): add the entity to the running session and resume, or start a Quick Session with it.
    private func startQuickLog(_ entity: SessionExercise) {
        if let active = activeSession {
            active.exercises.append(entity)
            try? context.save()
            resume(active)
        } else {
            if refuseIfBoardLive() { return }
            let session = WorkoutSession(routineID: nil, routineName: "Quick session", exercises: [entity])
            context.insert(session)
            try? context.save()
            // The entity's own type — a table tennis match records Table Tennis, not its bare discipline.
            app.liveWorkout.start(LiveMetricsContext(startedAt: session.startedAt,
                                                     activityType: WorkoutActivityMapping.activityType(for: entity),
                                                     maxHR: app.userProfile.profile.resolvedMaxHR,
                                                     restHR: app.userProfile.profile.restingBound))
            startLiveActivity(for: session)
            playing = session
        }
    }

    private func created(_ exercise: SessionExercise, meters: Double? = nil) {
        createdRoute = LibraryCreate.save(exercise, targetDistanceMeters: meters, history: history, in: context)
    }

    /// Consume the router's one-shot resume intent (#71 review fix): Home's "Resume <routine>" card
    /// can't open this view's local `fullScreenCover`, so it flags the router and this view re-opens
    /// the player through the existing `resume(_:)` path (live-metrics / Live-Activity restart logic
    /// included). Always clears the flag (one-shot); a no-op when no session is actually active.
    private func consumePendingResume() {
        guard router.pendingWorkoutResume else { return }
        router.pendingWorkoutResume = false
        if let s = activeSession { resume(s, animated: false) }
    }

    /// Insert a NEW local `Routine` from a confirmed import (E6). A fresh UUID — it NEVER overwrites an
    /// existing routine (the design's "new local UUID, never overwrite" rule); the blocks already carry
    /// fresh ids from `SharedRoutine.routineExercises()`.
    private func importRoutine(_ shared: SharedRoutine, blocks: [RoutineExercise],
                               schedule: RoutineSchedule? = nil, habitLink: HabitLinkChoice = .none) {
        let routine = Routine(name: shared.name, exercises: blocks, isStarter: false,
                              detail: (shared.detail?.isEmpty == false) ? shared.detail : nil)
        context.insert(routine)
        // The shared schedule, if the user kept it (prompt 138) — plus its optional Habits link.
        routine.schedule = schedule
        if schedule != nil { HabitRoutineLink.apply(habitLink, to: routine, in: context, core: core) }
        try? context.save()
        if let schedule, schedule.isEnabled, schedule.reminder.isOn || schedule.reminder.headsUp != nil,
           !RoutineScheduleSync.isUITestLaunch {
            let reminders = app.routineReminders
            Task { _ = await reminders.requestAuthorization() }
        }
        RoutineScheduleSync.replan(context: context, reminders: app.routineReminders)
        core.log(module: WorkoutTrackerModule.id, action: "routine",
                 summary: "Imported routine: \(shared.name)")
        section = .routines
    }

    /// The live-workout banner — shown only while a workout is active *and* the player is
    /// minimized. Tapping it zooms back into the player (matched via `playerZoom`).
    @ViewBuilder private var liveWorkoutBanner: some View {
        if playing == nil, let active = activeSession {
            LiveWorkoutBanner(
                routineName: active.routineName,
                startedAt: active.startedAt,
                bpm: app.liveWorkout.latestHR.map { Int($0.rounded()) },
                paused: app.liveWorkout.isPaused,
                resume: { resume(active) })
                .matchedTransitionSource(id: "workoutPlayer", in: playerZoom)
                .transition(.liveBanner(reduceMotion: reduceMotion))
        }
    }

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case .dashboard:
            WorkoutDashboardSection(history: history, routines: routines, resolver: resolver,
                                    unit: unit, activeSession: activeSession,
                                    studioCandidates: StudioEntry.candidates(history: history,
                                                                             media: sessionMedia),
                                    resume: { if let s = activeSession { resume(s) } },
                                    goToRoutines: { section = .routines },
                                    goToBrowse: { section = .browse },
                                    goToHistory: { section = .history },
                                    openRoutine: { router.push($0) },
                                    openProgress: { router.push(ProgressRoute(exerciseId: $0)) },
                                    openStudio: { id in
                                        if let s = sessions.first(where: { $0.id == id }) {
                                            openStudio(for: s)
                                        }
                                    },
                                    openSession: { id in router.push(SessionRoute(id: id)) },
                                    startQuick: { startFreeform() },
                                    openPlan: { router.push(WorkoutPlanRoute()) })
        case .browse:
            WorkoutLibraryView(resolver: resolver, history: history, unit: unit,
                               open: { router.push(LibraryItemRoute(item: $0)) },
                               openActivity: { router.push($0) })
        case .routines:
            RoutinesSectionView(routines: routines, resolver: resolver, unit: unit,
                                open: { router.push($0) },
                                start: startWorkout(from:),
                                deleteRoutine: deleteRoutine,
                                newRoutine: { showingNewRoutine = true },
                                scanRoutine: { scanningRoutine = true },
                                importPhoto: { pickingRoutinePhoto = true },
                                scheduleInputs: RoutineScheduleSync.inputs(routines: routines, sessions: sessions),
                                skip: { id, day in
                                    RoutineScheduleSync.skip(routineID: id, day: day, context: context,
                                                             reminders: app.routineReminders)
                                },
                                skipSlot: { id, slot in
                                    RoutineScheduleSync.skipSlot(routineID: id, slot: slot, context: context,
                                                                 reminders: app.routineReminders)
                                })
        case .history:
            HistorySectionView(history: history, resolver: resolver, unit: unit,
                               videoSessionIDs: StudioEntry.videoSessionIDs(media: sessionMedia),
                               deleteSession: deleteSession,
                               openStudio: { openStudio(for: $0) },
                               watchSessions: watchSessions,
                               dateRange: $historyRange)
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        if section == .routines {
            // ＋ is a menu (prompt 138): make one, or bring one in from a code / a photo of a code.
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showingNewRoutine = true } label: { Label("New Routine", systemImage: "square.and.pencil") }
                        .accessibilityIdentifier("routines.menu.new")
                    Button { scanningRoutine = true } label: { Label("Scan QR Code", systemImage: "qrcode.viewfinder") }
                        .accessibilityIdentifier("routines.menu.scan")
                    Button { pickingRoutinePhoto = true } label: { Label("Import from Photos", systemImage: "photo.on.rectangle") }
                        .accessibilityIdentifier("routines.menu.photos")
                } label: {
                    Label("Add Routine", systemImage: "plus")
                }
                .accessibilityIdentifier("routines.add")
            }
        } else if section == .browse {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Section("Add to your Library") {
                        Button { showingNewExercise = true } label: { Label("New exercise", systemImage: "dumbbell") }
                        Button { libraryCreate = .timed } label: { Label("New timed protocol", systemImage: "timer") }
                            .accessibilityIdentifier("library.new.timed")
                        Button { libraryCreate = .climb } label: { Label("New climb (to project)", systemImage: "figure.climbing") }
                            .accessibilityIdentifier("library.new.climb")
                        Button { libraryCreate = .run } label: { Label("New run route", systemImage: "figure.run") }
                            .accessibilityIdentifier("library.new.run")
                        Button { libraryCreate = .other } label: { Label("New activity (dance, other)", systemImage: "figure.dance") }
                            .accessibilityIdentifier("library.new.other")
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }
                .accessibilityIdentifier("library.new")
            }
        } else if section == .dashboard {
            // Quick Start: a freeform session you build on the fly (no routine needed).
            ToolbarItem(placement: .primaryAction) {
                Button { startFreeform() } label: { Label("Quick Start", systemImage: "bolt.fill") }
                    .accessibilityIdentifier("workout.quickStart")
            }
        }
        // The Settings gear — always present (#74), replacing the old fifth segment.
        ToolbarItem(placement: .topBarTrailing) {
            Button { router.push(WorkoutSettingsRoute()) } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .accessibilityIdentifier("workout.settings")
        }
    }

    /// Find-or-create the session's `StudioProject` and present the full studio — the module-level
    /// entry (#74). Shares `StudioEntry.findOrCreateProject` with the session detail's button so
    /// both paths open the same project.
    private func openStudio(for session: WorkoutSession) {
        studioProject = StudioEntry.findOrCreateProject(for: session, media: sessionMedia,
                                                        context: context)
    }

    // MARK: - Session lifecycle

    private func startWorkout(from routine: Routine) {
        if let active = activeSession {
            if active.routineID == routine.id { resume(active) }
            else { startConflict = routine }
            return
        }
        if refuseIfBoardLive() { return }
        let session = makeSession(from: routine)
        context.insert(session)
        try? context.save()
        startLiveMetrics(for: session, routine: routine)
        playing = session
    }

    /// Start a freeform (routineless) session — an empty `WorkoutSession` you grow on the fly in
    /// `FreeformPlayerView` (add exercises + sets / climb attempts). If a workout is already active,
    /// resume it instead of stacking a second one. (dynamic-sessions D3)
    /// A routine QR from a photo (prompt 138); another kind of Snappet code opens where it belongs (prompt 201).
    private func importRoutinePhoto(_ item: PhotosPickerItem) async {
        var payloads: [String] = []
        if let data = try? await item.loadTransferable(type: Data.self) {
            payloads = await QRImageDecoder.payloads(in: data)
        }
        switch SnappetCodeImport.pick(payloads, decode: { SharedRoutine(decoding: $0) }) {
        case .value(let shared): section = .routines; importingRoutine = shared
        case .otherLink(let link): router.pendingLink = URL(string: link)
        case .failure(let error): routinePhotoError = error
        }
    }

    private func startFreeform() {
        if let active = activeSession { resume(active); return }
        if refuseIfBoardLive() { return }
        let session = WorkoutSession(routineID: nil, routineName: "Quick session", exercises: [])
        context.insert(session)
        try? context.save()
        app.liveWorkout.start(for: session, sport: nil, category: nil,
                              maxHR: app.userProfile.profile.resolvedMaxHR,
                              restHR: app.userProfile.profile.restingBound)
        startLiveActivity(for: session)
        playing = session
    }

    /// Start a session from the smart planner's draft (workout-redesign E7). The plan is a `[RoutineExercise]`;
    /// we seed a freeform (routineless) session from it via the same `RoutineSessionBuilder` the guided player
    /// uses, so the planned exercises arrive as proper session entities and the user grows/edits them in the
    /// freeform logbook. A workout already active never gets here silently: the planner asks first (prompt 265, F12:
    /// Go to running workout / Cancel, the plan stays); this guard only backs that up and never drops the running one.
    private func startPlannedSession(_ exercises: [RoutineExercise], name: String) {
        if let active = activeSession { resume(active); return }
        if refuseIfBoardLive() { return }
        let sessionExercises = exercises.map { RoutineSessionBuilder.sessionExercise(from: $0, defaultUnit: unit) }
        let session = WorkoutSession(routineID: nil, routineName: name, exercises: sessionExercises)
        context.insert(session)
        try? context.save()
        app.liveWorkout.start(for: session, sport: nil, category: nil,
                              maxHR: app.userProfile.profile.resolvedMaxHR,
                              restHR: app.userProfile.profile.restingBound)
        startLiveActivity(for: session)
        playing = session
    }

    private func replaceActiveAndStart(with routine: Routine) {
        // Refused before anything is discarded: the current workout stays as it is.
        if refuseIfBoardLive() { return }
        // Stop the watch session for the workout being discarded *before* starting the
        // new one — otherwise the watch's `!isRunning` guard drops the new start and it
        // keeps recording the old activity (and HR rebases onto the wrong session).
        app.liveWorkout.stop()
        if let active = activeSession { SessionCascade.deleteWorkoutSession(active, in: context) }
        let session = makeSession(from: routine)
        context.insert(session)
        try? context.save()
        startLiveMetrics(for: session, routine: routine)
        playing = session
    }

    /// F7 (prompt 264): a NEW gym session can't start while a Kilter board session is live. It would take the shared
    /// heart-rate source over (clear its buffer, re-base it on the gym start), and ending the board session later
    /// would flush the gym's samples into it and stop the Watch under the gym. Refuse with a plain message; the board
    /// session is not touched. Resuming a gym session that already exists is not a start and is never refused.
    private func refuseIfBoardLive() -> Bool {
        guard let refusal = GymStartGate.refusal(boardSessionLive: app.kilterSessions.isLive(in: context)) else {
            return false
        }
        boardRefusal = refusal
        return true
    }

    /// Resume an already-active session (dashboard banner / "Resume current workout" /
    /// re-tapping the same routine). After a cold relaunch the watch isn't recording, so
    /// (re)start live metrics — guarded so a warm resume (watch already running) doesn't
    /// double-start. Falls back to a default type if the routine was since deleted.
    /// `animated: false` for a return from outside the app (the session's banner, a fresh start): the player
    /// appears at once instead of sliding up over the Gym Tracker, which looked like landing on the wrong
    /// screen first (prompt 290).
    private func resume(_ session: WorkoutSession, animated: Bool = true) {
        // Source-agnostic: restart metrics only when no session is driving a source (e.g. after a
        // cold relaunch). Using the watch-specific `connectionState` here would always restart a
        // BLE session — clearing its HR buffer — since a BLE source never sets `.workoutRunning`.
        if !app.liveWorkout.isSessionActive {
            if let routine = routines.first(where: { $0.id == session.routineID }) {
                startLiveMetrics(for: session, routine: routine)
            } else {
                app.liveWorkout.start(for: session, sport: nil, category: nil,
                              maxHR: app.userProfile.profile.resolvedMaxHR,
                              restHR: app.userProfile.profile.restingBound)
                startLiveActivity(for: session)
            }
        } else if !app.liveActivity.isRunning {
            // Watch is already streaming (warm resume) so we skip restarting live metrics. Only
            // (re)start the Live Activity if one isn't already showing — otherwise a warm resume
            // would needlessly end+recreate the activity already on the Lock Screen.
            startLiveActivity(for: session)
        }
        guard animated else {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { playing = session }
            return
        }
        withAnimation(Snappet.snappetAnimation(SnappetMotion.standard, reduceMotion: reduceMotion)) { playing = session }
    }

    /// Ask the watch to start an `HKWorkoutSession` of the type that matches the
    /// routine (sport tag first, then its dominant exercise category). A1's
    /// watch-trigger: the phone chooses the activity type, the watch records it and
    /// streams HR back into the active `MetricsSource`. No-op when no watch is reachable.
    private func startLiveMetrics(for session: WorkoutSession, routine: Routine) {
        let category = WorkoutActivityMapping.dominantCategory(
            of: routine.exercises.compactMap { resolver.exercise(id: $0.exerciseId)?.category })
        // E4: the routine's per-block disciplines are the strongest signal for the watch activity type —
        // a run records `.running`, a mixed routine `.mixedCardio` — falling back to sport/category for an
        // all-strength / pre-E4 routine (see `WorkoutActivityMapping.activityType(disciplines:…)`).
        let disciplines = routine.exercises.map(\.discipline)
        app.liveWorkout.start(for: session, disciplines: disciplines,
                              sport: routine.sport, category: category,
                              maxHR: app.userProfile.profile.resolvedMaxHR,
                              restHR: app.userProfile.profile.restingBound)
        startLiveActivity(for: session)
    }

    /// Begin the Live Activity (overall timer + live HR + current exercise on the Lock Screen /
    /// Dynamic Island) anchored on `session.startedAt`. The overall timer ticks off that date
    /// with no background CPU; the player pushes HR/exercise updates as it advances. No-op where
    /// Live Activities are unavailable/unauthorized (live-workout-studio A2).
    private func startLiveActivity(for session: WorkoutSession) {
        let first = session.exercises.first { !$0.skipped }
        let name = first.map { resolver.name(for: $0.exerciseId, override: $0.displayName) } ?? "Workout"
        // Seed a real first-set label so the Lock Screen isn't blank if the app is backgrounded
        // before the player view appears (e.g. started via a shortcut). Read the unified plan count
        // (`plannedSets` ?? routine `targetSets`) rather than `sets.count` — sessions now start with no
        // pre-seeded sets, so a routine shows "Set 1 of 4" from its prescription while a plan-less
        // freeform exercise stays blank until a set is actually logged (never "Set 1 of 0").
        let progress = first.flatMap { ex -> String? in
            guard let planned = QuickSessionPager.plannedCount(for: ex), planned > 0 else { return nil }
            return "Set 1 of \(planned)"
        } ?? ""
        app.liveActivity.start(routineName: session.routineName, startedAt: session.startedAt,
                               exerciseName: name, setProgress: progress,
                               maxHR: app.userProfile.profile.resolvedMaxHR)
    }

    private func makeSession(from routine: Routine) -> WorkoutSession {
        WorkoutSession(routineID: routine.id, routineName: routine.name,
                       exercises: RoutineSessionBuilder.exercises(from: routine, defaultUnit: unit))
    }

    /// Minimize the player without ending the workout: just drop the full-screen cover. The
    /// session stays `isActive`, the watch keeps recording, and the Live Activity + the in-app
    /// banner keep showing live metrics. Re-opened by tapping the banner. (Background-workout ask.)
    private func minimizeWorkout() {
        withAnimation(Snappet.snappetAnimation(SnappetMotion.standard, reduceMotion: reduceMotion)) { playing = nil }
    }

    /// Called when the player closes. `saved == false` means "discard": delete the session.
    private func finishWorkout(_ session: WorkoutSession, saved: Bool) {
        if saved {
            // Flush HR → stamp bounds/kcal → stop services → complete → feed the Recap log.
            // Shared with the festival night's `endNight` (a dance session is a session too).
            WorkoutSessionFinisher.finish(session, app: app, context: context)
            // A routine linked to a habit ticks it off (prompt 137).
            if let routine = routines.first(where: { $0.id == session.routineID }) {
                HabitRoutineLink.markDone(routine: routine, day: session.startedAt, in: context, core: core)
                try? context.save()
            }
            let mins = Int(session.duration / 60)
            core.log(module: WorkoutTrackerModule.id, action: "session",
                     summary: "Completed \(session.routineName)", metric: Double(mins))
            section = .dashboard
        } else {
            // End the watch session + Live Activity so nothing is left recording, then delete —
            // through the cascade, so clips filmed during the discarded session don't orphan.
            app.liveWorkout.stop()
            app.liveActivity.end()
            SessionCascade.deleteWorkoutSession(session, in: context)
            try? context.save()
        }
        playing = nil
    }

    // MARK: - Mutations

    private func deleteRoutine(_ routine: Routine) {
        if routine.isStarter, let key = routine.starterKey {
            var dismissed = dismissedStarters
            dismissed.insert(key)
            dismissedStartersRaw = dismissed.sorted().joined(separator: ",")
        }
        context.delete(routine)
        try? context.save()
    }

    private func deleteSession(_ session: WorkoutSession) {
        // Through the cascade: plain-UUID FKs cascade nothing, so the media/studio/festival rows
        // must be swept with the session — and a deleted watch import records its tombstone so
        // the reconciler doesn't re-mint it on the next pass (prompt 125).
        SessionCascade.deleteWorkoutSession(session, in: context)
        try? context.save()
    }

    private func deleteCustomExercise(_ custom: CustomExercise) {
        context.delete(custom)
        try? context.save()
    }

    // MARK: - Starter seeding

    private var dismissedStarters: Set<String> {
        Set(dismissedStartersRaw.split(separator: ",").map(String.init))
    }

    private func seedStarters() {
        StarterRoutines.seedIfNeeded(context: context, existing: routines, dismissed: dismissedStarters)
        #if DEBUG
        // Prompt 346: the ready-made "Phone test" routine. Debug builds only, once per install, never on a
        // test launch; it adds one routine and changes no other.
        if PhoneTestRoutine.mayRun(arguments: ProcessInfo.processInfo.arguments,
                                   environment: ProcessInfo.processInfo.environment) {
            PhoneTestRoutine.seedIfNeeded(context: context)
        }
        #endif
    }
}
