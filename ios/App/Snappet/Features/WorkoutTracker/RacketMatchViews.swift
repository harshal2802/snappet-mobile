import SwiftUI

// MARK: - Game-by-game match screens (prompt 249, issue #438 parity)
//
// One full-screen cover for a match filmed game by game, and for a match scored without video:
// the pro camera (prompt 255: ProCamera → ProCameraDenied, in place of the camera check and Warmup) → the game screen (DimOff · CameraViewOff · StatsOff, Warm, BdInterval,
// TnTiebreak) → Score (SaveGame) → Break (GameBreak) → Countdown (GameCountdown) → … → match over; ScoreOnly; and
// the Interrupted / InterruptedStop / Still playing? panels shared with the record-everything screen. Thin renderers
// over the pure `RacketGameFlow` (`RacketMatchFlow.swift`) and `RacketRecordingMachine` (`recording: .byUnit`); the
// camera and Photos stay in `Services/RacketRecorder.swift`.

/// What the host presents: a match's pro camera (then the game screen), or scoring without video.
struct RacketGameCoverTarget: Identifiable {
    enum Start: Equatable { case camera, scoreOnly }
    let id = UUID()
    let exerciseID: UUID
    let start: Start
}

struct RacketGameCover: View {
    /// The match, live from the host (its games update as they're logged).
    let ex: SessionExercise
    let start: RacketGameCoverTarget.Start
    let defaults: RacketRecordingDefaults
    /// The latest heart rate from the Watch / a strap (StatsOff "Heart rate"); nil ⇒ "–".
    var heartRate: Double? = nil
    /// Warmup's "How to record this match" changed it.
    let onRecordingMode: (RacketRecordingMode) -> Void
    /// "Who serves first?" (nil ⇒ Skip) and, in doubles, "Who serves first for us?" (prompt 252).
    let onFirstServer: (RacketServe.Side?, RacketDoublesServe.Player?) -> Void
    /// Save a game: the log and its set index (a new game appends; an index below the count rewrites it).
    let onUnit: (SetLog, Int) -> Void
    /// A Photos part was saved, with the game it belongs to (nil between games).
    let onPartSaved: (RecordedClip, Int?) -> Void
    /// The recording log changed: persist it on the match.
    let onLog: (RacketRecordingLog) -> Void
    /// The camera's mode strip chose Everything and the storage check passed: record everything instead, with the
    /// camera's format, zoom, focus / exposure lock and look carried into the recording screen (prompt 255).
    let onRecordEverything: (RacketCameraSetup) -> Void
    /// Match over: close; `true` ⇒ there's video to find rallies in (Score → Analyzing, via Your videos).
    let onMatchOver: (Bool) -> Void
    let onClose: () -> Void
    /// The session, for Your videos from the camera's thumbnail (prompt 255); nil ⇒ no thumbnail.
    var session: WorkoutSession? = nil

    /// The pro camera (framing, quality, mode and Warmup's choices), then the game screen.
    private enum Stage: Equatable { case camera, game }

    @State private var stage: Stage = .camera
    @State private var recorder = RacketRecorder()
    @State private var machine: RacketRecordingMachine?
    @State private var flow = RacketGameFlow(filming: true, unitIndex: 0, options: .init(sport: .tableTennis, pointsTo: 11))
    @State private var score = RacketLiveScore(rules: .init(kind: .rally, pointsTo: 11))
    /// The tally has Watch points in it (the score sheet says "Filled in from your Watch").
    @State private var scoreFromWatch = false
    @State private var now = Date()
    @State private var show: RacketRecordingShow = .dim
    @State private var thermal: RacketThermalLevel = .ok
    @State private var firstServer: RacketServe.Side?
    @State private var ourFirstServer: RacketDoublesServe.Player?
    /// PbSideOut (prompt 252): the serving side just lost a rally under side-out scoring; the panel shows until the next
    /// rally's tap, Undo, or this time.
    @State private var sideOutUntil: Date?
    @State private var choice: RacketRecordingMode = .byUnit
    @State private var scoring = false
    @State private var storageCheck = false
    @State private var accessDenied = false
    @State private var configured = false
    @State private var idleTimerWas = false
    @State private var watchToken: UUID?
    /// "11–9", the game just saved (the break's Watch header).
    @State private var lastUnitLabel: String?
    /// Whether this match's log may be written (an earlier record-everything log on it is never overwritten).
    @State private var writesLog = true
    /// LiveTag (prompt 251): the last rally's stretch on the recording, while it's being tagged.
    @State private var liveTag: ClosedRange<Double>?
    /// Options → "Start and score from your Watch" (prompt 255): off detaches the Watch from this match.
    @State private var useWatch = true
    /// Your videos over the camera (the thumbnail).
    @State private var videos: RacketVideosTarget?
    /// While recording (prompt 256): free space and battery for the status and the low-space guard, sampled every 10 s.
    @State private var storageFree: Int64?
    @State private var battery: Int?
    @State private var charging = false
    @State private var ticks = 0
    /// "HD · 30 from next game": applied when the next game starts, never mid-file.
    @State private var pendingFormat = RacketPendingFormat()
    /// ProCameraSpace "Free space": the storage screen.
    @State private var freeSpace = false
    /// A Watch was linked when the camera opened (so its loss is "Watch off").
    @State private var watchWasLinked = false
    /// Everything chosen on a match that already has a recording (prompt 263): the reason, until OK.
    @State private var everythingBlocked: String?

    private var sport: RacketSport { ex.racketSport ?? ex.racketFormat.sport }
    private var unit: RacketUnit { sport.unit }
    private var sides: (us: String, them: String) { RacketWatchCopy.sides(opponent: ex.opponent, doubles: ex.isDoubles) }
    private var unitTitle: String { RacketGameCopy.unitTitle(unit, index: flow.unitIndex) }

