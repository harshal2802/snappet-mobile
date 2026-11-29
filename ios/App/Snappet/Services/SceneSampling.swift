import Foundation

/// Which frames the scene scorer reads, how long it may take, and how a score is looked up (prompt 323).
/// PURE — no Vision, AVFoundation or Photos — so the plan, the cache key and the lookup are unit-tested
/// off-device. `SceneScorer` (the platform edge) only decodes and scores the frames this plan names.
///
/// Why: the scorer used to read one frame per second of every clip, three Vision requests each, with a
/// fresh image generator per frame. With feedback tuning on (a person's own log), a reel of a few
/// clips waited minutes on "Building your reel…". A clip's scene changes slowly next to that, so a few
/// frames spread over each clip rank it about as well (measured in the prompt).
enum SceneSampling {

    struct Clip: Equatable, Sendable {
        let id: String
        let duration: Double
    }

    struct Budget: Equatable, Sendable {
        /// Most frames read from one clip, however long it is.
        var perClip: Int
        /// Most frames read for one reel, over all its clips. Each clip gets at least one.
        var total: Int
        /// Frames are never closer than this: a clip of `d` seconds is read at most `floor(d / minSpacing) + 1`
        /// times (a 3 s clip at most 4).
        var minSpacing: Double
        /// Wall-clock seconds after which the reel uses what was read by then.
        var seconds: Double
        /// Limit for loading ONE clip's video from Photos.
        var loadSeconds: Double = 1
        /// Limit for decoding ONE frame. A clip that runs over either limit is skipped for that reel
        /// (a strike); after `strikesToGiveUp` it is unavailable until relaunch or an edit of the asset.
        var frameSeconds: Double = 1
        var strikesToGiveUp: Int = 2
        /// Clips read at the same time.
        var width: Int = 3

        static let standard = Budget(perClip: 6, total: 36, minSpacing: 1, seconds: 3)
        /// The standard plan with generous limits (tests that compare picks, on a busy machine). Never
        /// infinite: a request that never returns must fail a test, not hang it (CI, 2026-11-29).
        static let generous = Budget(perClip: 6, total: 36, minSpacing: 1, seconds: 120,
                                     loadSeconds: 20, frameSeconds: 20)
        /// The old behavior (one frame a second) — the reference the tests compare against. Generous,
        /// finite limits for the same reason.
        static let everySecond = Budget(perClip: .max, total: .max, minSpacing: 1, seconds: 300,
                                        loadSeconds: 20, frameSeconds: 20)
    }

    /// Milliseconds for a sleep of `seconds`, clamped to 0…1 day (a huge finite value must not trap).
    static func sleepMilliseconds(_ seconds: Double) -> Int {
        guard seconds.isFinite else { return 86_400_000 }
        return Int(min(max(0, seconds), 86_400) * 1000)
    }

    /// Frames per clip: `min(perClip, clips' room at minSpacing)`, then shrunk evenly (longest clips
    /// first) until the reel fits `total` — never below one frame a clip.
    static func frameCounts(_ clips: [Clip], budget: Budget) -> [Int] {
        var counts = clips.map { clip -> Int in
            guard clip.duration > 0 else { return 1 }
            let room = Int((clip.duration / max(budget.minSpacing, 0.001)).rounded(.down)) + 1
            return max(1, min(budget.perClip, room))
        }
        var sum = counts.reduce(0) { $0 &+ $1 }
        while sum > max(budget.total, clips.count) {
            // Take one frame from the clip with the most frames (ties: the longer, then the later one).
            guard let i = counts.indices.filter({ counts[$0] > 1 })
                .max(by: { (counts[$0], clips[$0].duration, $0) < (counts[$1], clips[$1].duration, $1) })
            else { break }
            counts[i] -= 1
            sum -= 1
        }
        return counts
    }

    /// `count` media times spread over `duration`: the centres of `count` equal parts, so a clip read once
    /// is read in its middle. The `.everySecond` budget keeps the old grid (0, 1, 2 … duration).
    static func times(duration: Double, count: Int, budget: Budget) -> [Double] {
        guard count > 0, duration > 0 else { return [0] }
        if budget.perClip == .max {
            return stride(from: 0.0, through: duration, by: budget.minSpacing).map { $0 }
        }
        let part = duration / Double(count)
        return (0 ..< count).map { (Double($0) + 0.5) * part }
    }

