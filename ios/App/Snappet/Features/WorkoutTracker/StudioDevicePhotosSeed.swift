#if DEBUG
import AVFoundation
import Foundation
import Observation
import Photos
import SwiftData
import SwiftUI
import UIKit

/// Test-only seed for the Studio's Photos round trips on a real iPhone (prompt 319).
///
/// `-uiTestSeedStudioDevicePhotos` implies the fresh in-memory store, like its siblings. On a
/// **real device only** it writes three generated 40 s videos INTO PHOTOS as new assets the test
/// owns, and seeds one completed workout that points at them, with the ramp heart rate of prompt
/// 306 (`bpm = 60 + seconds / 2`):
///
/// | Clip | Offset | Used for |
/// |---|---|---|
/// | save | 60 s | "Save to original" after a start trim; Photos' Revert (`revertTestAssets`) |
/// | sibling | 120 s | an edit that must survive the other clip's save |
/// | replace | 200 s | "Replace original" |
///
/// Safety (with prompt 320's rules for a test launch):
/// - every asset the seed makes is noted with `TestLaunchAssets.noteCreated`, so this launch may
///   change it and no other; the revert and the delete below ask `TestLaunchAssets.mayChange` too;
/// - every identifier the seed makes, and the new video a "Replace original" makes, is also written
///   to `ownedAssetsFile`, the record a later clean-up reads;
/// - the session and the assets carry a fixed date in 2001 (`sessionStart`).
///
/// Clean-up: the test taps `studioDevice.deleteTestAssets` at its end (`deleteTestAssetsNow`, same
/// launch, owned assets only, one iOS prompt, Recently Deleted). If the run ended before that, the
/// launch `-uiTestStudioDeviceCleanup` (with the seed argument) deletes the recorded assets the seed
/// provably made (`mayDeleteLeftover`: the seed's 2001 date, made in the last day, or the seed's own
/// code photo by its content), and names any other it leaves. The record is a file in the app's
/// `tmp/`, so it stays across launches and runs; `deleteTestAssetsNow` says when it still names assets
/// of an earlier run (prompt 338), and the test then runs the clean-up launch as well.
///
/// On the simulator the seed does nothing but report `unsupported`.
enum StudioDevicePhotosSeed {
    static let argument = "-uiTestSeedStudioDevicePhotos"
    static let cleanupArgument = "-uiTestStudioDeviceCleanup"

    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    static var isCleanup: Bool { isActive && ProcessInfo.processInfo.arguments.contains(cleanupArgument) }
    /// With the seed argument: seed the reel sessions (`ReelSession`) instead of the Studio session.
    static let reelsArgument = "-uiTestStudioDeviceReels"
    static var isReels: Bool { isActive && ProcessInfo.processInfo.arguments.contains(reelsArgument) }

    /// With the seed argument (prompt 336, the third guided tour): one more clip in the Studio session,
    /// `wide`, a 320×180 landscape video at +170 s (the ramp reads 145–165 bpm there, so a zone bar
    /// changes zone inside the clip). Reported as `wide=<id>` after the three clips.
    static let tourArgument = "-uiTestStudioDeviceTour"
    static var isTour: Bool { isActive && ProcessInfo.processInfo.arguments.contains(tourArgument) }
    static let wideOffsetSec: Double = 170

    /// With the seed argument (prompt 336): a PNG of a routine's QR code as one more test-owned asset,
    /// for "Choose from Photos" in a routine's Share → Scan tab. Reported as `code=<id>`. Dated now, so
    /// it is the newest picture in the picker: it does NOT carry the seed's 2001 date. The clean-up
    /// launch deletes it as a recorded asset made in the last day, and after that day as a recorded
    /// picture that reads as this seed's own code (`isTheSeedsCode`, prompt 338). If it cannot be made
    /// the seed goes on without it (the tour leaves that stop out).
    static let codePhotoArgument = "-uiTestStudioDeviceCodePhoto"
    static var wantsCodePhoto: Bool { isActive && ProcessInfo.processInfo.arguments.contains(codePhotoArgument) }
    /// The routine in that photo's code.
    static let codePhotoRoutine = SharedRoutine(
        name: "Tour Photo Routine", detail: nil,
        exercises: [RoutineExercise(exerciseId: "Bodyweight_Squat", sets: 3, reps: "12", restSeconds: 60)])