    var body: some View {
        ZStack {
            switch stage {
            case .camera: proCamera
            case .game: game
            }
        }
        // One preview for the cover's life (device feedback round 2: attaching one mid-recording stopped the recording).
        // The camera's look shows on the live picture before recording only (preview only, never recorded).
        .racketPersistentPreview(session: recorder.session, fake: recorder.fake,
                                 look: stage == .camera ? RacketLookPreview(recorder.setup.look) : .none)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .racketFinishRefusal(exerciseID: ex.id)
        .onAppear { RacketLiveCovers.shared.opened(ex.id, .game); recorder.screenAppeared(); setUp() }
        .onChange(of: useWatch) { _, on in setWatch(on) }
        .sheet(isPresented: $freeSpace) {
            // "Free space" (ProCameraSpace): the storage screen, in the app — opening Settings would leave Snappet, which
            // stops the recording. Its quality becomes the next game's.
            RacketStorageSheet(mode: .match, defaultQuality: recorder.setup.format.quality, cancelLabel: "Back") { q in
                pendingFormat.choose(RacketCameraFormat(quality: q, fps: 30))
            }
            .presentationDetents([.large])
        }
        .sheet(item: $videos) { t in
            if let session { RacketVideosCover(session: session, start: t.start) { videos = nil } }
        }
        .onDisappear { RacketLiveCovers.shared.closed(ex.id); tearDown() }
        .onChange(of: watchState) { _, s in if let s { RacketWatchRelay.shared.publish(s) } }
        .onChange(of: firstServer) { _, f in
            // Side-out: who serves the first rally is part of the tally; rebuild it while the game hasn't started.
            if score.isEmpty { score = RacketLiveScore(rules: ex.racketLiveRules(unitIndex: flow.unitIndex, firstServer: .some(f))) }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                now = Date()
                tick()
            }
        }
        .task {
            // Free space every 10 s, read off the main thread (prompt 350: asked on it, the read froze the score
            // buttons and the timer for a moment each time).
            if let test = RacketRecorder.testStorage { storageFree = test.free }
            while !Task.isCancelled {
                let space = await RacketRecorder.storageInBackground()
                storageFree = space?.free ?? storageFree
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .sheet(isPresented: $scoring) {
            RacketSaveGameSheet(ex: ex, unitIndex: flow.unitIndex, live: score, fromWatch: scoreFromWatch,
                                filming: flow.filming, options: $flow.options,
                                durationSec: flow.gameStartedAt.map { Date().timeIntervalSince($0) },
                                onSave: { log, startBreak in saveGame(log, startBreak: startBreak) },
                                onCancel: { step { $0.cancelScore() } })
                .interactiveDismissDisabled()
        }
        .alert("Can’t record this match again", isPresented: Binding(get: { everythingBlocked != nil },
                                                               set: { if !$0 { everythingBlocked = nil } })) {
            Button("OK", role: .cancel) { everythingBlocked = nil }
                .accessibilityIdentifier("racket.recordBlocked.ok")
        } message: {
            Text(everythingBlocked ?? "")
        }
        .sheet(isPresented: $storageCheck) {
            RacketStorageSheet(mode: .match, defaultQuality: recorder.setup.format.quality, cancelLabel: "Back") { quality in
                onRecordingMode(.everything)
                onFirstServer(firstServer, ourFirstServer)
                onRecordEverything(recorder.setup.with(quality: quality))
            }
            .presentationDetents([.large])
        }
    }

    // MARK: Set-up

    private func setUp() {
        RacketRecorder.trace("game cover setUp configured=\(configured)")
        guard !configured else { return }
        configured = true
        idleTimerWas = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        firstServer = ex.racketFirstServerRaw.flatMap(RacketServe.Side.init(rawValue:))
        ourFirstServer = ex.isDoubles ? ex.racketOurFirstServer : nil
        choice = ex.racketRecording == .everything ? .everything : .byUnit
        show = .initialGame
        writesLog = ex.racketRecordingLog.map(\.isGameByGame) ?? true
        let filming = start == .camera
        flow = RacketGameFlow(filming: filming, unitIndex: ex.sets.count,
                              options: .init(sport: sport, pointsTo: ex.racketFormat.pointsTo),
                              startInWarmup: filming)
        score = RacketLiveScore(rules: ex.racketLiveRules(unitIndex: ex.sets.count, firstServer: .some(firstServer)))
        if filming {
            stage = .camera
            openCamera()
        } else {
            stage = .game
            flow.startGame(now: Date())
        }
        watchToken = RacketWatchRelay.shared.attach(ex.id) { command, at in handleWatch(command, now: at) }
        if let s = watchState { RacketWatchRelay.shared.publish(s) }
    }

    private func openCamera() {
        recorder.onThermal = { level in thermal = level }
        thermal = recorder.thermal
        recorder.onPartSaved = { clip in
            guard var m = machine else { onPartSaved(clip, nil); return }
            let index = m.log.flatMap { l in l.gameIndex(at: l.offset(clip.capturedAt)) }
            onPartSaved(clip, index)
            m.assetSaved(localIdentifier: clip.localIdentifier, startedAt: clip.capturedAt, durationSec: clip.durationSec)
            machine = m
            persistLog()
        }
        recorder.onInterruptionEnded = {
            // A call / another app / leaving the app ended: a new part of the same game, by itself (ProCameraInterrupted).
            if let r = machine?.interruption, RacketInterruptionCopy.autoResumes(r) { machineAct { $0.resume(now: Date()) } }
        }
        watchWasLinked = watchLinked
        recorder.onInterrupted = { reason in
            guard var m = machine else { return }
            m.interrupt(reason, now: Date())
            machine = m
            persistLog()
            Haptics.warning()
        }
        Task {
            let ok = await RacketRecorder.requestAccess()
            RacketRecorder.trace("camera check access ok=\(ok)")
            accessDenied = !ok || Self.deniedForTests
            // The camera opens on the quality saved for every match, and the match's look if it has one.
            var initial = RacketCameraSetup(format: defaults.cameraFormat)
            initial.look = ex.racketRecordingLog?.lookRaw.flatMap(RacketLook.init(rawValue:)) ?? .original
            if ok { recorder.startPreview(setup: initial) }
        }
    }

    private func tearDown() {
        let was = idleTimerWas, id = ex.id, token = watchToken
        recorder.screenDisappeared {
            UIApplication.shared.isIdleTimerDisabled = was
            if let token { RacketWatchRelay.shared.detach(id, token: token) }
        }
    }

    // MARK: Flow plumbing

    /// Run one flow event, then reconcile the machine: game marks, interval marks, capture.
    private func step(_ event: (inout RacketGameFlow) -> [RacketGameFlow.Effect]) {
        let before = flow.phase
        let effects = event(&flow)
        let at = Date()
        if var m = machine, !m.isEnded {
            var machineEffects: [RacketRecordingMachine.Effect] = []
            for e in effects {
                switch e {
                case .resumeCapture:
                    // A lighter quality chosen while recording starts with the next game (never mid-file).
                    if !recorder.isCapturing, let f = pendingFormat.takeAtBoundary() { recorder.setFormat(f) }
                    machineEffects += m.resumeCapture(now: at)
                case .pauseCapture: machineEffects += m.pauseCapture(now: at)
                case .openScore, .matchOver: break
                }
            }
            let wasGame = before == .playing || isInterval(before) || isScoring(before)
            let isGame = flow.phase == .playing || isInterval(flow.phase) || isScoring(flow.phase)
            if !wasGame && isGame { m.openGame(index: flow.unitIndex, now: at) }
            if wasGame && !isGame { m.closeGame(now: at) }
            if !isInterval(before) && isInterval(flow.phase) { m.openInterval(now: at) }
            if isInterval(before) && !isInterval(flow.phase) { m.closeInterval(now: at) }
            if effects.contains(.matchOver) { machineEffects += m.end(now: at) }
            machine = m
            perform(machineEffects)
            persistLog()
        }
        for e in effects {
            switch e {
            case .openScore: scoring = true
            case .matchOver:
                Haptics.success()
                let hasVideo = (machine?.log?.recordedSec(now: at) ?? 0) > 0 && writesLog
                onMatchOver(hasVideo)
            case .resumeCapture, .pauseCapture: break
            }
        }
    }

    private func isInterval(_ p: RacketGameFlow.Phase) -> Bool {
        switch p { case .interval, .intervalPaused: return true; default: return false }
    }
    private func isScoring(_ p: RacketGameFlow.Phase) -> Bool { if case .scoring = p { return true } else { return false } }
    private func isPlaying(_ p: RacketGameFlow.Phase) -> Bool { p == .playing || isInterval(p) || isScoring(p) }

    private func perform(_ effects: [RacketRecordingMachine.Effect]) {
        for e in effects {
            switch e {
            case .startCapture: recorder.startCapture()
            case .stopCapture: recorder.stopCapture()
            case .askStillPlaying: Haptics.warning()
            case .ended(let route):
                // Still playing? timed out, or End from an interruption: confirm the game, then match over.
                if route == .score, flow.phase == .playing || isInterval(flow.phase) {
                    _ = flow.endGame(matchOver: true, now: Date())
                    scoring = true
                }
            case .logBlock, .continueWithoutVideo: break
            }
        }
    }

    private func machineAct(_ event: (inout RacketRecordingMachine) -> [RacketRecordingMachine.Effect]) {
        guard var m = machine else { return }
        let effects = event(&m)
        machine = m
        perform(effects)
        persistLog()
    }

    private func persistLog() {
        guard writesLog, var log = machine?.log else { return }
        log.split = RacketGameByGameSplit.split(log, now: log.endedAt ?? Date()) ?? log.split
        onLog(log)
    }

    private func tick() {
        ticks += 1
        if ticks % 20 == 1 {
            battery = RacketRecorder.batteryPercent()
            charging = RacketRecorder.isCharging()
        }
        // Low space (prompt 256): stop cleanly before the disk fills (`RacketSpaceGuard.stopSec` of room left).
        if let m = machine, m.capturing, m.interruption == nil, RacketSpaceGuard.mustStop(roomSec: roomSec) {
            machineAct { $0.interrupt(.storageFull, now: Date()); return [.stopCapture] }
        }
        step { $0.tick(now: now) }
        machineAct { $0.tick(now: now) }
        if let m = machine, m.interruption == nil, !m.isEnded { recorder.ensureCapturing(m.capturing) }
        // After a resumed interruption the flow says whether a break / interval is recording.
        if let m = machine, !m.isEnded, m.interruption == nil, m.capturing != flow.wantsCapture, m.phase == .recordingMatch {
            machineAct { flow.wantsCapture ? $0.resumeCapture(now: Date()) : $0.pauseCapture(now: Date()) }
        }
    }

    // MARK: Actions

    /// Warmup "Start recording" / the Watch's Start.
    private func startRecording() {
        if choice == .everything {
            // One recording per entry (prompt 263, F1): a match that already has a recording can't record everything
            // over it (that would replace its games' video, split and tags).
            if let reason = RacketRecordingGuard.recordEverythingBlock(ex) {
                everythingBlocked = reason
                return
            }
            storageCheck = true
            return
        }
        // Game by game over a record-everything recording would start a second log too (prompt 263, F1).
        if let reason = RacketRecordingGuard.gameByGameBlock(ex) {
            everythingBlocked = reason
            return
        }
        onRecordingMode(.byUnit)
        onFirstServer(firstServer, ourFirstServer)
        var m = RacketRecordingMachine(kind: .match, recording: .byUnit,
                                       stillPlayingMinutes: defaults.stillPlayingMinutes(for: .byUnit), now: Date())
        m.baseSetIndex = ex.sets.count
        // The camera's quality and look (prompt 255); zoom, focus and lock stay on this same camera.
        m.quality = recorder.setup.format.quality
        m.fps = recorder.setup.format.fps
        m.lookRaw = recorder.setup.look.isOriginal ? nil : recorder.setup.look.rawValue
        if let old = ex.racketRecordingLog, old.isGameByGame { m.continueLog(old) }
        let effects = m.start(now: Date())
        machine = m
        perform(effects)
        stage = .game
        step { $0.startGame(now: Date()) }
        Haptics.tap()
    }

    private func point(us: Bool, fromWatch: Bool) {
        guard flow.phase == .playing || isInterval(flow.phase) else { return }
        let first = score.isEmpty
        guard score.point(us ? .us : .them) else { return }
        if fromWatch { scoreFromWatch = true }
        // PbSideOut: the serving side lost the rally (no point) — show who serves next until the next rally.
        sideOutUntil = score.rules.isSideOut && !score.tally.serveChanges.isEmpty && flow.filming
            ? Date().addingTimeInterval(RacketGameCopy.sideOutShowSec) : nil
        machineAct { m in
            m.noteActivity(now: Date())
            if first { m.mark(.firstPoint, now: Date()) }
            m.markPoint(us: us, now: Date())
            return []
        }
        let s = score
        step { $0.pointsChanged(s, now: Date()) }
        Haptics.tap()
    }

    private func undo() {
        guard flow.phase == .playing, score.undo() else { return }
        sideOutUntil = nil
        machineAct { $0.dropLastPoint(); return [] }
    }

    private func mark() {
        machineAct { $0.mark(.moment, now: Date()); return [] }
        Haptics.tap()
    }

    private func saveGame(_ log: SetLog, startBreak: Bool) {
        let index = flow.unitIndex
        onUnit(log, index)
        lastUnitLabel = log.racketScore.map(\.label)
        var units = ex.sets.map(\.racketScore)
        if index < units.count { units[index] = log.racketScore } else { units.append(log.racketScore) }
        let decided = RacketScoring.state(units: units.compactMap { $0 }, format: ex.racketFormat, end: ex.racketEnd).isDecided
        step { $0.saved(startBreak: startBreak, decided: decided, now: Date()) }
        if !flow.isEnded { resetScoreForNext() }
    }

    private func resetScoreForNext() {
        score = RacketLiveScore(rules: ex.racketLiveRules(unitIndex: flow.unitIndex, firstServer: .some(firstServer)))
        scoreFromWatch = false
        sideOutUntil = nil
    }

    /// InterruptedStop "Keep scoring without video" → ScoreOnly with the same game and tally.
    private func keepScoringWithoutVideo() {
        machineAct { $0.continueWithoutVideo(now: Date()) }
        recorder.stopPreview()
        let kept = score
        var f = RacketGameFlow(filming: false, unitIndex: flow.unitIndex, options: flow.options, startInWarmup: false)
        f.startGame(now: flow.gameStartedAt ?? Date())
        flow = f
        score = kept
    }

    /// ScoreOnly "Start recording instead" → the pro camera; the game in progress keeps its tally.
    private func startRecordingInstead() {
        let kept = score
        flow = RacketGameFlow(filming: true, unitIndex: flow.unitIndex, options: flow.options, startInWarmup: true)
        score = kept
        machine = nil
        stage = .camera
        openCamera()
    }

    // MARK: The Watch

    private var watchContext: RacketWatchContext {
        var c = RacketWatchContext(ex)
        c.unitNumber = flow.unitIndex + 1
        c.firstServer = firstServer
        c.ourFirstServer = ourFirstServer
        return c
    }

    private var watchState: RacketWatchState? {
        guard configured else { return nil }
        return RacketWatchBridge.gameCoverState(flow, machine: machine, context: watchContext, score: score,
                                                lastUnitLabel: lastUnitLabel, now: now)
    }

    private func handleWatch(_ command: RacketWatchCommand, now at: Date) {
        machineAct { $0.noteActivity(now: at); return [] }
        switch RacketWatchBridge.gameAction(command, phase: flow.phase) {
        case .startGame:
            if stage == .camera, !accessDenied, useWatch { startRecording() } else if stage == .game { step { $0.startGame(now: at) } }
        case .point(let us): point(us: us, fromWatch: true)
        case .undo: undo()
        case .endGame: step { $0.endGame(matchOver: false, now: at) }
        case .endMatch:
            if isScoring(flow.phase) || flow.phase == .playing || isInterval(flow.phase) {
                step { $0.endGame(matchOver: true, now: at) }
            } else {
                step { $0.endMatch() }
            }
        case .mark: mark()
        case .pauseTimer:
            step { f in f.pauseBreak(now: at); f.pauseInterval(now: at); return [] }
        case .resumeTimer:
            step { f in f.resumeBreak(now: at); f.resumeInterval(now: at); return [] }
        case .add(let sec):
            if case .countdown = flow.phase { step { $0.extendCountdown(by: sec); return [] } }
            else { step { f in f.addBreak(sec); f.addInterval(sec); return [] } }
        case .skip:
            if isInterval(flow.phase) { step { $0.endInterval() } } else { step { $0.skipBreak(now: at); return [] } }
        case .keepPlaying: machineAct { $0.keepPlaying(now: at); return [] }
        case .stopRecording:
            machineAct { $0.keepPlaying(now: at); return [] }
            step { $0.endGame(matchOver: true, now: at) }
        case .none: break
        }
    }

    // MARK: The pro camera (prompt 255: ProCamera → ProCameraDenied)

    /// UI tests (`-uiTestCameraDenied`, DEBUG): show the no-access state with the fake camera.
    private static var deniedForTests: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-uiTestCameraDenied")
        #else
        return false
        #endif
    }

