import Foundation

// MARK: - Rescuing a recording the app never closed (prompt 350) — pure
//
// A racket recording is one movie file in `tmp/` (`snappet-racket-<UUID>.mov`) until it stops, and only then moves
// into the Photos library. If the app is killed or the battery dies first, the file stays in `tmp/`. It is written
// in 10-second fragments, so it still plays up to the last one. At the next launch `Services/RacketRecordingRescuer`
// saves such a file into Photos and puts it back on the match or drill it was recorded for. This file holds the
// decisions: which files to rescue, and which recording (and which of its runs) a file belongs to. No AVFoundation /
// Photos / SwiftData here; it runs in `SnappetTests` with no device (`RacketRecordingRescueTests`).

enum RacketRecordingRescuePlanner {
    /// One entry of `tmp/` (top level only), as the edge read it.
    struct File: Equatable, Sendable {
        var name: String
        /// When the file was created: the camera creates it as the recording starts. nil when it could not be read.
        var createdAt: Date?
        /// nil when it could not be read: the file is left alone.
        var modifiedAt: Date?
        var size: Int64 = 0
    }

    /// `RacketRecorder.beginPart` writes `snappet-racket-<UUID>.mov`.
    static let prefix = "snappet-racket-"
    static let fileExtension = "mov"
    /// A file last written less than this long ago is left alone. Zero: the rescue lists `tmp/` once, as the app
    /// launches, when no recording of this launch exists yet, and a recording cut off a few seconds ago (a crash,
    /// then straight back into the app) must be rescued too. Only a file dated after `now` is left alone.
    static let minimumAge: TimeInterval = 0
    /// Smaller than this, there is no fragment to play (a recording that died within its first seconds).
    static let minimumBytes: Int64 = 64 * 1024
    /// Shorter than this, a rescued video isn't worth a Photos entry.
    static let minimumDurationSec: Double = 1
    /// How far a file's creation may sit from the run it was recorded for. The run is stamped when recording is
    /// asked for; the camera creates the file a moment later (under a second on a phone).
    static let toleranceSec: Double = 15

    /// True when `name` is exactly a recorder file: the prefix, a UUID, `.mov`.
    static func isRecorderFile(_ name: String) -> Bool {
        guard name.hasPrefix(prefix), name.lowercased().hasSuffix("." + fileExtension) else { return false }
        let stem = name.dropFirst(prefix.count).dropLast(fileExtension.count + 1)
        return stem.count == 36 && UUID(uuidString: String(stem)) != nil
    }

    /// The files to rescue, oldest first: recorder files with something in them, last written at least
    /// `minimumAge` before `now`. A file whose dates could not be read, or dated after `now`, is left alone.
    static func candidates(_ files: [File], now: Date, minimumAge: TimeInterval = minimumAge) -> [File] {
        files.filter { f in
            guard isRecorderFile(f.name), f.size >= minimumBytes, let modified = f.modifiedAt else { return false }
            let age = now.timeIntervalSince(modified)
            return age >= minimumAge
        }
        .sorted { ($0.createdAt ?? $0.modifiedAt ?? now) < ($1.createdAt ?? $1.modifiedAt ?? now) }
    }

    /// When the video in `file` starts: the file's creation, else its last write minus its length.
    static func startedAt(_ file: File, durationSec: Double) -> Date? {
        if let created = file.createdAt { return created }
        return file.modifiedAt.map { $0.addingTimeInterval(-max(0, durationSec)) }
    }

    /// Whether this launch looks for files to rescue: the launch sweep's rule (never a test launch, never the
    /// unit-test host).
    static func runsAtLaunch(isTestLaunch: Bool, isUnitTestHost: Bool) -> Bool {
        TempFileSweepPlanner.runsAtLaunch(isTestLaunch: isTestLaunch, isUnitTestHost: isUnitTestHost)
    }
}

extension RacketRecordingLog {
    /// A rescued file's place on this recording: the run it was recorded in, and how far the file's start is from
    /// that run's start (the closest recording wins when two could fit).
    struct RescuePlace: Equatable, Sendable {
        var runIndex: Int
        var startSec: Double
        var distanceSec: Double
    }

    /// Where a file that started at `fileStartedAt` belongs on this recording; nil when it isn't this recording's.
    ///
    /// The camera creates a run's file just after the run begins, so it belongs to the last run that had begun by
    /// then (a second's slack), else to the first that began within the tolerance after it; a closed run must not
    /// have ended before the file started. So a stop and a quick resume, seconds apart, keep their own videos.
    /// A file this recording already holds the video of (it covers the same stretch) is not placed again.
    func rescuePlace(fileStartedAt: Date, durationSec: Double? = nil,
                     toleranceSec: Double = RacketRecordingRescuePlanner.toleranceSec) -> RescuePlace? {
        let t = fileStartedAt.timeIntervalSince(startedAt)
        guard t >= -toleranceSec else { return nil }
        let start = max(0, t)
        guard !assets.contains(where: { Self.sameStretch($0, start: start, durationSec: durationSec) }) else { return nil }
        func fits(_ run: Run) -> Bool { run.endSec.map { $0 + toleranceSec >= start } ?? true }
        guard let i = runs.lastIndex(where: { $0.startSec <= start + 1 && fits($0) })
            ?? runs.firstIndex(where: { $0.startSec > start + 1 && $0.startSec <= start + toleranceSec && fits($0) })
        else { return nil }
        return RescuePlace(runIndex: i, startSec: start, distanceSec: abs(runs[i].startSec - start))
    }

