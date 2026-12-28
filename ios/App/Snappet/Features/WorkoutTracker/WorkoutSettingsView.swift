import SwiftUI

/// The Settings section: preferred weight unit, a quick summary, and management of custom
/// exercises (browse → delete). Weight unit is the app-wide default for new routines/sessions.
struct WorkoutSettingsView: View {
    @Binding var unitRaw: String
    let customExercises: [CustomExercise]
    let history: [WorkoutSession]
    let open: (Exercise) -> Void
    let deleteCustom: (CustomExercise) -> Void

    @Environment(AppModel.self) private var app
    @State private var showingHRSource = false
    @AppStorage(WeightEntry.stepKey(for: .kg)) private var stepKg = 0.0
    @AppStorage(WeightEntry.stepKey(for: .lb)) private var stepLb = 0.0
    @AppStorage(KeepScreenAwakeMode.storageKey) private var keepAwakeRaw = KeepScreenAwakeMode.defaultMode.rawValue
    /// How long a gym climb lives before the setters reset it (prompt 185) — read by `ActivityIdentity`.
    @AppStorage(ActivityIdentity.resetDaysKey) private var climbResetDays = ActivityIdentity.defaultResetDays
    /// "Time's up. Next up, …" spoken when a count-down ends (prompt 342) — read by the session player.
    @AppStorage(TimerCue.enabledKey) private var spokenTimerCues = true
    /// Which voice says it and how fast (prompt 349) — read by `SpokenCueService` as each line is spoken.
    @AppStorage(CueVoice.voiceKey) private var cueVoiceID = CueVoice.systemDefaultID
    @AppStorage(CueVoice.speedKey) private var cueSpeedRaw = CueVoice.Speed.normal.rawValue
    /// On a timed drill, Record a set runs the set's timer on the camera (prompt 350) — read by the player.
    @AppStorage(RecordedSetTimer.enabledKey) private var recordTimesSet = true
    /// The phone's voices for its language, listed off the main actor when the screen opens.
    @State private var cueVoices: [CueVoice.Option] = []
    /// A routine opens in focus mode — one drill at a time (prompt 343) — read by the session player.
    @AppStorage(RoutineFocus.autoKey) private var routineFocusAuto = true

    /// What "Record a set times it" does, in whichever state it is.
    private var recordFooter: String {
        recordTimesSet
            ? "On a timed drill, Record a set starts the set's timer with the recording and shows it on the camera. At zero the recording stops and the set is logged with its clip. The camera's settings can keep it recording past zero."
            : "Record a set makes a plain clip, and the clip's length is the set's time."
    }

    /// The picker shows "System default" while the saved voice is not on the phone; the saved value is kept.
    private var cueVoiceSelection: Binding<String> {
        Binding(get: { CueVoice.selection(saved: cueVoiceID, available: cueVoices) },
                set: { cueVoiceID = $0 })
    }

