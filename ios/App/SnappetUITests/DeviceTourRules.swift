import Foundation

/// The decisions of the device tests and guided tours that need no phone (prompt 338): which system
/// alert may be answered, which stops a resumed tour leaves out, what a scanner stop found, and what a
/// clean-up's result says. Foundation only. `project.yml` compiles this file into `SnappetTests` too,
/// where `DeviceTourRulesTests` runs it on the simulator.
enum DeviceTourRules {

    // MARK: The system alert a device test may answer

    /// True when a system alert with this title is Snappet's own Photos prompt, the only kind a device
    /// test answers (prompt 319). Two forms:
    ///
    /// - the title names Snappet and speaks of videos, photos or the library ("Allow “Snappet” to
    ///   delete 4 videos?", "…to modify this video?", "“Snappet” Would Like to Access Your Photo Library");
    /// - the delete prompt for videos and photos together, which names neither: exactly
    ///   "Allow “Snappet” to delete <n> items?" (or "this item"). First seen on 2026-12-13 with four
    ///   test videos and the code photo; the test refused it and its assets stayed in Photos.
    ///
    /// Anything else (another app's alert, Snappet's camera, notification or network prompts) is not.
    static func isSnappetsPhotosPrompt(_ title: String) -> Bool {
        let lowered = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard lowered.contains("snappet") else { return false }
        if lowered.contains("video") || lowered.contains("photo") || lowered.contains("librar") { return true }
        // The app's name between any one quote character on each side (iOS draws curly quotes).
        return lowered.range(of: #"^allow .snappet. to delete (this item|[0-9]+ items)\?$"#,
                             options: .regularExpression) != nil
    }

    // MARK: A resumed tour (`TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>`)

    /// The stop a tour starts at: the value of `SNAPPET_EYE_TOUR_FROM`, or 1 when it is missing, not a
    /// number, or below 1.
    static func firstStop(_ value: String?) -> Int {
        guard let value, let stop = Int(value.trimmingCharacters(in: .whitespaces)), stop >= 1 else { return 1 }
        return stop
    }

    /// True when the person answered `stop` in an earlier run (the tour resumes at `from`). Its hold
    /// passes at once; and a stop whose later steps need what the person did at it (a scan, a picked
    /// photo) is left out whole, because a new launch has no such scan.
    static func isAnswered(stop: Int, from: Int) -> Bool { stop < from }

    /// True when every stop of a tour's part was answered before: the part is skipped before its launch.
    static func isAnswered(part stops: ClosedRange<Int>, from: Int) -> Bool { stops.upperBound < from }

    // MARK: A scanner stop

    enum ScannerArrival: Equatable {
        /// Neither the scanner nor its landing is on screen yet.
        case waiting
        /// The scanner is up: the person can be asked to point the phone at the code.
        case scanner
        /// The landing (import preview, import confirm, alert) is up: a code was already in front of the
        /// camera and was read before the test saw the scanner.
        case readAtOnce
    }

    /// What a scanner stop found after opening the scanner. The landing wins: a scanner that is still
    /// closing while its landing shows has done its work.
    static func arrival(scannerUp: Bool, landingUp: Bool) -> ScannerArrival {
        if landingUp { return .readAtOnce }
        return scannerUp ? .scanner : .waiting
    }

    // MARK: The clean-up's result (`StudioDevicePhotosSeed.Status.word`)

    /// The words the app adds to "cleaned <n>" when its record still names assets of an earlier run.
    /// Keep in step with `StudioDevicePhotosSeed.earlierRunWords` (`DeviceTourRulesTests` checks it).
    static let earlierRunWords = "recorded by an earlier run"

    /// True when the clean-up in the test's own launch says that assets of an earlier run are still
    /// recorded: the test then runs the clean-up launch too.
    static func namesAnEarlierRun(_ word: String) -> Bool {
        word.hasPrefix("cleaned") && word.contains(earlierRunWords)
    }

    /// How many assets a clean-up deleted, from "cleaned <n>…"; `nil` when it did not finish.
    static func cleanedCount(_ word: String) -> Int? {
        guard word.hasPrefix("cleaned ") else { return nil }
        return Int(word.dropFirst("cleaned ".count).prefix { $0.isNumber })
    }
}
