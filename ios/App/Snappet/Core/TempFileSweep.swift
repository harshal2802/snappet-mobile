import Foundation

/// Which of the app's own leftover temporary files to delete (prompt 332). Pure: no `FileManager` here.
///
/// The app writes working videos into `tmp/` (a camera recording before it is saved to Photos, an original read
/// out of Photos for a Drive copy, an export for a share sheet). Each writer deletes its file when it is done
/// with it, but a file is left behind when the app is closed or killed in between, and a file handed to a share
/// sheet has no safe moment to delete it. iOS does not empty `tmp/` on any schedule, so on the user's phone
/// these added up to 6–8 GB. `TempFileSweeper` (the edge) lists `tmp/` once at launch and deletes what this
/// planner returns.
///
/// The rule is narrow on purpose: a name is deleted only when it is EXACTLY one of the shapes below
/// (`<prefix><UUID>.<extension>`), and only when it is older than `minimumAge`. Anything else in `tmp/` is not
/// the planner's to judge and is kept: test scratch (`uitest-*`), the Studio render check, `reel-debug`,
/// Kilter catalog downloads, and the system's own folders.
enum TempFileSweepPlanner {
    /// One entry of `tmp/` (top level only), as the edge read it.
    struct Entry: Equatable, Sendable {
        var name: String
        var isDirectory: Bool
        /// nil when it could not be read: the entry is kept.
        var modifiedAt: Date?
        var size: Int64 = 0
    }

    struct Plan: Equatable, Sendable {
        /// Names to delete, in the order they were listed.
        var names: [String] = []
        /// The listed sizes of those names (the edge lists a folder as 0: its contents are not measured).
        var bytes: Int64 = 0
    }

    /// A leftover is deleted only when it was last written more than this long ago: 24 hours.
    /// The sweep runs at launch, when nothing from an earlier run is still being written; the age keeps it
    /// away from a file this launch has just made, and from one another app may still be reading after a share.
    static let minimumAge: TimeInterval = 24 * 60 * 60

    /// A recording the launch rescue found but could not save (prompt 350) is the only copy of a whole match, so it
    /// gets this long instead: 30 days of launches that each try again.
    static let unsavedRecordingAge: TimeInterval = 30 * 24 * 60 * 60

    /// A temp file shape the app writes: `<prefix><UUID>.<one of extensions>`.
    struct FilePattern: Equatable, Sendable {
        var prefix: String
        /// Lowercased. Empty = any short extension (the Drive copy keeps the original's extension).
        var extensions: Set<String>
    }

    /// Every file shape the sweep may delete, with its writer.
    static let filePatterns: [FilePattern] = [
        FilePattern(prefix: "snappet-", extensions: ["mov"]),          // CameraController: an in-app recording
        FilePattern(prefix: "snappet-racket-", extensions: ["mov"]),   // RacketRecorder: one part of a recording
        FilePattern(prefix: "snappet-rescue-", extensions: ["mov"]),   // RacketRecordingRescuer: a rewritten copy
        FilePattern(prefix: "snappet-studio-", extensions: ["mp4"]),   // StudioComposer: an export or a bake render
        FilePattern(prefix: "snappet-clip-", extensions: ["mp4", "mov"]),   // ClipShareService: a clip for sharing
        FilePattern(prefix: "snappet-photo-", extensions: ["mp4"]),    // PhotoClipRenderer: a photo as a reel clip
        FilePattern(prefix: "racket-", extensions: ["mp4"]),           // RacketVideoLibrary: a copy for sharing
        FilePattern(prefix: "vault-", extensions: []),                 // MediaVaultService: an original for Drive
        FilePattern(prefix: "gpick-", extensions: []),                 // MediaVaultService: a Google Photos pick
    ]

    /// Folder shapes the sweep may delete: `<prefix><UUID>`, no extension.
    static let directoryPrefixes: [String] = [
        "racket-frames-",   // RacketVideoLibrary.frames: stills for an app that takes no video
    ]

    /// True when `name` is exactly one of the app's own temp shapes. A file shape never matches a folder,
    /// and a folder shape never matches a file.
    static func isOwnTempName(_ name: String, isDirectory: Bool) -> Bool {
        if isDirectory {
            return directoryPrefixes.contains { isUUID(name, after: $0) }
        }
        guard let dot = name.lastIndex(of: ".") else { return false }
        let stem = String(name[..<dot])
        let ext = name[name.index(after: dot)...].lowercased()
        guard !ext.isEmpty, ext.count <= 5, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return false }
        return filePatterns.contains { pattern in
            (pattern.extensions.isEmpty || pattern.extensions.contains(ext)) && isUUID(stem, after: pattern.prefix)
        }
    }

    /// `text` is `prefix` followed by a UUID in its 36-character form and nothing else.
    private static func isUUID(_ text: String, after prefix: String) -> Bool {
        guard text.hasPrefix(prefix) else { return false }
        let rest = text.dropFirst(prefix.count)
        return rest.count == 36 && UUID(uuidString: String(rest)) != nil
    }

    /// The entries to delete: the app's own temp shapes, last written MORE than `minimumAge` before `now`
    /// (`unsavedRecordingAge` for the names in `unsaved`). An entry with no date, or a date after `now`, is kept.
    static func plan(_ entries: [Entry], now: Date, minimumAge: TimeInterval = minimumAge,
                     unsaved: Set<String> = []) -> Plan {
        var plan = Plan()
        for entry in entries {
            let age = unsaved.contains(entry.name) ? max(minimumAge, unsavedRecordingAge) : minimumAge
            guard let modifiedAt = entry.modifiedAt, now.timeIntervalSince(modifiedAt) > age,
                  isOwnTempName(entry.name, isDirectory: entry.isDirectory) else { continue }
            plan.names.append(entry.name)
            plan.bytes += max(0, entry.size)
        }
        return plan
    }

    /// Whether this launch sweeps at all. Not on a test launch (a UI test reads its own files in `tmp/`) and
    /// not in the unit-test host (tests render into `tmp/` while they run).
    static func runsAtLaunch(isTestLaunch: Bool, isUnitTestHost: Bool) -> Bool {
        !isTestLaunch && !isUnitTestHost
    }
}
