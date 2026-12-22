import XCTest
@testable import Snappet

/// Unit tests for **drill diagrams** (prompt 360): the edit rules, short / long, the standard drills, the live play
/// order with random counts and lengths, the caption, and the store. No device, no simulator screen.
final class RacketDrillDiagramTests: XCTestCase {

    /// A small seeded generator, so a random drill plays the same way on every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func pt(_ x: Double, _ y: Double) -> RacketDiagramPoint { RacketDiagramPoint(x: x, y: y) }

    // MARK: - Editing

    func testTapsAddSpotsInsideTheTableAndRefuseADoubleTap() {
        var d = RacketDrillDiagram()
        XCTAssertTrue(d.isEmpty)
        XCTAssertTrue(d.addSpot(at: pt(1.4, -0.3)), "a tap just off the table lands on its edge")
        XCTAssertEqual(d.spots[0].point, pt(0.97, 0.02))
        XCTAssertFalse(d.addSpot(at: pt(0.96, 0.03)), "on top of the last spot: not a new shot")
        XCTAssertTrue(d.addSpot(at: pt(0.2, 0.85)))
        XCTAssertFalse(d.isEmpty)
        XCTAssertEqual(d.shotCount, 1)
        XCTAssertEqual(d.summary, "1 shot")
        d.removeLastSpot()
        XCTAssertEqual(d.spots.count, 1)
        d.removeLastSpot()
        d.removeLastSpot()
        XCTAssertTrue(d.spots.isEmpty, "undo on an empty diagram does nothing")
    }

    func testADiagramHoldsALimitedNumberOfSpotsAndFootworkPoints() {
        var d = RacketDrillDiagram()
        for i in 0..<40 { d.addSpot(at: pt(0.5, i.isMultiple(of: 2) ? 0.1 : 0.9)) }
        XCTAssertEqual(d.spots.count, RacketDrillDiagram.maxSpots)
        for i in 0..<40 { d.addFoot(at: pt(i.isMultiple(of: 2) ? 0.1 : 0.9, 1.1)) }
        XCTAssertEqual(d.footwork.count, RacketDrillDiagram.maxFootwork)
        d.removeLastFoot()
        XCTAssertEqual(d.footwork.count, RacketDrillDiagram.maxFootwork - 1)
    }

    func testCountBadgeAndStepper() {
        XCTAssertTrue(RacketDiagramCount.once.isPlain)
        XCTAssertEqual(RacketDiagramCount(max: 2, upTo: true).badge, "0 to 2")
        XCTAssertEqual(RacketDiagramCount(max: 3, upTo: false).badge, "×3")
        XCTAssertEqual(RacketDiagramCount.once.stepped(by: -1).max, 1, "never below one ball")
        XCTAssertEqual(RacketDiagramCount(max: 4, upTo: true).stepped(by: 1), RacketDiagramCount(max: 4, upTo: true))
        XCTAssertFalse(RacketDiagramSpot(point: pt(0.5, 0.8)).isBlock)
        XCTAssertTrue(RacketDiagramSpot(point: pt(0.5, 0.8), shortOrLong: true).isBlock)
    }

    // MARK: - Short and long

    func testATapNearTheNetIsShortAndNearTheEndLineIsLong() {
        XCTAssertEqual(RacketDrillDiagram.length(of: pt(0.5, 0.62)), .short)
        XCTAssertEqual(RacketDrillDiagram.length(of: pt(0.5, 0.86)), .long)
        XCTAssertEqual(RacketDrillDiagram.length(of: pt(0.5, 0.40)), .short, "the far side counts from the net too")
        XCTAssertEqual(RacketDrillDiagram.length(of: pt(0.5, 0.10)), .long)
        let shortMine = RacketDrillDiagram.point(pt(0.3, 0.9), length: .short)
        XCTAssertEqual(shortMine.x, 0.3)
        XCTAssertTrue(shortMine.onPlayerSide)
        XCTAssertEqual(RacketDrillDiagram.length(of: shortMine), .short)
        let longTheirs = RacketDrillDiagram.point(pt(0.3, 0.4), length: .long)
        XCTAssertFalse(longTheirs.onPlayerSide)
        XCTAssertEqual(RacketDrillDiagram.length(of: longTheirs), .long)
    }