    private var proCamera: some View {
        RacketProCameraView(
            recorder: recorder, sport: sport, unit: unit,
            mode: $choice, accessDenied: accessDenied,
            firstServer: $firstServer,
            ourFirstServer: ex.isDoubles && sport != .squash ? $ourFirstServer : nil,
            sides: sides, partnerName: RacketServeCopy.name(.partner, partner: ex.partner),
            show: $show, useWatch: $useWatch,
            watchAvailable: RacketWatchRelay.shared.isAvailable || ProcessInfo.processInfo.arguments.contains("-uiTestWatchReady"),
            thumbnailID: ex.racketRecordingLog?.assets.last?.localIdentifier,
            thumbnailTurns: ex.racketRecordingLog?.quarterTurns,
            onVideos: session == nil ? nil : { videos = RacketVideosTarget(start: .videos) },
            onShutter: startRecording,
            onClose: onClose,
            onPlayWithoutVideo: playWithoutVideo)
    }

    /// ProCameraDenied "Play without video": the existing no-video path (ScoreOnly) for this match.
    private func playWithoutVideo() {
        recorder.stopPreview()
        let kept = score
        var f = RacketGameFlow(filming: false, unitIndex: flow.unitIndex, options: flow.options, startInWarmup: false)
        f.startGame(now: Date())
        flow = f
        score = kept
        stage = .game
    }

    /// Options → "Start and score from your Watch".
    private func setWatch(_ on: Bool) {
        if on {
            guard watchToken == nil else { return }
            watchToken = RacketWatchRelay.shared.attach(ex.id) { command, at in handleWatch(command, now: at) }
            if let s = watchState { RacketWatchRelay.shared.publish(s) }
        } else if let token = watchToken {
            RacketWatchRelay.shared.detach(ex.id, token: token)
            watchToken = nil
        }
    }

    // MARK: The game screen