    /// The order frames are read in: every clip's middle-most frame first (so if time runs out each clip
    /// still has a score), then the rest clip by clip (one image generator per clip).
    static func readingOrder(_ plan: [[Double]]) -> [(clip: Int, time: Double)] {
        var first: [(clip: Int, time: Double)] = []
        var rest: [(clip: Int, time: Double)] = []
        for (clip, times) in plan.enumerated() {
            guard !times.isEmpty else { continue }
            let mid = times.indices.min { abs($0 - (times.count - 1) / 2) < abs($1 - (times.count - 1) / 2) } ?? 0
            first.append((clip, times[mid]))
            rest += times.indices.filter { $0 != mid }.map { (clip, times[$0]) }
        }
        return first + rest
    }

    /// `readingOrder` as two passes of per-clip work: pass one is every clip's middle frame, pass two the
    /// rest of each clip. Each pass's clips are read `Budget.width` at a time, so one slow clip does not
    /// hold the others.
    static func passes(_ plan: [[Double]]) -> [[(clip: Int, times: [Double])]] {
        let order = readingOrder(plan)
        let firstCount = plan.filter { !$0.isEmpty }.count
        func grouped(_ items: ArraySlice<(clip: Int, time: Double)>) -> [(clip: Int, times: [Double])] {
            var out: [(clip: Int, times: [Double])] = []
            for item in items {
                if let i = out.firstIndex(where: { $0.clip == item.clip }) { out[i].times.append(item.time) }
                else { out.append((item.clip, [item.time])) }
            }
            return out
        }
        return [grouped(order.prefix(firstCount)), grouped(order.dropFirst(firstCount))].filter { !$0.isEmpty }
    }

    /// One clip's version for the cache key: a Photos asset's id plus its modification date, so an edit
    /// (a trim saved to the original, a filter) scores again; any other asset id + its own version string.
    static func cacheKey(id: String, modified: Date?) -> String {
        "\(id)|\(modified.map { String(format: "%.3f", $0.timeIntervalSince1970) } ?? "-")"
    }

    /// A frame time as the cache stores it (milliseconds), so 12.5 and 12.5000001 are one entry.
    static func timeKey(_ t: Double) -> Int { Int((t * 1000).rounded()) }

    /// Look up the scene score of a workout offset: the nearest frame read from the SAME clip. A clip
    /// with no frame read (time ran out, the video isn't on the phone) gets the mean of all scores — it
    /// is neither helped nor hurt. An offset in no clip takes the nearest frame of any clip. Scores are
    /// kept per clip, so clips that share offsets keep their own; when clips overlap, the first listed
    /// that contains the offset answers (the engine asks by offset only).
    struct Lookup: Sendable {
        struct Clip: Sendable {
            let range: ClosedRange<Double>
            let frames: [(offset: Double, score: Double)]
        }
        private struct Span: Sendable { let range: ClosedRange<Double>; let offsets: [Double]; let scores: [Double] }
        private let spans: [Span]
        private let allOffsets: [Double]
        private let allScores: [Double]
        private let mean: Double

        init(clips: [Clip]) {
            spans = clips.map { clip in
                let sorted = clip.frames.sorted { $0.offset < $1.offset }
                return Span(range: clip.range, offsets: sorted.map(\.offset), scores: sorted.map(\.score))
            }
            let all = clips.flatMap(\.frames).sorted { $0.offset < $1.offset }
            allOffsets = all.map(\.offset)
            allScores = all.map(\.score)
            mean = all.isEmpty ? 0 : allScores.reduce(0, +) / Double(all.count)
        }

        func score(at offset: Double) -> Double {
            if let span = spans.first(where: { $0.range.contains(offset) }) {
                guard !span.offsets.isEmpty else { return mean }
                return span.scores[Self.nearest(offset, in: span.offsets)]
            }
            guard !allOffsets.isEmpty else { return 0 }
            return allScores[Self.nearest(offset, in: allOffsets)]
        }

        /// Index of the value nearest `x` in ascending `sorted` (binary search; ties go to the earlier).
        static func nearest(_ x: Double, in sorted: [Double]) -> Int {
            var lo = 0, hi = sorted.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if sorted[mid] < x { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0, abs(sorted[lo - 1] - x) <= abs(sorted[lo] - x) { return lo - 1 }
            return lo
        }
    }
}
