import Foundation
import os

private let tempSweepLog = Logger(subsystem: "com.snappet.app", category: "TempFileSweep")

/// The edge of the launch-time temp sweep (prompt 332): lists `tmp/`, asks `TempFileSweepPlanner` which
/// entries are the app's own old leftovers, and deletes those. Everything it decides is in the planner.
enum TempFileSweeper {
    /// Start the sweep for this launch, off the main thread, and return at once. Does nothing on a test
    /// launch or in the unit-test host (`TempFileSweepPlanner.runsAtLaunch`). `unsaved`: recordings the rescue could
    /// not save (prompt 350), kept much longer.
    static func startAtLaunch(arguments: [String] = ProcessInfo.processInfo.arguments,
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              unsaved: Set<String> = []) {
        guard TempFileSweepPlanner.runsAtLaunch(
            isTestLaunch: UITestStore.isTestLaunch(arguments),
            isUnitTestHost: environment["XCTestConfigurationFilePath"] != nil) else { return }
        DispatchQueue.global(qos: .utility).async {
            let result = sweep(unsaved: unsaved)
            guard result.removed > 0 else { return }
            tempSweepLog.info("removed \(result.removed, privacy: .public) leftover temp items, \(result.bytes, privacy: .public) bytes")
        }
    }

    /// List the top level of `directory`, delete what the planner returns, and report what went.
    /// Blocking: call it off the main thread.
    @discardableResult
    static func sweep(directory: URL = FileManager.default.temporaryDirectory, now: Date = Date(),
                      minimumAge: TimeInterval = TempFileSweepPlanner.minimumAge,
                      unsaved: Set<String> = []) -> (removed: Int, bytes: Int64) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        else { return (0, 0) }
        let entries = urls.map { url -> TempFileSweepPlanner.Entry in
            let values = try? url.resourceValues(forKeys: keys)
            let isDirectory = values?.isDirectory ?? false
            return TempFileSweepPlanner.Entry(name: url.lastPathComponent, isDirectory: isDirectory,
                                              modifiedAt: values?.contentModificationDate,
                                              size: isDirectory ? 0 : Int64(values?.fileSize ?? 0))
        }
        let sizes = Dictionary(entries.map { ($0.name, $0.size) }, uniquingKeysWith: { first, _ in first })
        var removed = 0
        var bytes: Int64 = 0
        for name in TempFileSweepPlanner.plan(entries, now: now, minimumAge: minimumAge, unsaved: unsaved).names {
            guard (try? fm.removeItem(at: directory.appendingPathComponent(name))) != nil else { continue }
            removed += 1
            bytes += sizes[name] ?? 0
        }
        return (removed, bytes)
    }
}