    /// With the seed argument (prompt 341, the codes-from-Photos tour): ONLY two code pictures, no videos and
    /// no session: a Kilter climb's code and a Household invite's code, each drawn as its share sheet draws it
    /// and captioned so a person can tell them apart in the photo picker. Reported as `kilter=<id>;household=<id>`.
    /// Recorded and cleaned up like the routine's code photo.
    static let codesArgument = "-uiTestStudioDeviceCodes"
    static var isCodes: Bool { isActive && ProcessInfo.processInfo.arguments.contains(codesArgument) }
    /// A climb no catalog holds (a test launch has none anyway): the scan lands on "Climb not in your catalog".
    static let codePhotoClimb = KilterClimbLink(uuid: "0341C0DE0341C0DE0341C0DE0341C0DE", angle: 40)
    /// An invite to a made-up household, far from expiring. Nobody is listening for it: the tour stops at the question.
    static let codePhotoInvite = HouseholdInvite(
        householdID: UUID(uuidString: "0341C0DE-0000-4000-8000-000000000341")!, name: "Tour House",
        token: Data(repeating: 0x41, count: 32), expires: Date(timeIntervalSince1970: 4_102_444_800))

    /// The seed's code pictures. `routine` is prompt 336's (no caption, unchanged bytes).
    enum CodeKind: String, CaseIterable {
        case routine, kilter, household
        /// What the picture's code carries: exactly what that kind's share sheet draws.
        var text: String {
            switch self {
            case .routine: SnappetWebLink.webForm(StudioDevicePhotosSeed.codePhotoRoutine.encoded)
            case .kilter: SnappetWebLink.webForm(StudioDevicePhotosSeed.codePhotoClimb.encoded)
            case .household: StudioDevicePhotosSeed.codePhotoInvite.url.absoluteString
            }
        }
        /// Written above the code, so the two pictures of prompt 341 can be told apart.
        var caption: String? {
            switch self {
            case .routine: nil
            case .kilter: "KILTER test code"
            case .household: "HOUSEHOLD test code"
            }
        }
    }

    /// Every date the seed gives an asset is inside this window (the fallback clean-up's guard).
    static let seedWindow = DateInterval(start: sessionStart, duration: 3 * 86_400)

    /// The reel sessions (prompt 309's device checks), one day apart from `sessionStart`. Ramp heart
    /// rate unless `hasHR` is false; each clip is a 40 s test video.
    struct ReelSession: Sendable {
        let name: String
        let day: Int
        let hasHR: Bool
        let completedAfter: Double
        /// Offsets of the clips; a clip at a negative offset does not exist. `bakedDouble` marks the
        /// offset of a clip whose row is "Save to original" at 2× of an 80 s recording.
        let offsets: [Double]
        let bakedDouble: Double?

        var start: Date { StudioDevicePhotosSeed.sessionStart.addingTimeInterval(Double(day) * 86_400) }
        var routineID: UUID { UUID(uuidString: "5712D0DE-319B-0DEC-A57E-12340000000\(day)")! }
    }

    /// R1: two clips at different efforts (+60 s ≈ 90–110 bpm, +200 s ≈ 160–180) and one filmed two
    /// minutes after the band stopped (the heart rate ends at 300 s; the clip is at +420).
    /// R2: no band at all. R3: one clip baked at 2× (rendition `t` ↔ capture 60 + 2t).
    static let reelSessions: [ReelSession] = [
        ReelSession(name: "Reel Efforts", day: 0, hasHR: true, completedAfter: 480, offsets: [60, 200, 420], bakedDouble: nil),
        ReelSession(name: "Reel No Band", day: 1, hasHR: false, completedAfter: 300, offsets: [30], bakedDouble: nil),
        ReelSession(name: "Reel Baked 2x", day: 2, hasHR: true, completedAfter: 300, offsets: [60], bakedDouble: 60),
    ]

    static let routineID = UUID(uuidString: "5712D0DE-319A-0DEC-A57E-1234DEA00319")!
    static let routineName = "Studio Device Check"
    static let sessionSeconds: Double = 300
    static let clipSeconds: Double = 40
    /// 2001-02-03 04:05 UTC: no one's camera roll has a workout there.
    static let sessionStart = Date(timeIntervalSince1970: 981_173_100)

    static func rampBPM(at seconds: Double) -> Double { 60 + seconds / 2 }