    @ViewBuilder private var game: some View {
        ZStack {
            if usesCamera {
                liveCamera
            } else {
                VStack(spacing: 12) {
                    gameHeader
                    if flow.filming { filmingContent } else { scoreOnlyContent }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            #if DEBUG
            // UI tests only (`-uiTestWatchTaps`): stand-ins for the Watch's score taps, which the simulator can't send —
            // the game screen has no score buttons of its own (DimOff), so PbSideOut is reached this way.
            if ProcessInfo.processInfo.arguments.contains("-uiTestWatchTaps"), flow.filming, !usesCamera {
                HStack {
                    Button("W+us") { point(us: true, fromWatch: true) }.accessibilityIdentifier("racket.test.watchUs")
                    Button("W+them") { point(us: false, fromWatch: true) }.accessibilityIdentifier("racket.test.watchThem")
                }
                .font(.system(size: 9)).opacity(0.25)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 44).padding(.trailing, 16)
            }
            #endif
            if !usesCamera, let m = machine, flow.filming, !m.isEnded, let reason = m.interruption {
                RacketOverlay {
                    RacketInterruptionPanel(
                        header: RacketRecordingRoutes.header(mode: .match, recording: .byUnit, unit: unit,
                                                             unitNumber: flow.unitIndex + 1, block: nil, blocks: 1),
                        reason: reason, savedUpToSec: m.log?.savedUpToSec ?? 0,
                        endLabel: RacketRecordingRoutes.endLabel(.score), allowsKeepScoring: true,
                        onResume: { machineAct { $0.resume(now: Date()) } },
                        onKeepScoring: keepScoringWithoutVideo,
                        onEnd: { step { $0.endGame(matchOver: true, now: Date()) }; machineAct { $0.end(now: Date()) } })
                }
            } else if let m = machine, flow.filming, !m.isEnded, let asked = m.stillPlayingAskedAt {
                let minutes = Int((m.stillPlayingSec ?? 1800) / 60)
                RacketOverlay {
                    RacketStillPlayingPanel(
                        minutes: minutes, secondsLeft: max(0, RacketStillPlaying.answerWindowSec - now.timeIntervalSince(asked)),
                        againLine: RacketStillPlaying.again(minutes: minutes, everythingMinutes: defaults.stillPlayingEverythingMin),
                        onKeep: { machineAct { $0.keepPlaying(now: Date()); return [] } },
                        onStop: {
                            machineAct { $0.keepPlaying(now: Date()); return [] }
                            step { $0.endGame(matchOver: true, now: Date()) }
                        })
                }
            }
        }
    }

    // MARK: The camera while recording (prompt 256: ProCameraRecording → ProCameraSpace, ProCameraBreak)

    /// The camera draws the game and the break; the interval, the countdown, ScoreOnly, the side-out panel and live
    /// tagging keep their own screens.
    private var usesCamera: Bool {
        guard flow.filming, liveTag == nil, !showsSideOut else { return false }
        switch flow.phase {
        case .playing, .scoring, .breakTime, .breakPaused, .breakDone: return true
        default: return false
        }
    }

    private var inBreak: Bool {
        switch flow.phase {
        case .breakTime, .breakPaused, .breakDone: return true
        default: return false
        }
    }

    private var watchLinked: Bool {
        RacketWatchRelay.shared.isAvailable || ProcessInfo.processInfo.arguments.contains("-uiTestWatchReady")
    }

    /// Seconds of room at the current quality (the estimate; the game-by-game screen doesn't meter writes).
    private var roomSec: TimeInterval? {
        guard let free = storageFree else { return nil }
        return RacketStorageCheck.roomSec(freeBytes: free,
                                          bytesPerSec: RacketBitrate.bytesPerSecond(recorder.setup.format.config(codec: recorder.codec)))
    }

    private var conditions: RacketCameraConditions {
        var c = RacketCameraConditions()
        c.thermal = thermal
        c.interruption = machine?.interruption
        c.roomSec = roomSec
        c.batteryPercent = battery
        c.charging = charging
        c.watchOff = watchWasLinked && (!useWatch || !watchLinked)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestWatchOff") { c.watchOff = true }
        #endif
        c.format = recorder.setup.format
        return c
    }

    /// The timer's accessibility label (and what the old header said): "Recording 09:41", "Ⅱ Recording paused".
    private var statusText: String {
        let recorded = machine?.log?.recordedSec(now: now) ?? 0
        if machine == nil || machine?.isEnded == true { return "Not recording" }
        if machine?.capturing == true { return "Recording \(RacketClock.recordingHeader(recorded))" }
        if let i = machine?.interruption { return i.canResume ? "Ⅱ Recording stopped" : "■ Recording ended" }
        return "Ⅱ Recording paused"
    }

    private var nextFormatAction: RacketCameraLive.Action? {
        let boundary: RacketPendingFormat.Boundary = unit == .set ? .set : .game
        guard RacketPendingFormat.offers(current: recorder.setup.format, pending: nil) else { return nil }
        let chosen = pendingFormat.pending == RacketPendingFormat.relief
        return .init(title: RacketPendingFormat.label(boundary: boundary, chosen: chosen), id: "racket.camera.nextFormat",
                     enabled: !chosen) { pendingFormat.choose(RacketPendingFormat.relief) }
    }

    private var liveConfig: RacketCameraLive {
        let saved = machine?.log?.savedUpToSec ?? 0
        let banner = RacketCameraBanner.decide(conditions, savedUpToSec: saved)
        let endGame = (title: "End game", action: {
            step { $0.endGame(matchOver: true, now: Date()) }
            machineAct { $0.end(now: Date()) }
        })
        if inBreak {
            let capturing = machine?.capturing == true
            return RacketCameraLive(
                title: RacketCameraRecordingCopy.breakSaved(RacketGameCopy.unitTitle(unit, index: max(0, flow.unitIndex - 1)),
                                                            score: lastUnitLabel),
                titleID: "racket.camera.recTitle",
                centre: .amber(RacketCameraRecordingCopy.breakCentre(next: unitTitle, phase: flow.phase, now: now),
                               id: "racket.break.line"),
                qualityLocked: capturing,
                views: nil,
                stripActions: [
                    .init(title: "SKIP BREAK", id: "racket.break.skip", label: "Skip break") { step { $0.skipBreak(now: Date()); return [] } },
                    .init(title: "+30 S", id: "racket.break.add30", label: "Add 30 seconds") { step { $0.addBreak(30); return [] } },
                    .init(title: "MATCH OVER", id: "racket.break.endMatch", label: "Match over") { step { $0.endMatch() } },
                ],
                notice: capturing ? nil : RacketCameraRecordingCopy.breakNotice,
                shutterStops: false,
                shutter: .init(title: "Start \(unit.noun) \(flow.unitIndex + 1) now", id: "racket.break.start") {
                    step { $0.startGame(now: Date()) }
                },
                thumbnailAndOptions: true)
        }
        let card = RacketCameraLive.card(banner, onResume: { machineAct { $0.resume(now: Date(), cooled: true) } },
                                         keepScoring: .init(title: "Keep scoring without video", id: "racket.int.keepScoring",
                                                            action: keepScoringWithoutVideo),
                                         onEnd: endGame)
        let trouble = RacketCameraTrouble.pill(conditions)
        var live = RacketCameraLive(
            title: trouble ?? RacketCameraRecordingCopy.gameTitle(unitTitle, score: score.display),
            titleID: "racket.camera.recTitle",
            titleTone: trouble == nil ? .plain : .amber,
            centre: card != nil
                ? .stopped(RacketCameraRecordingCopy.stoppedAt(saved), id: "racket.game.status")
                : .timer(RacketCameraRecordingCopy.timer(machine?.log?.recordedSec(now: now) ?? 0), a11y: statusText,
                         id: "racket.game.status"),
            views: $show,
            banner: RacketCameraLive.banner(banner, nextFormat: nextFormatAction, onDim: { show = .dim },
                                            onResume: { machineAct { $0.resume(now: Date()) } }, onEnd: endGame,
                                            onFreeSpace: { freeSpace = true }),
            card: card,
            left: .init(title: "Tag", id: "racket.game.tagLast", label: "Tag last rally", enabled: canTagLive) { startLiveTag() },
            right: .init(title: "Mark", id: "racket.game.mark", label: "Mark this moment") { mark() },
            shutter: .init(title: "Stop", id: "racket.game.stop", label: "Stop recording, end \(unitTitle.lowercased())",
                           enabled: flow.phase == .playing || isInterval(flow.phase)) {
                step { $0.endGame(matchOver: false, now: Date()) }
            })
        switch show {
        case .dim:
            if inTiebreak { live.middle = AnyView(tiebreakBanner) } else { live.dim = (score.display, dimCaption) }
        case .stats:
            let tags = RacketTagSummary.make(machine?.log?.allRallies ?? [], sport: sport)
            live.middle = AnyView(RacketStatsOffPanel(score: score.display, tags: tags, sides: sides, unit: unit,
                                                      gameSec: gameSec, sessionSec: machine?.log?.recordedSec(now: now) ?? 0,
                                                      pointsLabel: RacketGameCopy.pointsLabel(sport),
                                                      points: RacketRecordStats.pointsPlayed(score), heartRate: heartRate,
                                                      afterLine: RacketGameCopy.statsAfterLine(sport)))
        case .camera: break
        }
        return live
    }

    /// The break's own controls live in Options (pause, +1 min, auto-start): the strip has Skip break, +30 s, Match over.
    private var breakOptions: AnyView? {
        guard inBreak else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            Text("Break").font(.system(size: 14, weight: .semibold)).foregroundStyle(SnappetColor.textSecondary)
            HStack(spacing: 8) {
                if case .breakPaused = flow.phase {
                    RacketWideButton("Resume", id: "racket.break.resume", primary: false) { step { $0.resumeBreak(now: Date()); return [] } }
                } else {
                    RacketWideButton("Pause", id: "racket.break.pause", primary: false) { step { $0.pauseBreak(now: Date()); return [] } }
                }
                RacketWideButton("+1 min", id: "racket.break.add60", primary: false) { step { $0.addBreak(60); return [] } }
            }
            Toggle(isOn: Binding(get: { flow.breakAutoStart }, set: { on in step { $0.setBreakAutoStart(on); return [] } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-start").font(.system(size: 15, weight: .semibold))
                    Text("Off: you start the next \(unit.noun) yourself").font(SnappetType.detail)
                        .foregroundStyle(SnappetColor.textSecondary)
                }
            }
            .tint(SnappetColor.brand)
            .accessibilityIdentifier("racket.break.autoStart")
        })
    }

    private var liveCamera: some View {
        RacketProCameraView(
            recorder: recorder, sport: sport, unit: unit, modes: [],
            mode: $choice, accessDenied: false,
            firstServer: $firstServer,
            ourFirstServer: ex.isDoubles && sport != .squash ? $ourFirstServer : nil,
            sides: sides, partnerName: RacketServeCopy.name(.partner, partner: ex.partner),
            show: $show, useWatch: $useWatch, watchAvailable: watchLinked,
            thumbnailID: ex.racketRecordingLog?.assets.last?.localIdentifier,
            thumbnailTurns: ex.racketRecordingLog?.quarterTurns,
            onVideos: session == nil ? nil : { videos = RacketVideosTarget(start: .videos) },
            onShutter: {}, onClose: onClose, onPlayWithoutVideo: {},
            live: liveConfig, optionsExtra: breakOptions, testOverlay: testOverlay)
    }