    var body: some View {
        Form {
            Section("Preferences") {
                Picker("Weight unit", selection: $unitRaw) {
                    ForEach(WeightUnit.allCases) { Text($0.display.uppercased()).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                weightStepRow
            }

            Section {
                Picker("Keep screen on", selection: $keepAwakeRaw) {
                    ForEach(KeepScreenAwakeMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .accessibilityIdentifier("settings.keepScreenAwake")
            } header: {
                Text("During a workout")
            } footer: {
                Text(KeepScreenAwakeMode.resolve(keepAwakeRaw).footer)
            }
            // The controller reads the stored mode at launch; push later changes to it live.
            .onChange(of: keepAwakeRaw) { _, raw in app.screenAwake.mode = KeepScreenAwakeMode.resolve(raw) }

            Section {
                Toggle("Open routines in focus mode", isOn: $routineFocusAuto)
                    .accessibilityIdentifier("settings.routineFocus")
            } header: {
                Text("Routines")
            } footer: {
                Text("A routine starts on one drill at a time, without the exercise tabs. “Normal view” brings them back, and the target button in the top bar returns to focus.")
            }

            Section {
                Toggle("Speak when a timer ends", isOn: $spokenTimerCues)
                    .accessibilityIdentifier("settings.spokenTimerCues")
                if spokenTimerCues {
                    Picker("Voice", selection: cueVoiceSelection) {
                        Text("System default").tag(CueVoice.systemDefaultID)
                        ForEach(cueVoices) { voice in
                            Text(CueVoice.title(voice) { Locale.current.localizedString(forIdentifier: $0) })
                                .tag(voice.id)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("settings.cueVoice")
                    Picker("Speed", selection: $cueSpeedRaw) {
                        ForEach(CueVoice.Speed.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .accessibilityIdentifier("settings.cueSpeed")
                    Button("Play a sample") { app.spokenCues.speak(CueVoice.sampleLine) }
                        .accessibilityIdentifier("settings.cueSample")
                }
                Toggle("Record a set times it", isOn: $recordTimesSet)
                    .accessibilityIdentifier("settings.recordTimesSet")
            } header: {
                Text("Timers")
            } footer: {
                Text(spokenTimerCues
                     ? "When a count-down ends, a voice says “Time's up” and what comes next. It plays with the ring switch on silent and lowers your music while it speaks. More natural voices (Enhanced, Premium) are downloads in the iPhone's Settings app, under Accessibility; once downloaded they are listed here.\n\n" + recordFooter
                     : "When a count-down ends, a voice says “Time's up” and what comes next. It plays with the ring switch on silent and lowers your music while it speaks." + "\n\n" + recordFooter)
            }
            .task {
                let language = SpokenCueService.phoneLanguage
                let installed = await Task.detached { SpokenCueService.installedVoices() }.value
                cueVoices = CueVoice.options(from: installed, preferredLanguage: language)
            }

            Section {
                Button {
                    showingHRSource = true
                } label: {
                    LabeledContent("Heart-rate source", value: app.liveWorkout.activeKind.title)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("openHeartRateSource")
                NavigationLink {
                    ForceSensorSettingsView()
                } label: {
                    LabeledContent("Force sensor",
                                   value: app.forceSensor.state.isConnected ? (app.forceSensor.connectedName ?? "Connected")
                                       : app.forceSensor.hasRememberedSensor ? (app.forceSensor.rememberedName ?? "Paired") : "Not set up")
                }
                .accessibilityIdentifier("openForceSensor")
            } header: {
                Text("Live metrics")
            } footer: {
                Text("Choose where live heart rate comes from during a workout — your Apple Watch or a Bluetooth heart-rate band. A force sensor (Tindeq Progressor) measures hangs and pulls.")
            }

            Section {
                NavigationLink {
                    UserHRProfileView()
                } label: {
                    LabeledContent("Heart-rate profile",
                                   value: app.userProfile.profile.resolvedMaxHR
                                       .map { "Max \(Int($0.rounded()))" } ?? "Not set")
                }
                .accessibilityIdentifier("openHRProfile")
            } header: {
                Text("Heart-rate profile")
            } footer: {
                Text("Personalizes heart-rate zones, % effort, and a calorie estimate across the app. Optional — without it, zones use a default ceiling.")
            }

            Section {
                NavigationLink {
                    RacketRecordingSettingsView()
                } label: {
                    Text("Racket recording")
                }
                .accessibilityIdentifier("openRacketRecording")
            } header: {
                Text("Racket sports")
            } footer: {
                Text("How matches and drills are filmed by default, the timers between drill blocks, and when to ask “Still playing?”.")
            }

            Section {
                Picker("Climbs reset after", selection: $climbResetDays) {
                    ForEach([14, 21, 28, 42, 56, 84], id: \.self) { d in Text("\(d / 7) weeks").tag(d) }
                    Text("Never").tag(3650)
                }
                .accessibilityIdentifier("settings.climbReset")
            } header: {
                Text("Library")
            } footer: {
                Text("Your gym resets its climbs. The same climb logged again after a longer gap than this counts as a new climb in your Library; inside it, a project you work across sessions stays one climb.")
            }

            Section("Your data") {
                LabeledContent("Completed workouts", value: "\(history.count)")
                LabeledContent("Custom exercises", value: "\(customExercises.count)")
            }

            if !customExercises.isEmpty {
                Section("Custom exercises") {
                    ForEach(customExercises.sorted { $0.name < $1.name }) { custom in
                        Button { open(custom.asExercise) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(custom.name).font(.headline)
                                Text(custom.asExercise.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("customExerciseRow")
                    }
                    .onDelete { offsets in
                        let sorted = customExercises.sorted { $0.name < $1.name }
                        for i in offsets { deleteCustom(sorted[i]) }
                    }
                }
            }

            Section {
                guidePhotoRows
            } header: {
                Text("Guide photos")
            } footer: {
                Text("Start/end photos for the exercise catalog (Free Exercise DB, public domain). Downloaded once from the Snappet data host; nothing is uploaded, and they work offline.")
            }

            Section {
                NavigationLink {
                    BuddyPrototypeView()
                } label: {
                    Label("Training buddy (3D prototype)", systemImage: "sparkles")
                }
                .accessibilityIdentifier("openBuddyPrototype")
            } header: {
                Text("Labs")
            } footer: {
                Text("Try the training buddy that will grow with your progress. A prototype — not tied to your workouts yet.")
            }

            Section {
                LabeledContent("Exercise catalog", value: "873 exercises")
            } footer: {
                Text("Exercise data from the Free Exercise DB (yuhonas/free-exercise-db), bundled for offline use. Everything stays on your device.")
            }
        }
        .sheet(isPresented: $showingHRSource) {
            HeartRateSourcePicker()
        }
    }

    /// Download / status / remove for the guide-photo pack. Renders the same
    /// `ExercisePhotoInstaller.shared` phase as the exercise-detail CTA so the two can't drift.
    @ViewBuilder private var guidePhotoRows: some View {
        let installer = ExercisePhotoInstaller.shared
        switch installer.phase {
        case .working(let fraction):
            GuidePhotoInstallProgress(fraction: fraction)
        default:
            if let manifest = installer.installedManifest {
                LabeledContent("Installed",
                               value: "\(manifest.sizeLabel) · \(manifest.photoCount) photos")
                Button("Update photos") {
                    Task { await installer.install() }
                }
                .accessibilityIdentifier("updateGuidePhotos")
                // A failed UPDATE must be visible here too — the pack stays installed, but the
                // user needs to know the refresh didn't happen.
                GuidePhotoInstallError(phase: installer.phase)
                Button("Remove downloaded photos", role: .destructive) {
                    installer.remove()
                }
                .accessibilityIdentifier("removeGuidePhotos")
            } else {
                Button {
                    Task { await installer.install() }
                } label: {
                    Label("Download guide photos", systemImage: "photo.badge.arrow.down")
                }
                .accessibilityIdentifier("downloadGuidePhotosSettings")
                GuidePhotoInstallError(phase: installer.phase)
            }
        }
    }

    // MARK: - Weight ± step (prompt 139)

    private var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .kg }

    /// The step the − / + weight buttons use, per unit; you can always tap a weight to type it exactly.
    private var weightStepRow: some View {
        let binding = Binding<Double>(
            get: { WeightEntry.step(stored: unit == .lb ? stepLb : stepKg, unit: unit) },
            set: { if unit == .lb { stepLb = $0 } else { stepKg = $0 } })
        return VStack(alignment: .leading, spacing: 6) {
            Text("Weight ± step")
            Picker("Weight ± step", selection: binding) {
                ForEach(WeightEntry.stepChoices(for: unit), id: \.self) { Text(SetMeasure.formatWeight($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.weightStep")
            Text("How much − and + change a weight (\(unit.display)). Tap any weight to type an exact value.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