    /// A saved video covers the file's stretch: they share more than half of the shorter one. With a length missing,
    /// the file's start falls inside the video, or within two seconds of its start.
    private static func sameStretch(_ asset: Asset, start: Double, durationSec: Double?) -> Bool {
        let length = asset.durationSec ?? 0, fileLength = durationSec ?? 0
        guard length > 0, fileLength > 0 else {
            return abs(asset.startSec - start) <= 2 || (start >= asset.startSec && start < asset.startSec + length)
        }
        let shared = min(asset.startSec + length, start + fileLength) - max(asset.startSec, start)
        return shared > min(length, fileLength) / 2
    }

    /// Put a rescued video on this recording: the run it was recorded in then ends where the video ends, as
    /// "Snappet left the screen" (it can be resumed as a new video, like any such stop). `false` ⇒ nothing changed.
    ///
    /// The run may still be open, or already closed by `RacketRecordingRecovery` (prompt 263), which runs when the
    /// session is next opened and, finding no saved video, closes the run where it began. Either order ends the
    /// same: here a run closed short of the video is extended to it (never into the next run), the block / rest /
    /// game range that recovery cut off with it is extended too, and so is `endedAt`.
    @discardableResult
    mutating func attachRescued(localIdentifier: String, fileStartedAt: Date, durationSec: Double?,
                                toleranceSec: Double = RacketRecordingRescuePlanner.toleranceSec) -> Bool {
        guard !assets.contains(where: { $0.localIdentifier == localIdentifier }),
              let place = rescuePlace(fileStartedAt: fileStartedAt, durationSec: durationSec,
                                      toleranceSec: toleranceSec) else { return false }
        assets.append(.init(localIdentifier: localIdentifier, startSec: place.startSec, durationSec: durationSec))
        assets.sort { $0.startSec < $1.startSec }

        let i = place.runIndex
        let runStart = runs[i].startSec
        let nextStart = i + 1 < runs.count ? runs[i + 1].startSec : Double.infinity
        let wasOpen = runs[i].endSec == nil
        let oldEnd = runs[i].endSec ?? runStart
        let videoEnd = place.startSec + max(0, durationSec ?? 0)
        let newEnd = min(nextStart, max(oldEnd, videoEnd))
        let extended = newEnd > oldEnd + 1
        guard wasOpen || extended else { return true }
        runs[i].endSec = max(runStart, newEnd)
        if wasOpen || runs[i].endReasonRaw == nil { runs[i].endReasonRaw = RacketInterruption.appLeft.rawValue }
        // An open run leaves its open ranges and `endedAt` to the recovery, which closes them at the new end.
        guard !wasOpen else { return true }
        for kind in RacketRecordingRecovery.rangeKinds {
            // The last range of this kind in the run, if recovery closed it at the old end (or where it began).
            guard let k = marks.indices.last(where: { marks[$0].kind == kind && marks[$0].startSec >= runStart - 0.5
                                                      && marks[$0].startSec <= newEnd }),
                  let end = marks[k].endSec, end <= max(marks[k].startSec, oldEnd) + 0.001 else { continue }
            marks[k].endSec = max(marks[k].startSec, newEnd)
        }
        if let ended = endedAt, ended < startedAt.addingTimeInterval(savedUpToSec) {
            endedAt = startedAt.addingTimeInterval(savedUpToSec)
        }
        return true
    }
}

extension RacketRecordingRescuePlanner {
    /// A recording a rescued file could belong to, as the edge read it from the store.
    struct Recording: Equatable, Sendable {
        var sessionID: UUID
        var exerciseID: UUID
        var log: RacketRecordingLog
    }

    /// The recording a file that started at `fileStartedAt` belongs to: the one whose run starts closest to it.
    /// nil ⇒ none fits (the video is still saved to Photos; it just isn't attached to a match).
    static func owner(fileStartedAt: Date, durationSec: Double? = nil, among recordings: [Recording]) -> Recording? {
        recordings
            .compactMap { r in r.log.rescuePlace(fileStartedAt: fileStartedAt, durationSec: durationSec).map { (r, $0.distanceSec) } }
            .min { $0.1 < $1.1 }?
            .0
    }
}
