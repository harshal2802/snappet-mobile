import XCTest
@testable import Snappet

/// Prompt 323: the pure plan behind the scene scorer — how many frames, which ones, in what order, the
/// cache key, and the score lookup. No Vision, no video.
final class SceneSamplingTests: XCTestCase {
    private let standard = SceneSampling.Budget.standard

    // MARK: Frame counts

    func testAShortClipIsReadAtMostOncePerSecond() {
        XCTAssertEqual(SceneSampling.frameCounts([.init(id: "a", duration: 2.5)], budget: standard), [3])
        XCTAssertEqual(SceneSampling.frameCounts([.init(id: "a", duration: 0.5)], budget: standard), [1])
    }

    func testALongClipIsCappedPerClip() {
        // A 10-minute clip used to be 601 frames × 3 Vision requests.
        XCTAssertEqual(SceneSampling.frameCounts([.init(id: "a", duration: 600)], budget: standard), [standard.perClip])
    }

    func testFiveShortClipsFitTheBudget() {
        let clips = (0 ..< 5).map { SceneSampling.Clip(id: "\($0)", duration: 40) }
        XCTAssertEqual(SceneSampling.frameCounts(clips, budget: standard), Array(repeating: 6, count: 5))
    }

    func testManyClipsShareTheTotalAndEachKeepsOne() {
        let clips = (0 ..< 20).map { SceneSampling.Clip(id: "\($0)", duration: 40) }
        let counts = SceneSampling.frameCounts(clips, budget: standard)
        XCTAssertEqual(counts.reduce(0, +), standard.total)
        XCTAssertTrue(counts.allSatisfy { $0 >= 1 })
        XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 1, "shared evenly")

