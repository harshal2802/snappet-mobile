import SwiftUI
import AppIntents
import SwiftData
import Photos

@main
struct SnappetApp: App {
    let container: ModelContainer
    @State private var appModel: AppModel
    /// Whether the persistent store opened, or the in-memory fallback fired (issue #68) —
    /// `StoreHealthBanner` makes the fallback visible instead of a silent blank app.
    @State private var storeHealth: StoreHealth
    /// Only for the orientation lock (`SnappetOrientation`, prompt 254): screens designed for portrait only.
    @UIApplicationDelegateAdaptor(SnappetAppDelegate.self) private var appDelegate
    /// On the in-memory UI-test store (`UITestStore`, prompt 266): shows the invisible `uiTest.freshStore` marker.
    private let onTestStore: Bool
    /// The UI-test helper's end-of-run launch (`-uiTestRestorePrefs`, prompt 320): settings put back, nothing else.
    private let restoreOnly: Bool

    init() {
        let args = ProcessInfo.processInfo.arguments
        // FIRST, before any code reads a setting (prompt 320): on a phone, the first test launch saves the person's
        // real settings, and the end-of-run launch (or, only when safe, the next normal one) puts them back.
        // Off on the simulator.
        TestLaunchPrefs.atLaunch(arguments: args)
        // The app's own old leftover videos in tmp/ go, off the main thread (prompt 332). Never on a test launch.
        TempFileSweeper.startAtLaunch(arguments: args)
        restoreOnly = TestLaunchPrefs.isRestoreOnly(args)
        if restoreOnly {
            // No store, no shell: the helper reads the outcome and terminates the app. AppModel is the test
            // launch's inert one (the restore argument counts as a test launch).
            container = try! ModelContainer(for: Schema(SnappetSchema.models),
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                               cloudKitDatabase: .none))
            _appModel = State(wrappedValue: AppModel())
            _storeHealth = State(wrappedValue: StoreHealth(mode: .ok))
            onTestStore = false
            return
        }
        // On a phone, a test launch whose snapshot failed touches no setting (prompt 320): its marker says
        // "prefs failed" and the device test stops before its first tap.
        let mayTouchSettings = TestLaunchPrefs.mayTouchSettingsNow
        // The shared on-device store for the whole suite (Snappet Core). A corrupt
        // store should never brick the app → fall back to in-memory, but the fallback
        // is RECORDED in StoreHealth and surfaced by StoreHealthBanner (issue #68).
        let schema = Schema(SnappetSchema.models)
        // UI tests pass `-uiTestFreshStore` to get an isolated, empty in-memory store so
        // each run is deterministic (the on-disk store persists between launches on the sim,
        // which would otherwise pollute data-creating tests). Only affects SwiftData;
        // `@AppStorage` (UserDefaults) is untouched.
        //
        // `-uiTestSeedStudioDemo` is a sibling test-only arg (Live Workout Studio walkthrough):
        // it IMPLIES a fresh in-memory store for determinism, and then seeds a completed
        // WorkoutSession with a synthetic HR series so the B2 enriched summary renders on the
        // simulator. Both args are test-only; a normal/production launch hits neither branch.
        //
        // `-uiTestSeedRecapClip` is another sibling test-only arg (Recap feed clip-export E2E, R11):
        // it likewise IMPLIES a fresh in-memory store, then seeds a completed KilterSession with a
        // logged send and one BUNDLED video clip so the Recap card shows clips and the Share sheet's
        // Animate path runs the real ReelExporter render hermetically on the simulator.
        let seedStudioDemo = args.contains(StudioDemoSeed.argument)
        let seedRecapClip = args.contains(RecapClipSeed.argument)
        // `-uiTestSeedFestivalLineup` (festival prompt 02) likewise IMPLIES a fresh in-memory store,
        // then installs a now-anchored synthetic lineup so the schedule/live-sheet UI tests run
        // hermetically (no network, any wall-clock time).
        // `-uiTestSeedFestivalNight` (festival prompt 03) IMPLIES the lineup seed: it layers a
        // finished dance session + clips + tags over the same now-anchored pack.
        let seedFestivalNight = args.contains(FestivalNightSeed.argument)
        let seedFestival = args.contains(FestivalLineupSeed.argument) || seedFestivalNight
        // `-uiTestSeedFestivalPlan` (festival prompt 04) implies a fresh store too: it installs the
        // same lineup plus a pre-starred plan and a past dance session, so the For-You sheet ranks
        // real HR history and the reminder/clash surfaces are exercisable hermetically.
        let seedFestivalPlan = args.contains(FestivalPlanSeed.argument)
        // `-uiTestSeedRoutineHistory` (prompt 146) implies a fresh store: weeks of strength / hangboard /
        // climbing / running history so the session detail's "vs last time" + trends render.
        let seedRoutineHistory = args.contains(RoutineHistorySeed.argument)
        // `-uiTestSeedActivityClips` (prompt 178) implies the routine history + tagged past clips on it.
        let seedActivityClips = args.contains(ActivityClipsSeed.argument)
        // `-uiTestSeedRacketHR` (2026-10-26): a finished match with chest-strap HR + RR for the game sheet / HRV.
        let seedRacketHR = args.contains(RacketHRSeed.argument)
        // `-uiTestSeedRacketVideos` (prompt 246): a finished match recorded everything + a drill, for split / tagging.
        let seedRacketVideos = args.contains(RacketVideoSeed.argument)
        // Every seed above implies the fresh store; `UITestStore` is the single list (prompt 266), shared with
        // the `uiTest.freshStore` marker the UI tests wait for before their first tap.
        let freshStore = UITestStore.isFreshStore(args)
        // The corrupt-store simulation is an in-memory store too, so it carries the marker (prompt 320).
        onTestStore = UITestStore.isTestLaunch(args)
        if freshStore, mayTouchSettings {
            // @AppStorage lives in UserDefaults, which the in-memory store swap doesn't
            // touch — clear the remembered "me" so expense tests are deterministic
            // (the KilterCatalogFixture precedent for its kilter.* keys).
            UserDefaults.standard.removeObject(forKey: "expense.myName")
            // Quick Session recents/prefs also ride @AppStorage and survive a fresh store, so a prior
            // run's recent grades/gyms (the chip rails) would add duplicate "V4"/gym elements the
            // freeform walkthrough then trips over, and the per-type scale / auto-rest toggle would
            // carry over. Clear them so the climbing flow starts from the seeded defaults every run.
            let defaults = UserDefaults.standard
            for scale in GradeScale.allCases {
                defaults.removeObject(forKey: "freeform.recentGrades.\(scale.rawValue)")
            }
            for key in ["freeform.recentGyms", "addClimb.boulderScale", "addClimb.routeScale",
                        "freeform.restAutoStart", RestTimerDefaults.storageKey,
                        // The Clips "Connect Apple Health" offer's asked/dismissed flag
                        // (highlights P5) — cleared so the card's presence is deterministic
                        // across UI-test runs (a prior run's dismiss would otherwise stick).
                        ClipsHealthOffer.resolvedKey,
                        // Clips autoplay (prompt 90/166): a run that ends with it ON leaves warm video
                        // surfaces (and their playhead timers) mounted in every later test, so the app never
                        // idles after a scroll — the festival test stalled minutes per swipe. Off every run.
                        "clips.autoplay",
                        // The Clips grid's pinch column count (prompt 176) — a run that ends at 5 columns
                        // would make the next run's pinch-in a no-op.
                        "clips.grid.columns",
                        // The Library's Yours/Explore choice + per-discipline sorts (prompt 183) — a run that
                        // switches to Explore would make the next run open on Explore instead of the default.
                        "library.mode", "library.sorts", "library.counts",
                        ActivityIdentity.resetDaysKey, CameraSettings.storageKey, ClipFeedLevel.storageKey,
                        // Racket "After a session" (prompt 248): every run starts on "Ask me".
                        RacketAutoScan.storageKey,
                        // The pro camera's Grid / Level / Court guide (prompt 255): every run starts on Grid + Level.
                        RacketFraming.storageKey] {
                defaults.removeObject(forKey: key)
            }
            // Festival getting-started (prompt 07) rides two @AppStorage flags that survive the
            // in-memory store swap. By default every UI-test launch starts PAST onboarding, so the
            // existing festival tests still assert the empty state / schedule directly; the
            // onboarding tests opt IN with `-uiTestFestivalOnboarding` to get a fresh tour + checklist
            // (combinable with the lineup seed to reach the collapsed banner).
            if args.contains("-uiTestFestivalOnboarding") {
                defaults.removeObject(forKey: "festival.tourSeen")
                defaults.removeObject(forKey: "festival.gettingStartedDismissed")
            } else {
                defaults.set(true, forKey: "festival.tourSeen")
                defaults.set(true, forKey: "festival.gettingStartedDismissed")
            }
            // Routine focus mode (prompt 343) opens a routine by default. Every UI-test launch starts with it
            // OFF, so the tests that start a routine still land on the pager; the focus tests opt IN with
            // `-uiTestRoutineFocus` (the festival-onboarding precedent above). The spoken timer cue
            // (prompt 342) starts from its default too.
            if args.contains(RoutineFocus.uiTestArgument) {
                defaults.removeObject(forKey: RoutineFocus.autoKey)
            } else {
                defaults.set(false, forKey: RoutineFocus.autoKey)
            }
            defaults.removeObject(forKey: TimerCue.enabledKey)
            // …and so do its voice and speed (prompt 349).
            defaults.removeObject(forKey: CueVoice.voiceKey)
            defaults.removeObject(forKey: CueVoice.speedKey)
            // …and "Record a set times it" (prompt 350).
            defaults.removeObject(forKey: RecordedSetTimer.enabledKey)
        }
        #if DEBUG
        // `-uiTestRequestPhotosAccess` (prompt 322 follow-up): ask for Photos access at launch, so
        // `PhotosAccessGrantUITests` can answer the system dialog once ("Allow Full Access") and CI can then
        // run the Photos isolation unit tests with access. Test-only; a normal launch never asks here.
        if args.contains("-uiTestRequestPhotosAccess") {
            Task { _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        }
        #endif
        // Kilter catalog (issue #42): the app ships no catalog. Under the catalog test args this clears
        // any leftover on-device catalog and — only with `-uiTestInstallKilterCatalog` — installs a
        // synthetic fixture so the Kilter UI tests have data to browse. No-ops on a normal launch.
        if mayTouchSettings { KilterCatalogFixture.installForUITestingIfRequested() }   // it clears kilter.* settings
        // Resolve the demo "Saved" band BEFORE building AppModel — its LiveMetricsCoordinator
        // constructs the BLE source eagerly and reads BandMemory (UserDefaults) at that moment,
        // so the picker only shows the "Saved" flow if the band is persisted first. A normal
        // launch takes the else branch, which clears any leftover demo band (a no-op for real
        // users, whose band id differs from the fixed demo id).
        if seedStudioDemo {
            if mayTouchSettings { StudioDemoSeed.seedRememberedBandIfRequested() }
        } else {
            // Undo any leftover demo band so a normal launch (and the shared unit-test host on the
            // simulator) starts clean — see clearRememberedBandSeedIfStale.
            StudioDemoSeed.clearRememberedBandSeedIfStale()
        }
        _appModel = State(wrappedValue: AppModel())
        // `-uiTestCorruptStore` simulates an unopenable on-disk store (the `try?` else
        // branch below can't be forced from a test) so the fallback banner is testable.
        // Test-only, like the args above; a normal launch never hits it.
        let corruptStore = args.contains(UITestStore.corruptStoreArgument)
        func inMemory() -> ModelContainer {
            try! ModelContainer(
                for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
        var health = StoreHealth.Mode.ok
        if freshStore {
            container = inMemory()   // requested, not a fallback — stays healthy
        } else if corruptStore {
            container = inMemory()
            health = .fallbackInMemory
        } else if let c = try? ModelContainer(for: schema, configurations: SnappetSchema.onDiskConfiguration) {
            container = c
        } else {
            // The previously-silent branch: an empty in-memory store, now flagged so the
            // user is told their changes won't persist (issue #68).
            container = inMemory()
            health = .fallbackInMemory
        }
        _storeHealth = State(wrappedValue: StoreHealth(mode: health))
        // Hand the store to AppModel so the Apple Watch → Clips import can reconcile from a background
        // HealthKit callback, where no SwiftUI environment context exists (watch-workouts-clips P2).
        _appModel.wrappedValue.modelContainer = container
        _appModel.wrappedValue.storeIsHealthy = health == .ok   // the fallback store has nothing to back up (prompt 267)
        // The workout App Intents (prompt 199) run in this process and write to this same store.
        let shared = container
        AppDependencyManager.shared.add(dependency: shared)
        // Strictly guarded inside `seedIfRequested` (no-ops without the arg) — ZERO production
        // impact. Seeds into the fresh in-memory store before any UI appears.
        if seedStudioDemo {
            StudioDemoSeed.seedIfRequested(into: container.mainContext)
        }
        // Strictly guarded inside `seedIfRequested` (no-ops without the arg) — ZERO production impact.
        // Seeds the recap-clip E2E session into the fresh in-memory store before any UI appears.
        if seedRecapClip {
            RecapClipSeed.seedIfRequested(into: container.mainContext)
        }
        // Strictly guarded inside `seedIfRequested` (no-ops without the arg) — ZERO production impact.
        // Installs the now-anchored synthetic festival lineup for the Festival UI tests.
        if seedFestival {
            FestivalLineupSeed.seedIfRequested(into: container.mainContext)
        }
        // Layers the finished night (session + clips + tags via the real pure pipeline) over the
        // seeded lineup — strictly arg-guarded, zero production impact (festival prompt 03).
        if seedFestivalNight {
            FestivalNightSeed.seedIfRequested(into: container.mainContext)
        }
        // Test-only (prompt 266): report the seeded clips as missing so the notice + relink sheet
        // are reachable on a simulator, which cannot hold Photos access under test.
        if args.contains(MediaLinkService.assumeMissingArgument) {
            if mayTouchSettings {   // each run starts un-dismissed
                UserDefaults.standard.removeObject(forKey: "clips.missing.dismissedAtCount")
            }
            _appModel.wrappedValue.mediaLinks.missing = MediaLinkService.assumeAllMissing(in: container.mainContext)
        }
        // Strictly guarded inside `seedIfRequested` (no-ops without the arg) — ZERO production impact.
        // Installs the lineup + a pre-starred plan + past HR history for the For-You UI test.
        if seedFestivalPlan {
            FestivalPlanSeed.seedIfRequested(into: container.mainContext)
        }
        if seedRoutineHistory {
            RoutineHistorySeed.seedIfRequested(into: container.mainContext)
        }
        if seedActivityClips {
            ActivityClipsSeed.seedIfRequested(into: container.mainContext)
        }
        if seedRacketHR {
            RacketHRSeed.seedIfRequested(into: container.mainContext)
        }
        RunningWorkoutSeed.seedIfRequested(into: container.mainContext)   // prompt 279; no-op without its argument
        #if DEBUG
        // `-uiTestSeedStudioHRTiming` (prompt 306): a ramp heart rate and four clips, three of them baked (D, prompt 326).
        StudioHRTimingSeed.seedIfRequested(into: container.mainContext)   // no-op without its argument
        // `-uiTestSeedStudioDevicePhotos` (prompt 319): test-owned videos in Photos, real device only.
        StudioDevicePhotosSeed.seedIfRequested(into: container.mainContext)   // no-op without its argument
        #endif
        if seedRacketVideos {
            RacketVideoSeed.seedIfRequested(into: container.mainContext)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if restoreOnly {
                    PrefsRestoredView(outcome: TestLaunchPrefs.launchOutcome)
                } else if RacketCameraProbe.requested {
                    RacketCameraProbe()
                } else {
                    shell
                }
                #else
                if restoreOnly { PrefsRestoredView(outcome: TestLaunchPrefs.launchOutcome) } else { shell }
                #endif
            }
            // UI tests confirm this marker before their first tap, so a test can never act on real data (prompt 266).
            // Only on the test store; a 1pt clear overlay that takes no taps and changes no layout.
            .overlay(alignment: .topLeading) {
                if onTestStore {
                    TestStoreMarker(readOut: TestLaunchIsolation.readOut(arguments: ProcessInfo.processInfo.arguments,
                                                                         prefs: TestLaunchPrefs.launchOutcome))
                }
            }
            #if DEBUG
            // Prompt 319, seed launches only; in the status-bar strip, clear of the navigation bars' buttons.
            .overlay(alignment: .topTrailing) { StudioDevicePhotosSeedMarker().ignoresSafeArea() }
            // Its delete button, in the bottom-right corner (the status-bar strip takes no taps).
            .overlay(alignment: .bottomTrailing) {
                if StudioDevicePhotosSeed.isActive, !StudioDevicePhotosSeed.isCleanup {
                    StudioDevicePhotosDeleteButton().ignoresSafeArea()
                }
            }
            #endif
        }
        .modelContainer(container)
    }

    private var shell: some View {
            RootShell()
                // Mounted here (not in RootShell) so the corrupt-store warning rides above
                // whatever the shell shows; renders nothing while the store is healthy.
                .safeAreaInset(edge: .top, spacing: 0) {
                    StoreHealthBanner(health: storeHealth)
                }
                .environment(appModel)
                .environment(\.screenAwake, appModel.screenAwake)
                // In the environment too (not only the banner's direct param): the App
                // Library's backup sheet must also know the store fell back, or its export
                // paths would snapshot the EMPTY in-memory container as a "backup".
                .environment(storeHealth)
                // The user's accent + System/Dark/Light (Settings → Appearance, prompt 211): repaints live.
                .snappetTheme()
    }
}

/// The invisible test-store marker (prompt 266): one accessibility element, identifier `uiTest.freshStore`.
/// The end-of-run launch's only screen (prompt 320): what happened to the person's settings. The UI-test helper reads
/// `uiTest.prefsRestored` and terminates the app.
private struct PrefsRestoredView: View {
    let outcome: TestLaunchPrefs.Outcome
    var body: some View {
        Text("Settings \(outcome.rawValue)")
            .accessibilityIdentifier("uiTest.prefsRestored")
            .accessibilityValue(outcome.rawValue)
    }
}

/// Its value is what this test launch keeps away from (`TestLaunchIsolation.readOut`, prompt 320), so a device
/// test can check "cloud backup off; … prefs saved" before its first tap.
private struct TestStoreMarker: View {
    let readOut: String
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("UI test store")
            .accessibilityValue(readOut)
            .accessibilityIdentifier(UITestStore.markerIdentifier)
    }
}