    enum Clip: String, CaseIterable, Sendable {
        case save, sibling, replace
        var offsetSec: Double {
            switch self {
            case .save: return 60
            case .sibling: return 120
            case .replace: return 200
            }
        }
        /// The sibling is long (240 s) so that its 4K export runs long enough to be cancelled.
        var seconds: Double { self == .sibling ? 240 : StudioDevicePhotosSeed.clipSeconds }
    }

    // MARK: Status (read by the test through `StudioDevicePhotosSeedMarker`)

    @MainActor @Observable
    final class Status {
        static let shared = Status()
        /// `waiting`, `writing`, `ready`, `cleaning`, `cleaned <n>[, left …]`, `unsupported`, or `failed: …`.
        var word = "waiting"
        /// The created identifiers, `clip=id;…`.
        var assets = ""
    }

    // MARK: The record of what the test made

    /// In the app's temporary folder, which iOS may empty at any time (low storage, a reinstall). If it
    /// is gone, nothing more is deleted than before — a clean-up deletes only what the record names —
    /// but test videos made by an interrupted run may stay in Photos (dated February 2001, and found
    /// there by that date) until someone deletes them by hand.
    static var ownedAssetsFile: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("studio-device-owned-assets.txt")
    }

    /// Every identifier recorded as created by a test, oldest first.
    static func ownedIdentifiers() -> [String] {
        guard let text = try? String(contentsOf: ownedAssetsFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private static let ownedLock = NSLock()

    static func recordOwned(_ id: String) {
        ownedLock.withLock {
            var ids = ownedIdentifiers()
            guard !ids.contains(id) else { return }
            ids.append(id)
            try? Data(ids.joined(separator: "\n").utf8).write(to: ownedAssetsFile, options: .atomic)
        }
    }

    private static func forget(_ ids: [String]) {
        ownedLock.withLock {
            let keep = ownedIdentifiers().filter { !ids.contains($0) }
            if keep.isEmpty {
                try? FileManager.default.removeItem(at: ownedAssetsFile)
            } else {
                try? Data(keep.joined(separator: "\n").utf8).write(to: ownedAssetsFile, options: .atomic)
            }
        }
    }

    /// Called by `ClipBakeService.replaceOriginal` with the new asset it made: on a seeded launch
    /// that asset is the test's too (prompt 320's `noteCreated` makes it changeable in this launch).
    static func createdByBake(_ id: String) {
        guard isActive else { return }
        recordOwned(id)
    }

    // MARK: Seed

    @MainActor
    static func seedIfRequested(into context: ModelContext) {
        // Never into the real store (prompt 320).
        guard isActive, UITestStore.isFreshStore(ProcessInfo.processInfo.arguments) else { return }
        let status = Status.shared
        #if targetEnvironment(simulator)
        status.word = "unsupported"
        #else
        Task { @MainActor in
            do {
                if isCleanup {
                    status.word = try await deleteLeftoverAssets()
                    return
                }
                status.word = "writing"
                if isCodes {
                    let kilter = try await createCodePhoto(.kilter)
                    let household = try await createCodePhoto(.household)
                    status.assets = "kilter=\(kilter);household=\(household)"
                    status.word = "ready"
                    return
                }
                if isReels {
                    let ids = try await createReelAssets()
                    status.assets = ids.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ";")
                    insertReelSessions(ids: ids, into: context)
                    status.word = "ready"
                    return
                }
                let ids = try await createAssets()
                var pairs = Clip.allCases.compactMap { c in ids[c].map { "\(c.rawValue)=\($0)" } }
                // Prompt 336: the tour's landscape clip, and (asked for separately) its code photo.
                let wide = isTour ? try await createWideAsset() : nil
                if let wide { pairs.append("wide=\(wide)") }
                if wantsCodePhoto, let code = try? await createCodePhoto() { pairs.append("code=\(code)") }
                status.assets = pairs.joined(separator: ";")
                insertSession(ids: ids, wide: wide, into: context)
                status.word = "ready"
            } catch {
                status.word = "failed: \(error.localizedDescription)"
            }
        }
        #endif
    }

    @MainActor
    private static func insertSession(ids: [Clip: String], wide: String?, into context: ModelContext) {
        let startedAt = sessionStart
        let exercises = [SessionExercise(
            exerciseId: "Bodyweight_Squat", targetSets: 1, targetReps: "12",
            targetRestSeconds: 60, targetWeightUnit: .kg,
            sets: [SetLog(actualReps: 12, actualWeight: nil, weightUnit: .kg,
                          completedAt: startedAt.addingTimeInterval(30))])]
        let session = WorkoutSession(
            routineID: routineID, routineName: routineName, startedAt: startedAt,
            completedAt: startedAt.addingTimeInterval(sessionSeconds), exercises: exercises,
            hrSeries: stride(from: 0.0, through: sessionSeconds, by: 1).map { HRPoint(t: $0, bpm: rampBPM(at: $0)) })
        context.insert(session)
        for clip in Clip.allCases {
            guard let id = ids[clip] else { continue }
            context.insert(SessionMedia(sessionID: session.id, localIdentifier: id, kind: .video,
                                        offsetSec: clip.offsetSec, durationSec: clip.seconds,
                                        addedManually: false))
        }
        if let wide {
            context.insert(SessionMedia(sessionID: session.id, localIdentifier: wide, kind: .video,
                                        offsetSec: wideOffsetSec, durationSec: clipSeconds,
                                        addedManually: false))
        }
        // The feed default the simulator seed saves (prompt 331): the Studio's tile starts as a hero card.
        StudioHRTimingSeed.insertFeedOverlayStyle(into: context)
        try? context.save()
    }

    enum SeedError: LocalizedError {
        case photosAccess(String)
        case video(String)
        var errorDescription: String? {
            switch self {
            case .photosAccess(let s): return "Photos access is \(s); grant it in the real app first"
            case .video(let s): return "the test video could not be made: \(s)"
            }
        }
    }

    /// Read-write access must already be there: the seed never asks (an answer would change the
    /// real app's permission).
    private static func requireAccess() throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited: return
        case .notDetermined: throw SeedError.photosAccess("not decided")
        default: throw SeedError.photosAccess("denied")
        }
    }

    private static func createAssets() async throws -> [Clip: String] {
        try requireAccess()
        let url = try await makeVideo()
        let long = try await makeVideo(seconds: Clip.sibling.seconds)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: long)
        }
        var ids: [Clip: String] = [:]
        for clip in Clip.allCases {
            let date = sessionStart.addingTimeInterval(clip.offsetSec)
            let url = clip == .sibling ? long : url
            let box = IDBox()
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                request?.creationDate = date
                box.id = request?.placeholderForCreatedAsset?.localIdentifier
            }
            guard let id = box.id else { throw SeedError.video("Photos made no asset") }
            TestLaunchAssets.noteCreated(id)   // this launch may change it, and no other asset (prompt 320)
            recordOwned(id)
            ids[clip] = id
        }
        return ids
    }

    private final class IDBox: @unchecked Sendable { var id: String? }

    /// The tour's landscape clip (prompt 336): the 320×180 golden source, looped to 40 s.
    private static func createWideAsset() async throws -> String {
        try requireAccess()
        let url = try await makeVideo(source: .landscape)
        defer { try? FileManager.default.removeItem(at: url) }
        let date = sessionStart.addingTimeInterval(wideOffsetSec)
        let box = IDBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            request?.creationDate = date
            box.id = request?.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw SeedError.video("Photos made no asset") }
        TestLaunchAssets.noteCreated(id)
        recordOwned(id)
        return id
    }

    /// The code photo's bytes (prompt 336): the app's own QR picture of `codePhotoRoutine` in its https
    /// form (what a share sheet shows), on a white margin, as a PNG.
    /// Prompt 341: the other kinds carry a caption in a taller top margin (the code keeps its 96 px of white).
    static func codePhotoPNG(_ kind: CodeKind = .routine) -> Data? {
        guard let qr = QRCodeImage.make(for: kind.text) else { return nil }
        let margin: CGFloat = 96
        let top: CGFloat = kind.caption == nil ? margin : margin + 120
        let size = CGSize(width: qr.size.width + 2 * margin, height: qr.size.height + top + margin)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if let caption = kind.caption {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                (caption as NSString).draw(
                    in: CGRect(x: 0, y: 36, width: size.width, height: 70),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 52), .foregroundColor: UIColor.black,
                                     .paragraphStyle: style])
            }
            qr.draw(at: CGPoint(x: margin, y: top))
        }
    }

    private static func createCodePhoto(_ kind: CodeKind = .routine) async throws -> String {
        try requireAccess()
        guard let data = codePhotoPNG(kind) else { throw SeedError.video("no code picture") }
        let box = IDBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
            request.creationDate = Date()
            box.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let id = box.id else { throw SeedError.video("Photos made no asset") }
        TestLaunchAssets.noteCreated(id)
        recordOwned(id)
        return id
    }

    /// Key of a reel clip in the status and the id map: `<day>@<offset>`, e.g. `0@200`.
    static func reelKey(_ session: ReelSession, _ offset: Double) -> String { "\(session.day)@\(Int(offset))" }

    private static func createReelAssets() async throws -> [String: String] {
        try requireAccess()
        let url = try await makeVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        var ids: [String: String] = [:]
        for session in reelSessions {
            for offset in session.offsets {
                let date = session.start.addingTimeInterval(offset)
                let box = IDBox()
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    request?.creationDate = date
                    box.id = request?.placeholderForCreatedAsset?.localIdentifier
                }
                guard let id = box.id else { throw SeedError.video("Photos made no asset") }
                TestLaunchAssets.noteCreated(id)
                recordOwned(id)
                ids[reelKey(session, offset)] = id
            }
        }
        return ids
    }

    @MainActor
    private static func insertReelSessions(ids: [String: String], into context: ModelContext) {
        for spec in reelSessions {
            let exercises = [SessionExercise(
                exerciseId: "Bodyweight_Squat", targetSets: 1, targetReps: "12",
                targetRestSeconds: 60, targetWeightUnit: .kg,
                sets: [SetLog(actualReps: 12, actualWeight: nil, weightUnit: .kg,
                              completedAt: spec.start.addingTimeInterval(30))])]
            let hr = spec.hasHR
                ? stride(from: 0.0, through: sessionSeconds, by: 1).map { HRPoint(t: $0, bpm: rampBPM(at: $0)) } : []
            let session = WorkoutSession(
                routineID: spec.routineID, routineName: spec.name, startedAt: spec.start,
                completedAt: spec.start.addingTimeInterval(spec.completedAfter), exercises: exercises, hrSeries: hr)
            context.insert(session)
            for offset in spec.offsets {
                guard let id = ids[reelKey(spec, offset)] else { continue }
                if spec.bakedDouble == offset {
                    // Written the way a "Save to original" at 2× of an 80 s recording writes it (prompt 306's clip C).
                    let row = SessionMedia(sessionID: session.id, localIdentifier: id, kind: .video,
                                           offsetSec: offset, durationSec: 2 * clipSeconds, addedManually: false)
                    let part = TimelineClip(sessionMediaID: row.id, localIdentifier: id, isPhoto: false,
                                            order: 0, trimEnd: 2 * clipSeconds, speed: 2)
                    let map = ClipBakePlan.timeMap(parts: [part], sourceDurations: [part.id: 2 * clipSeconds],
                                                   transitions: [], existing: row.bakeTimeMap)
                    let update = ClipBakePlan.revertibleMediaUpdate(
                        oldOffsetSec: row.offsetSec, oldDurationSec: row.durationSec,
                        renderedDurationSec: clipSeconds, timeMap: map, existing: row.bakeTimeMap)
                    row.offsetSec = update.offsetSec
                    row.durationSec = update.durationSec
                    row.bakeTimeMap = update.timeMap
                    row.isBaked = true
                    context.insert(row)
                } else {
                    context.insert(SessionMedia(sessionID: session.id, localIdentifier: id, kind: .video,
                                                offsetSec: offset, durationSec: clipSeconds, addedManually: false))
                }
            }
        }
        try? context.save()
    }

    /// The 540×960 overlay fixture of prompt 304 (drawn in code), looped for `seconds` (40 by
    /// default), written as one .mov. Every second shows the same pattern; the test reads time from
    /// the app, not the picture. `source`: another golden source (prompt 336: `.landscape`, 320×180).
    /// Not private: `StudioDeviceTourSeedTests` makes the landscape video on the simulator.
    static func makeVideo(seconds: Double = clipSeconds, source: StudioGoldenSource = .overlayBase) async throws -> URL {
        let directory = StudioGoldenRenderer.newFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await Task.detached(priority: .userInitiated) {
            try StudioGoldenRenderer.makeFixture([source], in: directory)
        }.value
        let unit = source.seconds
        let movie = try await StudioGoldenRenderer.looped(fixture.url(source), seconds: unit,
                                                          times: Int(seconds / unit))
        guard let session = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetHighestQuality)
        else { throw SeedError.video("no export session") }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-device-\(UUID().uuidString).mov")
        do {
            try await session.export(to: out, as: .mov)
        } catch {
            throw SeedError.video(error.localizedDescription)
        }
        return out
    }

    // MARK: Clean-up

    /// The words added to "cleaned <n>" when the record still names assets this launch did not make.
    /// Keep in step with `DeviceTourRules.earlierRunWords` (the UI test target cannot import the app).
    static let earlierRunWords = "recorded by an earlier run"

    /// Pure: the result of `deleteTestAssetsNow`. `earlier`: identifiers still in the record after it,
    /// which this launch did not make and so may not delete (an earlier run's clean-up did not finish).
    static func cleanedWord(deleted: Int, earlier: Int) -> String {
        earlier > 0 ? "cleaned \(deleted), \(earlier) \(earlierRunWords)" : "cleaned \(deleted)"
    }

    /// Pure: may the clean-up launch delete this asset? A new launch owns nothing, so the record alone
    /// is not enough: the asset must be in the record AND show that the seed made it, by one of
    /// - a creation date inside the seed's 2001 sessions (the seed set that date);
    /// - having been made in the last day (the new video of a "Replace original", the code photo);
    /// - being a picture that reads as the seed's own code (the code photo is dated "now", so after a
    ///   day only its content says whose it is; prompt 338).
    /// Anything else stays in Photos and is named in the result.
    static func mayDeleteLeftover(recorded: Bool, creationDate: Date?, readsAsTheSeedsCode: Bool,
                                  now: Date = Date()) -> Bool {
        guard recorded else { return false }
        if let creationDate {
            if seedWindow.contains(creationDate) { return true }
            if creationDate > now.addingTimeInterval(-86_400), creationDate <= now { return true }
        }
        return readsAsTheSeedsCode
    }

    /// True when these picture bytes hold exactly one code and it is one of the seed's own: `codePhotoRoutine`'s,
    /// or (prompt 341) `codePhotoClimb`'s or `codePhotoInvite`'s.
    static func isTheSeedsCode(_ data: Data) async -> Bool {
        let read = await QRImageDecoder.payloads(in: data)
        guard read.count == 1, let text = read.first else { return false }
        return SharedRoutine(decoding: text) == codePhotoRoutine
            || KilterClimbLink(decoding: text) == codePhotoClimb
            || HouseholdInvite(string: text) == codePhotoInvite
    }

    /// The end of a test, in the SAME launch that made the assets: deletes every recorded asset this
    /// launch owns (`TestLaunchAssets`), in one change (iOS asks once). Sets `Status.word`; when the
    /// record names more than that (an earlier run's leftovers) the word says so (`cleanedWord`).
    @MainActor
    static func deleteTestAssetsNow() {
        let status = Status.shared
        let ids = ownedIdentifiers().filter { TestLaunchAssets.mayChange([$0]) && TestLaunchAssets.owned.contains($0) }
        status.word = "cleaning"
        Task { @MainActor in
            do {
                let count = try await deleteAssets(ids)
                forget(ids)
                status.word = cleanedWord(deleted: count, earlier: ownedIdentifiers().count)
            } catch {
                status.word = "failed: \(error.localizedDescription)"
            }
        }
    }

    /// The Photos change itself, off the main actor: `performChanges` runs its block on Photos' own
    /// queue, and a block made in a main-actor context traps there (Swift 6's isolation check).
    nonisolated private static func deleteAssets(_ ids: [String]) async throws -> Int {
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        let count = found.count
        guard count > 0 else { return 0 }
        let box = FetchBox(found)
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(box.result) }
        return count
    }

    private struct FetchBox: @unchecked Sendable {
        let result: PHFetchResult<PHAsset>
        init(_ result: PHFetchResult<PHAsset>) { self.result = result }
    }

    /// The clean-up launch (`-uiTestStudioDeviceCleanup`), for a run that ended before
    /// `deleteTestAssetsNow` or whose delete iOS's prompt was not answered for. A new launch owns
    /// nothing, so this is stricter than the owned list: of the recorded assets it deletes only those
    /// `mayDeleteLeftover` allows. Any other recorded asset is left in Photos and named in the result.
    /// A recorded identifier with no asset (deleted by hand) is dropped from the record.
    private static func deleteLeftoverAssets() async throws -> String {
        try requireAccess()
        let ids = ownedIdentifiers()
        guard !ids.isEmpty else { return "cleaned 0" }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        found.enumerateObjects { asset, _, _ in assets.append(asset) }
        var seeded: [PHAsset] = []
        var left: [String] = []
        for asset in assets {
            var delete = mayDeleteLeftover(recorded: true, creationDate: asset.creationDate, readsAsTheSeedsCode: false)
            // Only then is a picture's content read: a recorded picture that the dates do not explain.
            if !delete, asset.mediaType == .image, let data = await imageData(of: asset) {
                let isCode = await isTheSeedsCode(data)
                delete = mayDeleteLeftover(recorded: true, creationDate: asset.creationDate, readsAsTheSeedsCode: isCode)
            }
            if delete { seeded.append(asset) } else { left.append(asset.localIdentifier) }
        }
        if !seeded.isEmpty {
            let box = AssetsBox(seeded)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(box.assets as NSArray)
            }
        }
        forget(ids.filter { !left.contains($0) })
        return left.isEmpty ? "cleaned \(seeded.count)"
            : "cleaned \(seeded.count), left \(left.joined(separator: ","))"
    }

    /// The original bytes of a recorded picture, from the phone only (nothing is downloaded).
    private static func imageData(of asset: PHAsset) async -> Data? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.version = .original
        let box = AssetsBox([asset])
        return await withCheckedContinuation { continuation in
            // Photos calls a data request's handler exactly once.
            PHImageManager.default().requestImageDataAndOrientation(for: box.assets[0], options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: Photos' "Revert to Original", for a test-owned asset

    @MainActor @Observable
    final class RevertStatus {
        static let shared = RevertStatus()
        /// `idle`, `running`, `reverted <n>`, or `failed: …`.
        var word = "idle"
    }

    /// What Photos' "Revert to Original" does (`revertAssetContentToOriginal`), for each of `ids`
    /// that this launch made (recorded, and `TestLaunchAssets.mayChange`) and that has an edited
    /// version. Any other identifier is ignored.
    @MainActor
    static func revertTestAssets(_ ids: [String]) {
        let status = RevertStatus.shared
        let recorded = Set(ownedIdentifiers())
        let targets = ids.filter { recorded.contains($0) && TestLaunchAssets.owned.contains($0) }
        status.word = "running"
        Task { @MainActor in
            do {
                let count = try await revertAssets(targets)
                status.word = "reverted \(count)"
            } catch {
                status.word = "failed: \(error.localizedDescription)"
            }
        }
    }

    /// Off the main actor, for the same reason as `deleteAssets`.
    nonisolated private static func revertAssets(_ ids: [String]) async throws -> Int {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var edited: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in
            if PHAssetResource.assetResources(for: asset).contains(where: { $0.type == .fullSizeVideo }) {
                edited.append(asset)
            }
        }
        guard !edited.isEmpty else { return 0 }
        let box = AssetsBox(edited)
        try await PHPhotoLibrary.shared().performChanges {
            for asset in box.assets { PHAssetChangeRequest(for: asset).revertAssetContentToOriginal() }
        }
        return edited.count
    }

    private struct AssetsBox: @unchecked Sendable {
        let assets: [PHAsset]
        init(_ assets: [PHAsset]) { self.assets = assets }
    }
}

/// "Delete the test videos" (`StudioDevicePhotosSeed.deleteTestAssetsNow`): a small, nearly clear
/// button, only on a seed launch, in the app's top-right corner and over the Studio.
struct StudioDevicePhotosDeleteButton: View {
    var body: some View {
        Button { StudioDevicePhotosSeed.deleteTestAssetsNow() } label: {
            Color.white.opacity(0.04).frame(width: 24, height: 24)
        }
        .accessibilityIdentifier("studioDevice.deleteTestAssets")
        .accessibilityLabel(StudioDevicePhotosSeed.Status.shared.word)
    }
}

/// The seed's status as one invisible element, `studioDevice.seed` (its label is the status word,
/// its value the identifiers), and the delete button. Shown on a launch with the seed argument only.
struct StudioDevicePhotosSeedMarker: View {
    var body: some View {
        if StudioDevicePhotosSeed.isActive {
            let status = StudioDevicePhotosSeed.Status.shared
            VStack(alignment: .trailing, spacing: 0) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityIdentifier("studioDevice.seed")
                    .accessibilityLabel(status.word)
                    .accessibilityValue(status.assets)
            }
        }
    }
}
#endif