        let crowd = (0 ..< 100).map { SceneSampling.Clip(id: "\($0)", duration: 40) }
        XCTAssertEqual(SceneSampling.frameCounts(crowd, budget: standard), Array(repeating: 1, count: 100),
                       "more clips than the total: one frame each, no clip left out")
    }

    func testShrinkingTakesFromTheLongestClipsFirst() {
        let clips = [SceneSampling.Clip(id: "short", duration: 3), .init(id: "long", duration: 300)]
        let tight = SceneSampling.Budget(perClip: 6, total: 5, minSpacing: 1, seconds: 3)
        XCTAssertEqual(SceneSampling.frameCounts(clips, budget: tight), [3, 2])
    }

    func testTheOldGridIsOneFrameASecond() {
        let clips = [SceneSampling.Clip(id: "a", duration: 40)]
        let counts = SceneSampling.frameCounts(clips, budget: .everySecond)
        XCTAssertEqual(SceneSampling.times(duration: 40, count: counts[0], budget: .everySecond),
                       stride(from: 0.0, through: 40, by: 1).map { $0 })
    }

    // MARK: Times and order

    func testTimesAreTheCentresOfEqualParts() {
        XCTAssertEqual(SceneSampling.times(duration: 40, count: 4, budget: standard), [5, 15, 25, 35])
        XCTAssertEqual(SceneSampling.times(duration: 40, count: 1, budget: standard), [20])
    }

    func testEveryClipsMiddleFrameIsReadFirst() {
        let order = SceneSampling.readingOrder([[5, 15, 25, 35], [10, 30], [7]])
        XCTAssertEqual(order.prefix(3).map(\.clip), [0, 1, 2], "one frame of every clip before any second frame")
        XCTAssertEqual(order.prefix(3).map(\.time), [15, 10, 7])
        XCTAssertEqual(order.count, 7)
        XCTAssertEqual(Set(order.map { "\($0.clip)@\($0.time)" }).count, 7, "no frame twice")
    }

    // MARK: Cache key

    func testTheCacheKeyChangesWhenTheAssetIsEdited() {
        let made = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(SceneSampling.cacheKey(id: "A/L0/001", modified: made),
                       SceneSampling.cacheKey(id: "A/L0/001", modified: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertNotEqual(SceneSampling.cacheKey(id: "A/L0/001", modified: made),
                          SceneSampling.cacheKey(id: "A/L0/001", modified: made.addingTimeInterval(1)))
        XCTAssertNotEqual(SceneSampling.cacheKey(id: "A/L0/001", modified: made),
                          SceneSampling.cacheKey(id: "B/L0/001", modified: made))
        XCTAssertEqual(SceneSampling.timeKey(12.5), SceneSampling.timeKey(12.500_000_1))
    }

    // MARK: Lookup

    private func clip(_ range: ClosedRange<Double>, _ frames: [(Double, Double)]) -> SceneSampling.Lookup.Clip {
        .init(range: range, frames: frames.map { (offset: $0.0, score: $0.1) })
    }

    func testLookupUsesTheNearestFrameOfTheSameClip() {
        // Clip A 0…40 read at 10 and 30; clip B 50…90 read at 70.
        let lookup = SceneSampling.Lookup(clips: [clip(0 ... 40, [(10, 0.2), (30, 0.8)]), clip(50 ... 90, [(70, 0.5)])])
        XCTAssertEqual(lookup.score(at: 0), 0.2)
        XCTAssertEqual(lookup.score(at: 21), 0.8)
        XCTAssertEqual(lookup.score(at: 40), 0.8, "A's end takes A's frame, not B's nearer start")
        XCTAssertEqual(lookup.score(at: 50), 0.5)
        XCTAssertEqual(lookup.score(at: 45), 0.8, "between clips: nearest of any clip")
    }

    func testAClipWithNoFrameGetsTheMean() {
        let lookup = SceneSampling.Lookup(clips: [clip(0 ... 40, [(10, 0.2), (30, 0.8)]), clip(100 ... 140, [])])
        XCTAssertEqual(lookup.score(at: 120), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SceneSampling.Lookup(clips: []).score(at: 3), 0)
    }

    /// Two clips with the same start offset (two cameras): each keeps its own scores at the same
    /// offsets; the clip listed first answers inside both ranges, only the longer one past the shorter.
    func testClipsSharingOffsetsKeepTheirOwnScores() {
        let lookup = SceneSampling.Lookup(clips: [clip(0 ... 60, [(10, 0.5), (30, 0.4), (50, 0.9)]),
                                                  clip(0 ... 40, [(10, 0.2), (30, 0.8)])])
        XCTAssertEqual(lookup.score(at: 10), 0.5)
        XCTAssertEqual(lookup.score(at: 30), 0.4)
        XCTAssertEqual(lookup.score(at: 52), 0.9)
        let reversed = SceneSampling.Lookup(clips: [clip(0 ... 40, [(10, 0.2), (30, 0.8)]),
                                                    clip(0 ... 60, [(10, 0.5), (30, 0.4), (50, 0.9)])])
        XCTAssertEqual(reversed.score(at: 30), 0.8)
        XCTAssertEqual(reversed.score(at: 52), 0.9)
    }

    func testPassesReadEveryMiddleFrameFirstThenTheRestPerClip() {
        let passes = SceneSampling.passes([[5, 15, 25, 35], [10, 30], [7]])
        XCTAssertEqual(passes.count, 2)
        XCTAssertEqual(passes[0].map(\.clip), [0, 1, 2])
        XCTAssertEqual(passes[0].map(\.times), [[15], [10], [7]])
        XCTAssertEqual(passes[1].map(\.clip), [0, 1])
        XCTAssertEqual(passes[1].map(\.times), [[5, 25, 35], [30]])
        XCTAssertEqual(SceneSampling.passes([[20]]).count, 1, "one frame per clip: one pass")
        XCTAssertTrue(SceneSampling.passes([]).isEmpty)
    }

    func testNearestIndex() {
        XCTAssertEqual(SceneSampling.Lookup.nearest(4, in: [0, 5, 10]), 1)
        XCTAssertEqual(SceneSampling.Lookup.nearest(2.5, in: [0, 5, 10]), 0)
        XCTAssertEqual(SceneSampling.Lookup.nearest(-3, in: [0, 5, 10]), 0)
        XCTAssertEqual(SceneSampling.Lookup.nearest(99, in: [0, 5, 10]), 2)
        XCTAssertEqual(SceneSampling.Lookup.nearest(7, in: [7]), 0)
    }
}
