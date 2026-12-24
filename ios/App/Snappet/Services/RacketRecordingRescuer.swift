import AVFoundation
import Foundation
import Photos
import SwiftData
import UIKit
import os

private let racketRescueLog = Logger(subsystem: "com.snappet.app", category: "RacketRecordingRescue")

/// The edge of the launch-time rescue of racket recordings (prompt 350). A recording is one movie file in `tmp/`
/// until it stops; one the app never closed (it was killed, the battery died) or whose save to Photos failed is
/// still there at the next launch. This lists `tmp/`, asks `RacketRecordingRescuePlanner` which files those are,
/// moves each into the Photos library and puts it back on the match or drill it was recorded for (its recording
/// log, and a clip row like any saved part). Everything it decides is in the planner.
///
/// It never asks for Photos access (a launch must not open a permission prompt): without it the files stay where
/// they are, for the next launch. A file it could not save is kept for 30 days of such tries, not the sweep's 24 hours:
/// it is the only copy of a whole recording.
@MainActor
enum RacketRecordingRescuer {
    /// Waits for the app to become active; nil once it has.
    private static var activation: NSObjectProtocol?

    /// List the files now and rescue them once the app is first on screen; the leftover sweep (`TempFileSweeper`)
    /// runs after the rescue, so it can't delete a recording that is about to be saved. A launch in the background
    /// (an App Intent) does neither until the app is opened: iOS could cut a long save off. Neither runs on a test
    /// launch or in the unit-test host. Call from the app's `init`, before the app can be active.
    static func startAtLaunch(container: ModelContainer,
                              arguments: [String] = ProcessInfo.processInfo.arguments,
                              environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard RacketRecordingRescuePlanner.runsAtLaunch(
            isTestLaunch: UITestStore.isTestLaunch(arguments),
            isUnitTestHost: environment["XCTestConfigurationFilePath"] != nil) else { return }
        // Listed now, before any screen can start a recording of this launch.
        let directory = FileManager.default.temporaryDirectory
        let found = RacketRecordingRescuePlanner.candidates(list(directory), now: Date())
        activation = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard let token = RacketRecordingRescuer.activation else { return }
                RacketRecordingRescuer.activation = nil
                NotificationCenter.default.removeObserver(token)
                Task { @MainActor in
                    var unsaved: Set<String> = []
                    if !found.isEmpty {
                        unsaved = await RacketRecordingRescuer.rescue(found, in: directory, context: container.mainContext)
                        racketRescueLog.info("rescued \(found.count - unsaved.count, privacy: .public) of \(found.count, privacy: .public) unsaved racket recordings")
                    }
                    TempFileSweeper.startAtLaunch(arguments: arguments, environment: environment, unsaved: unsaved)
                }
            }
        }
    }

    /// The top level of `directory`, as the planner reads it. A short listing; no file is opened.
    nonisolated static func list(_ directory: URL) -> [RacketRecordingRescuePlanner.File] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                      includingPropertiesForKeys: Array(keys))
        else { return [] }
        return urls.compactMap { url in
            guard RacketRecordingRescuePlanner.isRecorderFile(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: keys), values.isDirectory != true else { return nil }
            return RacketRecordingRescuePlanner.File(name: url.lastPathComponent, createdAt: values.creationDate,
                                                     modifiedAt: values.contentModificationDate,
                                                     size: Int64(values.fileSize ?? 0))
        }
    }

    /// Save each file into Photos and attach it. Returns the names that could not be saved.
    static func rescue(_ files: [RacketRecordingRescuePlanner.File], in directory: URL,
                       context: ModelContext) async -> Set<String> {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            racketRescueLog.notice("\(files.count, privacy: .public) unsaved racket recordings wait: no Photos access")
            return Set(files.map(\.name))
        }
        let library = MediaLibraryService()
        var unsaved: Set<String> = []
        for file in files {
            let url = directory.appendingPathComponent(file.name)
            // Precise timing: a file that was never closed has its length in its fragments, not in its header.
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let duration = try? await asset.load(.duration)
            guard let durationSec = duration.map(CMTimeGetSeconds), durationSec.isFinite,
                  durationSec >= RacketRecordingRescuePlanner.minimumDurationSec,
                  let startedAt = RacketRecordingRescuePlanner.startedAt(file, durationSec: durationSec) else {
                racketRescueLog.notice("an unsaved racket recording does not play: kept for the next launch")
                unsaved.insert(file.name)
                continue
            }
            // Moved, not copied: it can be many gigabytes. If Photos won't take the file as it is (it was never
            // closed), a plain copy of it is written first (no re-encoding) and that is saved.
            var id = try? await library.saveVideoToPhotos(url, accessLevel: .readWrite, moveFile: true)
            if id == nil, let closed = await rewritten(url, in: directory) {
                id = try? await library.saveVideoToPhotos(closed, accessLevel: .readWrite, moveFile: true)
                if id == nil { try? FileManager.default.removeItem(at: closed) } else { try? FileManager.default.removeItem(at: url) }
            }
            guard let id else {
                racketRescueLog.error("an unsaved racket recording could not be saved to Photos: kept for the next launch")
                unsaved.insert(file.name)
                continue
            }
            attach(localIdentifier: id, startedAt: startedAt, durationSec: durationSec, context: context)
        }
        return unsaved
    }

    /// The same video and sound written again as a closed movie file (passthrough: nothing is re-encoded), next to
    /// the original. Its own name, not the recorder's: a copy left by a kill is swept, never rescued as a second
    /// recording. nil when it can't be written (no room, or nothing playable).
    private static func rewritten(_ url: URL, in directory: URL) async -> URL? {
        let out = directory.appendingPathComponent("snappet-rescue-\(UUID().uuidString).mov")
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetPassthrough)
        else { return nil }
        do {
            try await session.export(to: out, as: .mov)
            return out
        } catch {
            try? FileManager.default.removeItem(at: out)
            return nil
        }
    }

    /// Put a rescued video on the recording it belongs to: its log, and a clip row on the session (as
    /// `attachRecordedClips` does for a part saved while recording). With no recording that fits, the video is in
    /// Photos and nothing else changes.
    private static func attach(localIdentifier: String, startedAt: Date, durationSec: Double, context: ModelContext) {
        // Only sessions that had begun by then can own it; the newest first, and no further back than a recording
        // could plausibly run.
        let latest = startedAt.addingTimeInterval(RacketRecordingRescuePlanner.toleranceSec)
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.startedAt <= latest },
                                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 20
        let sessions = (try? context.fetch(descriptor)) ?? []
        let recordings = sessions.flatMap { session in
            session.exercises.compactMap { ex in
                ex.racketRecordingLog.map {
                    RacketRecordingRescuePlanner.Recording(sessionID: session.id, exerciseID: ex.id, log: $0)
                }
            }
        }
        guard let owner = RacketRecordingRescuePlanner.owner(fileStartedAt: startedAt, durationSec: durationSec,
                                                             among: recordings),
              let session = sessions.first(where: { $0.id == owner.sessionID }),
              let index = session.exercises.firstIndex(where: { $0.id == owner.exerciseID }),
              var log = session.exercises[index].racketRecordingLog,
              log.attachRescued(localIdentifier: localIdentifier, fileStartedAt: startedAt, durationSec: durationSec) == true
        else {
            racketRescueLog.notice("a rescued racket recording is in Photos; no match or drill fits it")
            return
        }
        session.exercises[index].racketRecordingLog = log
        context.insert(SessionMedia(sessionID: session.id, localIdentifier: localIdentifier, kind: .video,
                                    offsetSec: max(0, startedAt.timeIntervalSince(session.startedAt)),
                                    durationSec: durationSec, addedManually: true,
                                    assignedExerciseID: owner.exerciseID, assignedSetIndex: nil, source: .manual))
        try? context.save()
    }
}