    /// UI tests (DEBUG): the Watch's score taps (`-uiTestWatchTaps`) and the phone's heat / call (`-uiTestCameraTrouble`).
    private var testOverlay: AnyView? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-uiTestWatchTaps") || args.contains("-uiTestCameraTrouble") else { return nil }
        return AnyView(HStack(alignment: .top, spacing: 6) {
            if args.contains("-uiTestWatchTaps") {
                VStack(spacing: 2) {
                    Button("W+us") { point(us: true, fromWatch: true) }.accessibilityIdentifier("racket.test.watchUs")
                    Button("W+them") { point(us: false, fromWatch: true) }.accessibilityIdentifier("racket.test.watchThem")
                }
            }
            if args.contains("-uiTestCameraTrouble") { RacketCameraTroubleButtons(recorder: recorder) }
        }
        .font(.system(size: 10)).opacity(0.5))
        #else
        return nil
        #endif
    }

    /// "● Recording 09:41 · Game 1 · Phone OK" / "Ⅱ Recording paused · Game 1 saved" / "Not recording · Game 1".
    private var gameHeader: some View {
        let recorded = machine?.log?.recordedSec(now: now) ?? 0
        let capturing = machine?.capturing == true
        let center: String = {
            switch flow.phase {
            case .breakTime, .breakPaused, .breakDone:
                return "\(RacketGameCopy.unitTitle(unit, index: max(0, flow.unitIndex - 1))) saved"
            case .countdown: return unitTitle
            default: return unitTitle
            }
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if case .countdown = flow.phase {
                    Text("Starting soon").foregroundStyle(SnappetColor.perfFresh)
                } else if !flow.filming || machine == nil || machine?.isEnded == true {
                    Text("Not recording").foregroundStyle(SnappetColor.textSecondary)
                } else if capturing {
                    HStack(spacing: 6) {
                        Circle().fill(SnappetColor.perfHard).frame(width: 8, height: 8)
                        Text("Recording \(RacketClock.recordingHeader(recorded))").monospacedDigit()
                    }
                    .foregroundStyle(SnappetColor.perfHard)
                } else if let i = machine?.interruption {
                    Text(i.canResume ? "Ⅱ Recording stopped" : "■ Recording ended").foregroundStyle(SnappetColor.perfModerate)
                } else {
                    Text("Ⅱ Recording paused").foregroundStyle(SnappetColor.perfModerate)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .accessibilityIdentifier("racket.game.status")
            Spacer(minLength: 4)
            Text(center).font(.system(size: 15, weight: .semibold)).accessibilityIdentifier("racket.game.unit")
            if flow.filming, isPlaying(flow.phase) {
                Spacer(minLength: 4)
                Text(rightLabel.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(rightLabel.color)
                    .accessibilityIdentifier("racket.game.phone")
            }
        }
    }

    private var rightLabel: (text: String, color: Color) {
        if isInterval(flow.phase) {
            return flow.options.pauseRecordingInInterval ? ("Recording paused", SnappetColor.textSecondary)
                                                         : ("Keeps recording", SnappetColor.textSecondary)
        }
        return thermal == .ok ? (thermal.headerLabel, SnappetColor.perfFresh) : (thermal.headerLabel, SnappetColor.perfModerate)
    }

    @ViewBuilder private var filmingContent: some View {
        switch flow.phase {
        case .warmup, .ended: Spacer()
        case .interval, .intervalPaused: intervalPanel
        case .breakTime, .breakPaused, .breakDone: breakPanel
        case .countdown(let endsAt): countdownPanel(endsAt)
        case .playing, .scoring:
            if thermal != .ok {
                warmContent
            } else if let range = liveTag {
                liveTagContent(range)
            } else if showsSideOut {
                sideOutContent
            } else {
                playingContent
                if show != .dim { RacketTrackingOffRow() }
                RacketShowSwitcher(show: $show)
                nextAndStop
            }
        }
    }

    private var serveInfo: RacketDoublesServe.Info? {
        RacketDoublesServe.info(sport: sport, rules: score.rules, firstServer: firstServer, ourFirst: ourFirstServer,
                                unitIndex: flow.unitIndex, previous: Array(ex.racketUnits.prefix(flow.unitIndex)),
                                points: score.points, doubles: ex.isDoubles)
    }

    private var caption: String {
        if score.rules.isSideOut {
            return RacketServeCopy.sideOutCaption(score.tally, unitTitle: unitTitle, them: sides.them, doubles: ex.isDoubles)
        }
        let info = serveInfo
        return RacketGameCopy.scoreCaption(sport: sport, unitIndex: flow.unitIndex, score: score, server: info?.side,
                                           them: sides.them, fromWatch: scoreFromWatch,
                                           player: info?.player.map { RacketServeCopy.name($0, partner: ex.partner) })
    }

    /// ProCameraDim: "Game 1 · Alex serving" — table tennis names the server once it's known (the board), where its
    /// other screens say "Score from Watch"; the other sports already name the server or the set.
    private var dimCaption: String {
        guard sport == .tableTennis, let side = serveInfo?.side else { return caption }
        return side == .us ? "\(unitTitle) · you’re serving" : "\(unitTitle) · \(sides.them) serving"
    }

    private var showsSideOut: Bool {
        guard let until = sideOutUntil, score.rules.isSideOut, !score.tally.serveChanges.isEmpty else { return false }
        return now < until
    }

    /// PbSideOut: "Server 1 lost the rally · No point. Your partner serves next. · 4 – 2 – 2", then (server 2 lost)
    /// "Side-out. They serve next. · 2 – 4 – 1"; the footnote and Undo; Next game / Stop.
    private var sideOutContent: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            ForEach(Array(score.tally.serveChanges.enumerated()), id: \.offset) { k, c in
                let copy = RacketServeCopy.sideOutPanel(c, sides: sides, doubles: ex.isDoubles)
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.title).font(.system(size: 17, weight: .bold))
                    Text(copy.line).font(.system(size: 15)).foregroundStyle(SnappetColor.textSecondary)
                    Text(c.callAfter).font(.system(size: 54, weight: .light)).monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("racket.sideOut.call.\(k)")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SnappetColor.hairline))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("racket.sideOut.panel.\(k)")
            }
            Text(RacketServeCopy.sideOutFootnote).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("racket.sideOut.footnote")
            RacketWideButton("Undo", id: "racket.sideOut.undo", primary: false) { undo() }
            Spacer(minLength: 0)
            nextAndStop
        }
    }

    private var inTiebreak: Bool { score.rules.kind == .sets && score.tally.inTiebreak && !score.isFinished }

    @ViewBuilder private var playingContent: some View {
        switch show {
        case .dim:
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                if inTiebreak { tiebreakBanner } else { bigScore(size: 76) }
                Text(RacketGameCopy.recordingLine(sport)).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("racket.game.line")
                RacketWideButton("Mark this moment", id: "racket.game.mark", primary: false) { mark() }
                if canTagLive {
                    RacketWideButton("Tag last rally", id: "racket.game.tagLast", primary: false) { startLiveTag() }
                }
                RacketTrackingOffRow()
                Spacer(minLength: 0)
            }
        case .camera:
            VStack(spacing: 10) {
                Color.clear.racketPreviewSlot()
                    .overlay {
                        if recorder.fake {
                            Text("Camera preview shows here on a device")
                                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("racket.game.preview")
                HStack(spacing: 10) {
                    RacketStat(value: score.display, label: inTiebreak ? "Tiebreak" : "Score").accessibilityIdentifier("racket.game.cameraScore")
                    RacketStat(value: RacketClock.elapsed(gameSec), label: "\(unit.noun.capitalized) time")
                }
                Text(RacketGameCopy.cameraTrackingOffLine).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .multilineTextAlignment(.center)
                if canTagLive {
                    RacketWideButton("Tag last rally", id: "racket.game.tagLast", primary: false) { startLiveTag() }
                }
            }
        case .stats:
            let tags = RacketTagSummary.make(machine?.log?.allRallies ?? [], sport: sport)
            RacketStatsOffPanel(score: score.display, tags: tags, sides: sides, unit: unit,
                                gameSec: gameSec, sessionSec: machine?.log?.recordedSec(now: now) ?? 0,
                                pointsLabel: RacketGameCopy.pointsLabel(sport),
                                points: RacketRecordStats.pointsPlayed(score), heartRate: heartRate,
                                afterLine: RacketGameCopy.statsAfterLine(sport))
        }
    }

    private var gameSec: TimeInterval { flow.gameStartedAt.map { now.timeIntervalSince($0) } ?? 0 }

    // MARK: LiveTag (prompt 251)

    /// Tag last rally needs a recording to put the rally on.
    private var canTagLive: Bool {
        guard writesLog, let m = machine, !m.isEnded, m.interruption == nil, m.log != nil else { return false }
        return flow.phase == .playing
    }

    private func startLiveTag() {
        guard let log = machine?.log else { return }
        let t = log.offset(Date())
        liveTag = RacketLiveTag.range(now: t, since: RacketLiveTag.boundary(log: log, before: t))
        Haptics.tap()
    }

    /// LiveTag board: the camera on top (this screen's one preview slot), then who won / how it ended / Done.
    private func liveTagContent(_ range: ClosedRange<Double>) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                Color.clear.racketPreviewSlot()
                    .overlay {
                        if recorder.fake {
                            Text("Camera preview shows here on a device")
                                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 170)
                    .accessibilityIdentifier("racket.liveTag.preview")
                RacketLiveTagPanel(sport: sport, sides: sides,
                                   number: RacketLiveTag.number(of: range, in: machine?.log?.allRallies ?? []),
                                   lengthSec: range.upperBound - range.lowerBound,
                                   onDone: { w, e, notRally in
                                       machineAct { $0.tagLastRally(range: range, winner: w, ending: e, notRally: notRally, now: Date()); return [] }
                                       liveTag = nil
                                       Haptics.success()
                                   },
                                   onCancel: { liveTag = nil })
            }
        }
    }

    private func bigScore(size: CGFloat, caption showsCaption: Bool = true) -> some View {
        VStack(spacing: 4) {
            Text(score.display).font(.system(size: size, weight: .light)).monospacedDigit()
                .contentTransition(.numericText())
                .accessibilityIdentifier("racket.game.score")
            // ScoreOnly has no caption: its header already says "Game 1" (XxScoreOnly boards).
            if showsCaption {
                Text(caption).font(.system(size: 15)).foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("racket.game.caption")
            }
        }
    }

    /// TnTiebreak: "Tiebreak 5 – 4 · Set 1 · games 6–6 · first to 7, win by 2".
    private var tiebreakBanner: some View {
        VStack(spacing: 8) {
            Text("Tiebreak").font(.system(size: 17, weight: .semibold)).accessibilityIdentifier("racket.game.tiebreak")
            Text(score.display).font(.system(size: 76, weight: .light)).monospacedDigit()
                .accessibilityIdentifier("racket.game.score")
            Text(RacketGameCopy.tiebreakLine(unitIndex: flow.unitIndex, gamesTo: ex.racketFormat.pointsTo))
                .font(.system(size: 15)).foregroundStyle(SnappetColor.textSecondary)
                .accessibilityIdentifier("racket.game.tiebreakLine")
            Text(RacketGameCopy.tiebreakWatchLine).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SnappetColor.hairline))
        }
    }

    /// Warm / PhoneWarm: the camera view pauses, recording continues.
    private var warmContent: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("▲ Camera view and live tracking paused").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SnappetColor.perfModerate)
                    .accessibilityIdentifier("racket.game.warm")
                Text("Your recording is safe and continues. You can still keep score and mark moments.")
                    .font(.system(size: 14))
                Text("Shade the phone or take off its case if you can.").font(SnappetType.detail)
                    .foregroundStyle(SnappetColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SnappetColor.perfModerate, lineWidth: 1))
            Spacer(minLength: 0)
            bigScore(size: 64)
            RacketWideButton("Mark this moment", id: "racket.game.mark", primary: false) { mark() }
            Spacer(minLength: 0)
            nextAndStop
        }
    }

    private var nextAndStop: some View {
        HStack(spacing: 10) {
            RacketWideButton("Next \(unit.noun)", id: "racket.game.next", primary: false) {
                step { $0.endGame(matchOver: false, now: Date()) }
            }
            RacketStopButton(title: "Stop", id: "racket.game.stop") { step { $0.endGame(matchOver: true, now: Date()) } }
        }
    }

    // MARK: Interval (BdInterval)

    private var intervalPanel: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            if let d = flow.display(now: now) { RacketTimerRing(display: d) }
            Text("Interval. Someone reached \(flow.options.intervalAt ?? 11) first.").font(.system(size: 15))
                .foregroundStyle(SnappetColor.textSecondary)
                .accessibilityIdentifier("racket.interval.line")
            HStack(spacing: 10) {
                if case .intervalPaused = flow.phase {
                    RacketWideButton("Resume", id: "racket.interval.resume", primary: false) { step { $0.resumeInterval(now: Date()); return [] } }
                } else {
                    RacketWideButton("Pause", id: "racket.interval.pause", primary: false) { step { $0.pauseInterval(now: Date()); return [] } }
                }
                RacketWideButton("+30 s", id: "racket.interval.add30", primary: false) { step { $0.addInterval(30); return [] } }
            }
            RacketWideButton("Skip interval", id: "racket.interval.skip") { step { $0.endInterval() } }
            RacketBox {
                Toggle(isOn: Binding(get: { flow.options.pauseRecordingInInterval },
                                     set: { on in step { $0.setPauseRecordingInInterval(on) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pause recording during intervals").font(.system(size: 15, weight: .semibold))
                        Text("Off keeps one clip for the game").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    }
                }
                .tint(SnappetColor.brand)
                .accessibilityIdentifier("racket.interval.pauseRecording")
            }
            Text("The game continues without a new clip or a new score.").font(SnappetType.detail)
                .foregroundStyle(SnappetColor.textSecondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: Break (GameBreak)

    private var breakPanel: some View {
        let next = flow.unitIndex + 1
        return VStack(spacing: 14) {
            Spacer(minLength: 0)
            if let d = flow.display(now: now) { RacketTimerRing(display: d) }
            Text(RacketGameCopy.breakLine(unit: unit, next: next, autoStart: flow.breakAutoStart))
                .font(.system(size: 15)).foregroundStyle(SnappetColor.textSecondary)
                .accessibilityIdentifier("racket.break.line")
            if flow.phase == .breakDone {
                RacketWideButton("Start \(unit.noun) \(next)", id: "racket.break.start") { step { $0.startGame(now: Date()) } }
            } else {
                HStack(spacing: 8) {
                    if case .breakPaused = flow.phase {
                        RacketWideButton("Resume", id: "racket.break.resume", primary: false) { step { $0.resumeBreak(now: Date()); return [] } }
                    } else {
                        RacketWideButton("Pause", id: "racket.break.pause", primary: false) { step { $0.pauseBreak(now: Date()); return [] } }
                    }
                    RacketWideButton("+30 s", id: "racket.break.add30", primary: false) { step { $0.addBreak(30); return [] } }
                    RacketWideButton("+1 min", id: "racket.break.add60", primary: false) { step { $0.addBreak(60); return [] } }
                }
                RacketWideButton("Skip break, start \(unit.noun.capitalized) \(next)", id: "racket.break.skip") {
                    step { $0.skipBreak(now: Date()); return [] }
                }
            }
            RacketBox {
                Toggle(isOn: Binding(get: { flow.breakAutoStart }, set: { on in step { $0.setBreakAutoStart(on); return [] } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-start").font(.system(size: 15, weight: .semibold))
                        Text("Off: you start the next \(unit.noun) yourself").font(SnappetType.detail)
                            .foregroundStyle(SnappetColor.textSecondary)
                    }
                }
                .tint(SnappetColor.brand)
                .accessibilityIdentifier("racket.break.autoStart")
            }
            Text("Your Watch taps you before it starts.").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            Spacer(minLength: 0)
            Button("End match") { step { $0.endMatch() } }
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier("racket.break.endMatch")
        }
    }

    // MARK: Countdown (GameCountdown)

    private func countdownPanel(_ endsAt: Date) -> some View {
        let left = max(0, Int(endsAt.timeIntervalSince(now).rounded(.up)))
        return VStack(spacing: 14) {
            Spacer()
            Text("\(left)").font(.system(size: 140, weight: .light)).monospacedDigit()
                .contentTransition(.numericText())
                .accessibilityIdentifier("racket.countdown.number")
            Text(flow.filming ? "Recording starts at zero" : "The \(unit.noun) starts at zero")
                .font(.system(size: 15)).foregroundStyle(SnappetColor.textSecondary)
            Spacer()
            HStack(spacing: 10) {
                RacketWideButton("Wait", id: "racket.countdown.wait") { step { $0.wait(); return [] } }
                RacketWideButton("+30 s", id: "racket.countdown.add30", primary: false) { step { $0.extendCountdown(by: 30); return [] } }
            }
            Text("Wait returns to a paused break timer.").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
        }
    }

    // MARK: ScoreOnly

    @ViewBuilder private var scoreOnlyContent: some View {
        switch flow.phase {
        case .breakTime, .breakPaused, .breakDone: breakPanel
        case .countdown(let endsAt): countdownPanel(endsAt)
        case .interval, .intervalPaused: intervalPanel
        default:
            VStack(spacing: 14) {
                HStack {
                    Spacer()
                    Button("Close") { onClose() }.font(.system(size: 15)).accessibilityIdentifier("racket.scoreOnly.close")
                }
                Spacer(minLength: 0)
                if inTiebreak { tiebreakBanner } else { bigScore(size: 84, caption: false) }
                Text("Tap who won each point. A Watch works too.").font(.system(size: 15))
                    .foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("racket.scoreOnly.line")
                HStack(spacing: 10) {
                    pointButton("\(sides.us) +1", id: "racket.scoreOnly.us", filled: true) { point(us: true, fromWatch: false) }
                    pointButton("\(sides.them) +1", id: "racket.scoreOnly.them", filled: false) { point(us: false, fromWatch: false) }
                }
                HStack(spacing: 10) {
                    RacketWideButton("Undo", id: "racket.scoreOnly.undo", primary: false) { undo() }
                        .disabled(score.isEmpty)
                    RacketWideButton("End \(unit.noun)", id: "racket.scoreOnly.end", primary: false) {
                        step { $0.endGame(matchOver: false, now: Date()) }
                    }
                }
                Button("Start recording instead") { startRecordingInstead() }
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityIdentifier("racket.scoreOnly.record")
                Spacer(minLength: 0)
            }
        }
    }

    private func pointButton(_ title: String, id: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 20, weight: .semibold))
                .foregroundStyle(filled ? Color.black : SnappetColor.ink)
                .frame(maxWidth: .infinity, minHeight: 86)
                .background(filled ? SnappetColor.brand : SnappetColor.brand.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(SnappetColor.brand.opacity(filled ? 0 : 0.8), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

extension RacketRecordingShow {
    /// The game-by-game screen opens on what Warmup's "During play, show" picked. The board's default is Dim; device
    /// feedback round 2 ("the camera view is dark — nothing visible") makes it the camera, as record everything already
    /// does at the user's request (round 1).
    static let initialGame: RacketRecordingShow = .camera
}

// MARK: - Court guide (placeholder for the court check)

/// A placeholder for the court check, which isn't built (user, device feedback round 2): corner brackets and the
/// sport's playing-area outline over the live preview, labelled as a guide — it detects nothing.
struct RacketCourtGuide: View {
    let sport: RacketSport
    /// The picture's width / height: the guide and brackets frame the letterboxed video, not the whole box (round 3).
    var videoAspect: CGFloat? = nil

    private var label: String {
        sport == .tableTennis ? "Guide only: fit the whole table inside" : "Guide only: fit the whole court inside"
    }

    var body: some View {
        GeometryReader { g in
            let r = RacketVideoOrientation.aspectFit(aspect: videoAspect, in: g.size)
            let w = r.width, h = r.height
            ZStack {
                // Corner brackets.
                Path { p in
                    let inset: CGFloat = 12, len: CGFloat = 22
                    for (x, y, dx, dy) in [(inset, inset, 1.0, 1.0), (w - inset, inset, -1.0, 1.0),
                                           (inset, h - inset, 1.0, -1.0), (w - inset, h - inset, -1.0, -1.0)] {
                        p.move(to: CGPoint(x: x + dx * len, y: y)); p.addLine(to: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: x, y: y + dy * len))
                    }
                }
                .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                // The playing area seen from behind and above: a trapezoid, narrower at the far end.
                Path { p in
                    p.move(to: CGPoint(x: w * 0.12, y: h * 0.84))
                    p.addLine(to: CGPoint(x: w * 0.88, y: h * 0.84))
                    p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.30))
                    p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.30))
                    p.closeSubpath()
                    p.move(to: CGPoint(x: w * 0.20, y: h * 0.57)); p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.57))
                }
                .stroke(SnappetColor.brand.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                VStack {
                    Spacer()
                    Text(label).font(.system(size: 12, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.black.opacity(0.6), in: Capsule())
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("racket.camera.guide")
                }
            }
            .frame(width: w, height: h)
            .position(x: r.midX, y: r.midY)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Score after a game (SaveGame / XxScore)

/// The score sheet after a game played on the game-by-game screen (or without video): Cancel · Game 1 · Later, the
/// two steppers filled in from the tally, the break options, "Save, start break" / "Save, match over".
struct RacketSaveGameSheet: View {
    let ex: SessionExercise
    let unitIndex: Int
    /// The tally for this game (Watch or phone taps); its result fills the steppers.
    let live: RacketLiveScore
    let fromWatch: Bool
    let filming: Bool
    @Binding var options: RacketGameFlow.Options
    let durationSec: TimeInterval?
    /// The game's log, and whether a break starts (Later and "Save, start break") or the match is over.
    let onSave: (SetLog, Bool) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mine = 0
    @State private var theirs = 0
    @State private var tbMine = 7
    @State private var tbTheirs = 5
    @State private var configured = false
    @State private var custom = false
    /// A stepper (or the tiebreak) was changed by hand (device walk follow-up, prompt 252).
    @State private var touched = false

    private var format: RacketFormat { ex.racketFormat }
    private var sport: RacketSport { format.sport }
    private var shown: RacketUnitScore {
        RacketUnitScore(scoreFor: mine, scoreAgainst: theirs, tiebreakFor: needsTB ? tbMine : nil,
                        tiebreakAgainst: needsTB ? tbTheirs : nil, superTiebreak: isSTB)
    }
    private var unit: RacketUnit { sport.unit }
    private var isSTB: Bool { format.isSuperTiebreak(index: unitIndex) }
    private var needsTB: Bool { !isSTB && sport.usesSets && RacketScoring.needsTiebreak(mine, theirs, gamesTo: format.pointsTo) }
    private var sides: (us: String, them: String) { RacketWatchCopy.sides(opponent: ex.opponent, doubles: ex.isDoubles) }
    private var maxValue: Int { isSTB ? 40 : sport.usesSets ? 13 : (format.cap ?? 60) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // ProCameraStop (prompt 256): "Game 1 · Later", the steppers, the line, the saves, the undo.
                HStack {
                    Text(isSTB ? "Super tiebreak" : RacketGameCopy.unitTitle(unit, index: unitIndex))
                        .font(.system(size: 17, weight: .bold))
                        .accessibilityIdentifier("racket.save.title")
                    Spacer()
                    Button("Later") { later() }.font(.system(size: 16, weight: .semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("racket.save.later")
                }
                HStack(spacing: 12) {
                    column(sides.us, $mine, id: "mine")
                    column(sides.them, $theirs, id: "theirs")
                }
                if needsTB { tiebreakRow }
                Text(RacketGameCopy.scoreSubtitle(sport: sport, fromWatch: fromWatch, cap: format.cap))
                    .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("racket.save.subtitle")
                if live.isEmpty && !touched {
                    Text(RacketScoreEntry.untouchedLine).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("racket.save.untouched")
                } else if touched, let w = RacketScoreEntry.warning(shown, format: format) {
                    Text(w).font(SnappetType.detail).foregroundStyle(SnappetColor.perfModerate)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("racket.save.warning")
                }
                RacketWideButton("Save, start break", id: "racket.save.startBreak") { save(startBreak: true) }
                HStack(spacing: 10) {
                    RacketWideButton("Save, match over", id: "racket.save.matchOver", primary: false) { save(startBreak: false) }
                    Button("Later") { later() }.font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .accessibilityIdentifier("racket.save.laterBottom")
                }
                // "That was a mistake, keep playing game 1": back to the same game, its score and rallies kept.
                Button("That was a mistake, keep playing \(RacketGameCopy.unitTitle(unit, index: unitIndex).lowercased())") {
                    onCancel(); dismiss()
                }
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("racket.save.cancel")
                RacketBox {
                    Toggle(isOn: $options.autoStart) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start next \(unit.noun) automatically").font(.system(size: 15, weight: .semibold))
                            Text(filming ? "Recording starts when the break ends" : "The next \(unit.noun) starts when the break ends")
                                .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        }
                    }
                    .tint(SnappetColor.brand)
                    .accessibilityIdentifier("racket.save.autoStart")
                    Text("Break before next \(unit.noun)").font(.system(size: 13)).foregroundStyle(SnappetColor.textSecondary)
                    HStack(spacing: 6) {
                        ForEach(RacketGameCopy.breakChips(sport), id: \.self) { sec in
                            chip(RacketClock.mmss(TimeInterval(sec)), on: !custom && options.breakSec == sec,
                                 id: "racket.save.break.\(sec)") { custom = false; options.breakSec = sec }
                        }
                        chip("Custom", on: custom, id: "racket.save.break.custom") { custom = true }
                    }
                    if custom {
                        Stepper("Break \(RacketClock.mmss(TimeInterval(options.breakSec)))",
                                value: $options.breakSec, in: 15...900, step: 15)
                            .accessibilityIdentifier("racket.save.break.customStepper")
                    }
                    if filming {
                        Toggle(isOn: $options.pauseRecordingInBreak) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Pause recording during the break").font(.system(size: 15, weight: .semibold))
                                Text("Each \(unit.noun) saves as its own clip").font(SnappetType.detail)
                                    .foregroundStyle(SnappetColor.textSecondary)
                            }
                        }
                        .tint(SnappetColor.brand)
                        .accessibilityIdentifier("racket.save.pauseRecording")
                    }
                }
                Text("Auto-start stops once the score decides the match.")
                    .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .presentationDetents([.fraction(0.62), .large])
        // Opaque, as on ProCameraStop: the camera picture must not show through the score.
        .presentationBackground(Color(white: 0.07))
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .onAppear {
            guard !configured else { return }
            configured = true
            custom = !RacketGameCopy.breakChips(sport).contains(options.breakSec)
            if !live.isEmpty {
                let r = live.provisionalResult
                mine = r.scoreFor; theirs = r.scoreAgainst
                tbMine = r.tiebreakFor ?? 7; tbTheirs = r.tiebreakAgainst ?? 5
            } else {
                (mine, theirs) = RacketScoring.initialScore(format: format, superTiebreak: isSTB)
            }
        }
    }

    private func save(startBreak: Bool) {
        var log = SetLog(durationSec: (durationSec ?? 0) > 0 ? durationSec : nil)
        switch RacketScoreEntry.outcome(tallyEmpty: live.isEmpty, touched: touched, shown: shown) {
        case .unconfirmed:
            // Nobody scored this game and the prefill wasn't touched: no score, confirm it later.
            log.scoreUnconfirmed = true
        case .score(let s):
            log.scoreFor = s.scoreFor
            log.scoreAgainst = s.scoreAgainst
            log.tiebreakFor = s.tiebreakFor
            log.tiebreakAgainst = s.tiebreakAgainst
            if s.superTiebreak { log.superTiebreak = true }
        }
        onSave(log, startBreak)
        dismiss()
    }

    /// "Later: confirm after": the game is logged from the Watch's tally ("from Watch", counted until confirmed), else
    /// "Score unconfirmed" (counts for neither side), and the break starts.
    private func later() {
        var log: SetLog
        if fromWatch && !live.isEmpty {
            log = SetLog(watchResult: live.provisionalResult, durationSec: durationSec)
        } else {
            log = SetLog(durationSec: (durationSec ?? 0) > 0 ? durationSec : nil)
            log.scoreUnconfirmed = true
        }
        onSave(log, true)
        dismiss()
    }

    private func column(_ who: String, _ value: Binding<Int>, id: String) -> some View {
        VStack(spacing: 8) {
            Text(who).font(.system(size: 14, weight: .semibold)).foregroundStyle(SnappetColor.textSecondary)
            Text("\(value.wrappedValue)").font(.system(size: 44, weight: .light)).monospacedDigit()
                .accessibilityIdentifier("racket.save.\(id)")
            HStack(spacing: 8) {
                stepButton("−", id: "\(id).minus") { touched = true; value.wrappedValue = max(0, value.wrappedValue - 1) }
                stepButton("+", id: "\(id).plus") { touched = true; value.wrappedValue = min(maxValue, value.wrappedValue + 1) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stepButton(_ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tap() } label: {
            Text(symbol).font(.system(size: 20, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SnappetColor.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("racket.save.\(id)")
    }

    private var tiebreakRow: some View {
        HStack {
            Text("Tiebreak").font(.subheadline.weight(.semibold))
            Spacer()
            Stepper("\(tbMine)", value: Binding(get: { tbMine }, set: { tbMine = $0; touched = true }), in: 0...40).fixedSize()
            Text("–").foregroundStyle(SnappetColor.textSecondary)
            Stepper("\(tbTheirs)", value: Binding(get: { tbTheirs }, set: { tbTheirs = $0; touched = true }), in: 0...40).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("racket.save.tiebreak")
    }

    private func chip(_ label: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button { action(); Haptics.tap() } label: {
            Text(label).font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? SnappetColor.brand : SnappetColor.ink)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(on ? SnappetColor.brand.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(on ? SnappetColor.brand : .clear, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Shared pieces (both recording screens)

/// StatsOff / LiveStatsOff: your tags, game / session time, points, heart rate, how rallies ended.
struct RacketStatsOffPanel: View {
    let score: String
    let tags: RacketTagSummary
    let sides: (us: String, them: String)
    let unit: RacketUnit
    let gameSec: TimeInterval
    let sessionSec: TimeInterval
    let pointsLabel: String
    let points: Int?
    let heartRate: Double?
    let afterLine: String

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    Text(score).font(.system(size: 40, weight: .light)).monospacedDigit()
                        .accessibilityIdentifier("racket.rec.score")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Your tags").font(.system(size: 13)).foregroundStyle(SnappetColor.textSecondary)
                        Text(RacketRecordStats.tagsLine(tags, sides: sides)).font(.system(size: 15, weight: .semibold))
                            .accessibilityIdentifier("racket.rec.stats.tags")
                    }
                }
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        tile(RacketClock.elapsed(gameSec), "\(unit.noun.capitalized) time", id: "racket.rec.stats.gameTime")
                        tile(RacketClock.elapsed(sessionSec), "Session time", id: "racket.rec.stats.sessionTime")
                    }
                    GridRow {
                        tile(points.map(String.init) ?? "–", pointsLabel, id: "racket.rec.stats.points")
                        tile(heartRate.map { "\(Int($0.rounded()))" } ?? "–", "Heart rate", id: "racket.rec.stats.hr")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("How rallies ended").font(.system(size: 15, weight: .semibold))
                    if tags.endings.isEmpty {
                        Text("No endings tagged yet").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    } else {
                        let top = tags.endings.map(\.count).max() ?? 1
                        ForEach(tags.endings, id: \.ending) { e in
                            HStack(spacing: 8) {
                                Text(e.ending.label).font(SnappetType.detail).frame(width: 90, alignment: .leading)
                                GeometryReader { g in
                                    Capsule().fill(SnappetColor.brand)
                                        .frame(width: max(4, g.size.width * Double(e.count) / Double(max(1, top))))
                                }
                                .frame(height: 8)
                                Text("\(e.count)").font(SnappetType.detail.monospacedDigit())
                            }
                        }
                    }
                    Text(tags.sourceLine).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                        .accessibilityIdentifier("racket.rec.stats.source")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(afterLine).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("racket.rec.stats.after")
            }
        }
        .accessibilityIdentifier("racket.rec.stats")
    }

    private func tile(_ v: String, _ k: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.system(size: 26, weight: .light)).monospacedDigit()
            Text(k).font(.system(size: 12)).foregroundStyle(SnappetColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// "Live tracking off · Turn on" on the boards. Live tracking during play isn't built (step 6), so the row keeps its
/// place and says so: "Live tracking off · Not available yet", disabled (device feedback round 2: placeholders say what
/// isn't built, never pretend).
struct RacketTrackingOffRow: View {
    var body: some View {
        HStack {
            Text("Live tracking off").font(.system(size: 14)).foregroundStyle(SnappetColor.textSecondary)
            Spacer()
            Button(RacketFeatureState.notAvailableYet.label) {}
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .disabled(true)
                .accessibilityIdentifier("racket.rec.trackingTurnOn")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("racket.rec.trackingRow")
    }
}

/// Warmup's "Live tracking · Off: rallies are found after the match" switch, off and disabled until step 6.
struct RacketTrackingSwitchRow: View {
    let line: String
    var body: some View {
        Toggle(isOn: .constant(false)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live tracking").font(.system(size: 15, weight: .semibold))
                Text(line).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                Text(RacketFeatureState.notAvailableYet.label).font(SnappetType.detail.weight(.semibold))
                    .foregroundStyle(SnappetColor.textSecondary)
            }
        }
        .disabled(true)
        .accessibilityIdentifier("racket.warmup.tracking")
    }
}

/// Dim · Camera · Stats.
struct RacketShowSwitcher: View {
    @Binding var show: RacketRecordingShow
    var body: some View {
        HStack(spacing: 8) {
            ForEach(RacketRecordingShow.allCases, id: \.self) { v in
                Button { show = v; Haptics.tap() } label: {
                    Text(v.label)
                        .font(.system(size: 14, weight: show == v ? .semibold : .medium))
                        .foregroundStyle(show == v ? SnappetColor.brand : SnappetColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(show == v ? SnappetColor.brand.opacity(0.12) : Color(white: 0.08),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(show == v ? SnappetColor.brand : SnappetColor.hairline, lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("racket.rec.show.\(v.rawValue)")
                .accessibilityAddTraits(show == v ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("racket.rec.show")
    }
}

/// A row of selectable chips (Warmup, the match form).
struct RacketChips<T: Hashable>: View {
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T
    let idPrefix: String
    var idFor: (T) -> String = { "\($0)" }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { selection = o; Haptics.tap() } label: {
                    Text(label(o)).font(.system(size: 14, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? SnappetColor.brand : SnappetColor.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .padding(.horizontal, 4)
                        .background(on ? SnappetColor.brand.opacity(0.14) : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(on ? SnappetColor.brand : .clear, lineWidth: 1.2))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(idPrefix).\(idFor(o))")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The boards' grouped box.
struct RacketBox<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct RacketWideButton: View {
    let title: String
    let id: String
    var primary = true
    let action: () -> Void

    init(_ title: String, id: String, primary: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.id = id
        self.primary = primary
        self.action = action
    }

    var body: some View {
        if primary {
            Button(action: action) { Text(title).frame(maxWidth: .infinity, minHeight: 30) }
                .buttonStyle(SnappetWidePrimaryStyle())
                .accessibilityIdentifier(id)
        } else {
            Button(action: action) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(SnappetColor.ink)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pagerOutline()
            .accessibilityIdentifier(id)
        }
    }
}

/// Stop: a red outline.
struct RacketStopButton: View {
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(SnappetColor.perfHard)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(Capsule().strokeBorder(SnappetColor.perfHard, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// The boards' stat: light numerals over a grey label, centred.
struct RacketStat: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 30, weight: .light)).monospacedDigit()
            Text(label).font(.system(size: 13)).foregroundStyle(SnappetColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct RacketOverlay<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(20)
                .background(SnappetColor.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
        }
    }
}

/// Interrupted / InterruptedStop (review5 H1; V2.5: "Your Watch tells you it stopped.", and storage full also shows the
/// "If the phone got too hot" paragraph).
struct RacketInterruptionPanel: View {
    let header: String
    let reason: RacketInterruption
    let savedUpToSec: Double
    let endLabel: String
    let allowsKeepScoring: Bool
    let onResume: () -> Void
    let onKeepScoring: () -> Void
    let onEnd: () -> Void

    var body: some View {
        Text(header).snappetLabel().accessibilityIdentifier("racket.int.header")
        Text(reason.headline).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("racket.int.reason")
        if reason.canResume {
            line("Everything up to \(RacketClock.elapsed(savedUpToSec)) is saved in Photos.")
            Text("This also happens when").font(.system(size: 13, weight: .semibold))
            line("Snappet leaves the screen or the phone locks. Full storage or overheating can’t resume.")
            RacketWideButton("Resume recording", id: "racket.int.resume", action: onResume)
            line("Your Watch tells you it stopped. Resume on the phone: it starts a new part of the same game, drill block or recording.")
                .accessibilityIdentifier("racket.int.resumeLine")
        } else {
            line("Everything up to \(RacketClock.elapsed(savedUpToSec)) is saved in Photos."
                 + (reason == .storageFull ? " Free some space to record again." : ""))
            Text("If the phone got too hot").font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("racket.int.hotTitle")
            line("iOS stops the camera to protect it. Let it cool in the shade, then start a new recording.")
            if allowsKeepScoring {
                RacketWideButton("Keep scoring without video", id: "racket.int.keepScoring", primary: false, action: onKeepScoring)
            }
        }
        if reason.canResume {
            // TtInterrupted: End is a quiet accent link under Resume.
            Button(endLabel, action: onEnd)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .accessibilityIdentifier("racket.int.end")
        } else {
            // TtInterruptedStop: End is the primary action.
            RacketWideButton(endLabel, id: "racket.int.end", action: onEnd)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Still playing? (StillPlaying board; the configured threshold everywhere, review5 M4).
struct RacketStillPlayingPanel: View {
    let minutes: Int
    let secondsLeft: TimeInterval
    let againLine: String
    let onKeep: () -> Void
    let onStop: () -> Void

    var body: some View {
        Text("Still playing?").font(.system(size: 22, weight: .semibold)).accessibilityIdentifier("racket.still.title")
        line(RacketStillPlaying.reason(minutes: minutes))
        line("Recording stops in \(RacketClock.mmss(secondsLeft)) if there’s no answer. Everything so far stays saved.")
        RacketWideButton("Keep recording", id: "racket.still.keep", action: onKeep)
        RacketStopButton(title: "Stop recording", id: "racket.still.stop", action: onStop)
        line(againLine).accessibilityIdentifier("racket.still.again")
    }

    private func line(_ s: String) -> some View {
        Text(s).font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