    func testShortOrLongIsPickedLiveAndBothTurnUp() {
        var d = RacketDrillDiagramLibrary.backhandForehandSwitch
        d.spots[1].shortOrLong = true
        XCTAssertTrue(d.hasRandom)
        var seen: Set<RacketBallLength> = []
        var rng = Seeded(state: 7)
        for _ in 0..<40 {
            let first = d.cycle(using: &rng)[0]
            XCTAssertEqual(first.to.x, d.spots[1].point.x, "the placement stays where it was drawn")
            XCTAssertTrue(first.towardPlayer)
            seen.insert(first.length)
        }
        XCTAssertEqual(seen, [.short, .long])
    }

    // MARK: - Playing

    func testFalkenbergPlaysSixShotsInOrderWithItsFootwork() {
        let d = RacketDrillDiagramLibrary.falkenberg
        XCTAssertEqual(d.summary, "6 shots · footwork")
        XCTAssertFalse(d.hasRandom)
        var rng = Seeded(state: 1)
        let shots = d.cycle(using: &rng)
        XCTAssertEqual(shots.map(\.stroke), ["Block", "BH topspin", "Block", "FH topspin", "Block", "FH topspin"])
        XCTAssertEqual(shots.map(\.towardPlayer), [true, false, true, false, true, false])
        XCTAssertEqual(shots.map(\.foot), [0, nil, 1, nil, 2, nil])
        XCTAssertEqual(shots.map(\.spotIndex), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(shots.last?.to, shots.first?.from, "the pattern ends where it starts, so it loops")
    }

    func testAnExactCountPlaysThatManyBallsToTheSpot() {
        var d = RacketDrillDiagramLibrary.falkenberg
        d.spots[1].count = RacketDiagramCount(max: 2, upTo: false)
        var rng = Seeded(state: 1)
        let shots = d.cycle(using: &rng)
        XCTAssertEqual(shots.count, 8)
        XCTAssertEqual(shots.prefix(4).map(\.stroke), ["Block", "BH topspin", "Block", "BH topspin"],
                       "each ball to the backhand goes back the same way before the pattern moves on")
        XCTAssertEqual(shots.prefix(4).map(\.spotIndex), [1, 0, 1, 2])
    }

    func testRandomCountsStayInRangeAlternateAndUseEveryCount() {
        let d = RacketDrillDiagramLibrary.randomUpToTwo
        XCTAssertEqual(d.summary, "4 shots · random · footwork")
        var toBackhand: Set<Int> = [], toForehand: Set<Int> = []
        for seed in 0..<200 {
            var rng = Seeded(state: UInt64(seed))
            let shots = d.cycle(using: &rng)
            let bh = shots.filter { $0.spotIndex == 1 }.count, fh = shots.filter { $0.spotIndex == 3 }.count
            XCTAssertTrue((0...2).contains(bh) && (0...2).contains(fh), "seed \(seed)")
            toBackhand.insert(bh)
            toForehand.insert(fh)
            XCTAssertEqual(shots.count, (bh + fh) * 2, "every ball to the player is played back (seed \(seed))")
            for (i, shot) in shots.enumerated() {
                XCTAssertEqual(shot.towardPlayer, i.isMultiple(of: 2), "seed \(seed): in, back, in, back")
            }
        }
        XCTAssertEqual(toBackhand, [0, 1, 2])
        XCTAssertEqual(toForehand, [0, 1, 2])
    }

    func testAtLeastOneKeepsEveryRandomSpotIn() {
        let d = RacketDrillDiagramLibrary.randomUpToTwo
        for seed in 0..<50 {
            var rng = Seeded(state: UInt64(seed))
            let shots = d.cycle(using: &rng, atLeastOne: true)
            XCTAssertGreaterThanOrEqual(shots.filter { $0.spotIndex == 1 }.count, 1)
            XCTAssertGreaterThanOrEqual(shots.filter { $0.spotIndex == 3 }.count, 1)
        }
    }

    func testARunNeverStopsAndNeverPlaysAnEmptyPass() {
        var run = RacketDiagramRun(diagram: RacketDrillDiagramLibrary.randomUpToTwo)
        var rng = Seeded(state: 42)
        XCTAssertNil(run.current)
        XCTAssertNil(run.caption)
        for _ in 0..<300 { XCTAssertNotNil(run.advance(using: &rng)) }
        XCTAssertEqual(run.played, 300)
        XCTAssertFalse(run.upcoming.isEmpty, "the next shot is always ready")

        var empty = RacketDiagramRun(diagram: RacketDrillDiagram())
        XCTAssertNil(empty.advance(using: &rng), "nothing drawn: nothing to play")
    }

    func testTheCaptionIsThePlayersOwnStroke() {
        var run = RacketDiagramRun(diagram: RacketDrillDiagramLibrary.falkenberg)
        var rng = Seeded(state: 3)
        run.advance(using: &rng)
        XCTAssertEqual(run.current?.stroke, "Block")
        XCTAssertEqual(run.caption, "BH topspin", "while the ball comes in: the shot you answer with")
        run.advance(using: &rng)
        XCTAssertEqual(run.caption, "BH topspin")
        run.advance(using: &rng)
        XCTAssertEqual(run.caption, "FH topspin")
        for _ in 0..<3 { run.advance(using: &rng) }
        XCTAssertEqual(run.played, 6)
        run.advance(using: &rng)
        XCTAssertEqual(run.current?.stroke, "Block", "the seventh shot starts the pattern again")
    }

    func testFootworkPointsGoToThePlayersSpotsInOrder() {
        var d = RacketDrillDiagramLibrary.falkenberg
        XCTAssertEqual(d.footIndexBySpot, [1: 0, 3: 1, 5: 2])
        d.footwork.removeLast()
        XCTAssertEqual(d.footIndexBySpot, [1: 0, 3: 1, 5: 0], "fewer points than spots: round again")
        d.footwork = []
        XCTAssertTrue(d.footIndexBySpot.isEmpty)
    }

    // MARK: - Standard drills and the store

    func testStandardDrillsByName() {
        XCTAssertEqual(RacketDrillDiagramLibrary.preset(sport: .tableTennis, drillName: "Falkenberg footwork"),
                       RacketDrillDiagramLibrary.falkenberg)
        XCTAssertEqual(RacketDrillDiagramLibrary.preset(sport: .tableTennis, drillName: "Forehand–backhand switch"),
                       RacketDrillDiagramLibrary.backhandForehandSwitch)
        XCTAssertNil(RacketDrillDiagramLibrary.preset(sport: .tableTennis, drillName: "Short backspin serve"))
        XCTAssertNil(RacketDrillDiagramLibrary.preset(sport: .tennis, drillName: "Falkenberg footwork"))
        XCTAssertEqual(RacketDrillDiagramLibrary.presets(.tableTennis).count, 3)
        XCTAssertTrue(RacketDrillDiagramLibrary.presets(.squash).isEmpty)
        for preset in RacketDrillDiagramLibrary.presets(.tableTennis) {
            XCTAssertFalse(preset.diagram.isEmpty, preset.name)
        }
    }

    func testTheStoreKeepsADrawnDiagramPerDrillAndAnEmptyOneClearsIt() throws {
        let suite = "racket.diagram.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(RacketDrillDiagramStore.saved(sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults))
        XCTAssertEqual(RacketDrillDiagramStore.diagram(sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults),
                       RacketDrillDiagramLibrary.falkenberg, "nothing drawn: the standard diagram")

        var mine = RacketDrillDiagramLibrary.randomUpToTwo
        mine.spots[1].shortOrLong = true
        RacketDrillDiagramStore.save(mine, sport: .tableTennis, name: " Falkenberg Footwork ", defaults: defaults)
        XCTAssertEqual(RacketDrillDiagramStore.diagram(sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults), mine,
                       "the name is matched without case or outer spaces")
        XCTAssertNil(RacketDrillDiagramStore.saved(sport: .tableTennis, name: "My own drill", defaults: defaults))
        XCTAssertNil(RacketDrillDiagramStore.saved(sport: .badminton, name: "Falkenberg footwork", defaults: defaults))

        RacketDrillDiagramStore.save(RacketDrillDiagram(), sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults)
        XCTAssertNil(RacketDrillDiagramStore.saved(sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults))
        XCTAssertEqual(RacketDrillDiagramStore.diagram(sport: .tableTennis, name: "Falkenberg footwork", defaults: defaults),
                       RacketDrillDiagramLibrary.falkenberg, "cleared: the standard diagram again")
    }

    func testADiagramSurvivesEncodingAndDecoding() throws {
        var d = RacketDrillDiagramLibrary.randomUpToTwo
        d.spots[3].shortOrLong = true
        let data = try JSONEncoder().encode(d)
        XCTAssertEqual(try JSONDecoder().decode(RacketDrillDiagram.self, from: data), d)
    }
}
