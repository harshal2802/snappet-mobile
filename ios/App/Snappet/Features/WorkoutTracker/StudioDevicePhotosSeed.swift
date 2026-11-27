#if DEBUG
import AVFoundation
import Foundation
import Observation
import Photos
import SwiftData
import SwiftUI

/// Test-only seed for the Studio's Photos round trips on a real iPhone (prompt 319).
///
/// `-uiTestSeedStudioDevicePhotos` implies the fresh in-memory store, like its siblings. On a
/// **real device only** it writes three generated 40 s videos INTO PHOTOS as new assets the test
/// owns, and seeds one completed workout that points at them, with the ramp heart rate of prompt
/// 306 (`bpm = 60 + seconds / 2`):
///
/// | Clip | Offset | Used for |
/// |---|---|---|
/// | save | 60 s | "Save to original" after a start trim; Photos' Revert (`revertTestAsset`) |
/// | sibling | 120 s | an edit that must survive the other clip's save |
/// | replace | 200 s | "Replace original" |
///
/// Safety: every identifier this seed creates, and the new asset a "Replace original" makes on a
/// seeded launch, is appended to `ownedAssetsFile`. Only those assets are ever modified, reverted or
/// deleted. The session and the assets carry a fixed date in 2001 (`sessionStart`), so the app's
/// own discovery of media in the session's time window finds nothing of the user's.
/// `-uiTestStudioDeviceCleanup` (with the seed argument) seeds nothing and deletes the recorded
/// assets in one change (iOS asks once; they go to Recently Deleted).
///
/// On the simulator the seed does nothing but report `unsupported`.
enum StudioDevicePhotosSeed {
    static let argument = "-uiTestSeedStudioDevicePhotos"
    static let cleanupArgument = "-uiTestStudioDeviceCleanup"

    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    static var isCleanup: Bool { isActive && ProcessInfo.processInfo.arguments.contains(cleanupArgument) }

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
    }

    // MARK: Status (read by the test through `StudioDevicePhotosSeedMarker`)

    @MainActor @Observable
    final class Status {
        static let shared = Status()
        /// `waiting`, `writing`, `ready`, `cleaned <n>`, `unsupported`, or `failed: …`.
        var word = "waiting"
        /// The created identifiers, `clip=id;…`.
        var assets = ""
    }

    // MARK: Owned assets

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

    /// Called by `ClipBakeService.replaceOriginal` with the new asset it made: on a seeded launch
    /// that asset is the test's too.
    static func createdByBake(_ id: String) {
        guard isActive else { return }
        recordOwned(id)
    }

    // MARK: Seed

    @MainActor
    static func seedIfRequested(into context: ModelContext) {
        guard isActive else { return }
        let status = Status.shared
        #if targetEnvironment(simulator)
        status.word = "unsupported"
        #else
        Task { @MainActor in
            do {
                if isCleanup {
                    let n = try await deleteOwnedAssets()
                    status.word = "cleaned \(n)"
                    return
                }
                status.word = "writing"
                let ids = try await createAssets()
                status.assets = Clip.allCases.compactMap { c in ids[c].map { "\(c.rawValue)=\($0)" } }
                    .joined(separator: ";")
                insertSession(ids: ids, into: context)
                status.word = "ready"
            } catch {
                status.word = "failed: \(error.localizedDescription)"
            }
        }
        #endif
    }

    @MainActor
    private static func insertSession(ids: [Clip: String], into context: ModelContext) {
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
                                        offsetSec: clip.offsetSec, durationSec: clipSeconds,
                                        addedManually: false))
        }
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
        defer { try? FileManager.default.removeItem(at: url) }
        var ids: [Clip: String] = [:]
        for clip in Clip.allCases {
            let date = sessionStart.addingTimeInterval(clip.offsetSec)
            let box = IDBox()
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                request?.creationDate = date
                box.id = request?.placeholderForCreatedAsset?.localIdentifier
            }
            guard let id = box.id else { throw SeedError.video("Photos made no asset") }
            recordOwned(id)
            ids[clip] = id
        }
        return ids
    }

    private final class IDBox: @unchecked Sendable { var id: String? }

    /// The 540×960 overlay fixture of prompt 304 (drawn in code), played 40 times, written as one
    /// .mov. Every second shows the same pattern; the test reads time from the app, not the picture.
    private static func makeVideo() async throws -> URL {
        let directory = StudioGoldenRenderer.newFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await Task.detached(priority: .userInitiated) {
            try StudioGoldenRenderer.makeFixture([.overlayBase], in: directory)
        }.value
        let unit = StudioGoldenSource.overlayBase.seconds
        let movie = try await StudioGoldenRenderer.looped(fixture.url(.overlayBase), seconds: unit,
                                                          times: Int(clipSeconds / unit))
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

    /// Deletes every recorded asset that still exists, in one change. Returns how many.
    private static func deleteOwnedAssets() async throws -> Int {
        try requireAccess()
        let ids = ownedIdentifiers()
        guard !ids.isEmpty else { return 0 }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        let count = found.count
        if count > 0 {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(found)
            }
        }
        try? FileManager.default.removeItem(at: ownedAssetsFile)
        return count
    }

    // MARK: Photos' "Revert to Original", for a test-owned asset

    @MainActor @Observable
    final class RevertStatus {
        static let shared = RevertStatus()
        /// `idle`, `running`, `reverted <n>`, or `failed: …`.
        var word = "idle"
    }

    /// What Photos' "Revert to Original" does (`revertAssetContentToOriginal`), for each of `ids`
    /// that the test owns and that has an edited version. Any other identifier is ignored.
    @MainActor
    static func revertTestAssets(_ ids: [String]) {
        let status = RevertStatus.shared
        let owned = Set(ownedIdentifiers())
        let targets = ids.filter { owned.contains($0) }
        status.word = "running"
        Task { @MainActor in
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: targets, options: nil)
            var edited: [PHAsset] = []
            assets.enumerateObjects { asset, _, _ in
                if PHAssetResource.assetResources(for: asset).contains(where: { $0.type == .fullSizeVideo }) {
                    edited.append(asset)
                }
            }
            guard !edited.isEmpty else { status.word = "reverted 0"; return }
            let box = AssetsBox(edited)
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for asset in box.assets { PHAssetChangeRequest(for: asset).revertAssetContentToOriginal() }
                }
                status.word = "reverted \(edited.count)"
            } catch {
                status.word = "failed: \(error.localizedDescription)"
            }
        }
    }

    private struct AssetsBox: @unchecked Sendable {
        let assets: [PHAsset]
        init(_ assets: [PHAsset]) { self.assets = assets }
    }
}

/// The seed's status as one invisible element, `studioDevice.seed` (its label is the status word,
/// its value the identifiers). Shown on a launch with the seed argument only.
struct StudioDevicePhotosSeedMarker: View {
    var body: some View {
        if StudioDevicePhotosSeed.isActive {
            let status = StudioDevicePhotosSeed.Status.shared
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
#endif
