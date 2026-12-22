import Foundation

// MARK: - Drill diagrams (prompt 360)
//
// A drill's pattern drawn on the table from above: where the ball lands, shot by shot, and where the player stands.
// Everything in this file is pure (no SwiftUI, no device): the value types, the edit rules, the live play order
// (random counts and "short or long" are picked shot by shot), the standard drills and the small store.
// The screens are in `RacketDrillDiagramViews.swift`.

/// A point on the diagram. `x` runs 0 (left) … 1 (right) across the table; `y` runs 0 (the far end line) … 1 (the
/// player's end line), so the net is at 0.5 and the player's side is the lower half. Footwork points may lie outside
/// 0…1: the player stands behind the table.
struct RacketDiagramPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double

    /// On the player's half of the table (the lower half of the drawing).
    var onPlayerSide: Bool { y > 0.5 }

    /// Distance in table widths, so a step along the table counts as much as the same step across it.
    func distance(to other: RacketDiagramPoint) -> Double {
        let dx = x - other.x
        let dy = (y - other.y) * RacketDrillDiagram.lengthToWidth
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// How deep a ball lands: short (near the net) or long (near the end line).
enum RacketBallLength: String, Codable, Sendable {
    case short, long
}

/// How many balls go to a spot each time the pattern reaches it: exactly `max`, or anything from 0 to `max`, picked
/// live while playing.
struct RacketDiagramCount: Codable, Equatable, Sendable {
    var max: Int
    var upTo: Bool

    static let range = 1...4
    static let once = RacketDiagramCount(max: 1, upTo: false)

    /// One ball, every time: nothing to show on the diagram.
    var isPlain: Bool { max == 1 && !upTo }

    /// The badge on the spot's block: "0 to 2" or "×2".
    var badge: String { upTo ? "0 to \(max)" : "×\(max)" }

    func stepped(by delta: Int) -> RacketDiagramCount {
        RacketDiagramCount(max: Swift.min(Self.range.upperBound, Swift.max(Self.range.lowerBound, max + delta)), upTo: upTo)
    }
}

/// One landing spot. `stroke` names the shot that lands here ("FH topspin"); the first spot is where the ball starts
/// and has none.
struct RacketDiagramSpot: Codable, Equatable, Sendable {
    var point: RacketDiagramPoint
    var stroke: String?
    var count: RacketDiagramCount
    /// The length is picked live, short or long, instead of the drawn depth.
    var shortOrLong: Bool

    init(point: RacketDiagramPoint, stroke: String? = nil, count: RacketDiagramCount = .once, shortOrLong: Bool = false) {
        self.point = point
        self.stroke = stroke
        self.count = count
        self.shortOrLong = shortOrLong
    }

    /// The spot is drawn as a shaded block: it has a count, or its length is picked live.
    var isBlock: Bool { !count.isPlain || shortOrLong }
}

/// One shot of a diagram being played: the ball goes `from` → `to`.
struct RacketDiagramShot: Equatable, Sendable {
    var from: RacketDiagramPoint
    var to: RacketDiagramPoint
    var stroke: String?
    /// The landing spot's place in `RacketDrillDiagram.spots`.
    var spotIndex: Int
    var length: RacketBallLength
    /// The ball is coming to the player's side.
    var towardPlayer: Bool
    /// Where the player stands for this ball: a place in `RacketDrillDiagram.footwork`.
    var foot: Int?
}

private struct RacketDiagramVisit {
    var index: Int
    var point: RacketDiagramPoint
    var stroke: String?
}

struct RacketDrillDiagram: Codable, Equatable, Sendable {
    var spots: [RacketDiagramSpot] = []
    var footwork: [RacketDiagramPoint] = []

    /// A table is 2.74 m long and 1.525 m wide.
    static let lengthToWidth = 2.74 / 1.525
    /// A ball that lands within this share of the table's length from the net is short.
    static let shortDepth = 0.2
    /// Two taps closer than this (in table widths) are the same spot.
    static let minGap = 0.05
    static let maxSpots = 16
    static let maxFootwork = 8

    /// Nothing to play yet: a diagram needs a start and one landing.
    var isEmpty: Bool { spots.count < 2 }
    var shotCount: Int { Swift.max(0, spots.count - 1) }
    var hasRandom: Bool { spots.contains { $0.count.upTo || $0.shortOrLong } }

    /// "6 shots · random · footwork": the line under the diagram's name.
    var summary: String {
        var parts = [shotCount == 1 ? "1 shot" : "\(shotCount) shots"]
        if hasRandom { parts.append("random") }
        if !footwork.isEmpty { parts.append("footwork") }
        return parts.joined(separator: " · ")
    }

    // MARK: Length

    static func length(of point: RacketDiagramPoint) -> RacketBallLength {
        abs(point.y - 0.5) < shortDepth ? .short : .long
    }

    /// The same spot across the table, moved to a short or a long depth on its own side.
    static func point(_ point: RacketDiagramPoint, length: RacketBallLength) -> RacketDiagramPoint {
        let depth = length == .short ? 0.11 : 0.40
        return RacketDiagramPoint(x: point.x, y: point.onPlayerSide ? 0.5 + depth : 0.5 - depth)
    }

    // MARK: Editing

    /// A tap on the table: the next landing spot. Refused when it is on top of the last spot or the diagram is full.
    @discardableResult
    mutating func addSpot(at raw: RacketDiagramPoint) -> Bool {
        let p = RacketDiagramPoint(x: Swift.min(0.97, Swift.max(0.03, raw.x)), y: Swift.min(0.98, Swift.max(0.02, raw.y)))
        guard spots.count < Self.maxSpots else { return false }
        if let last = spots.last, last.point.distance(to: p) < Self.minGap * 2 { return false }
        spots.append(RacketDiagramSpot(point: p))
        return true
    }

    mutating func removeLastSpot() {
        guard !spots.isEmpty else { return }
        spots.removeLast()
    }

    /// A tap in footwork mode: the next place the player stands.
    @discardableResult
    mutating func addFoot(at raw: RacketDiagramPoint) -> Bool {
        let p = RacketDiagramPoint(x: Swift.min(1.15, Swift.max(-0.15, raw.x)), y: Swift.min(1.2, Swift.max(0, raw.y)))
        guard footwork.count < Self.maxFootwork else { return false }
        if let last = footwork.last, last.distance(to: p) < Self.minGap * 2 { return false }
        footwork.append(p)
        return true
    }

    mutating func removeLastFoot() {
        guard !footwork.isEmpty else { return }
        footwork.removeLast()
    }

    // MARK: Playing

    /// Where the player stands for each spot on their side: the spots take the footwork points in order, round and
    /// round.
    var footIndexBySpot: [Int: Int] {
        guard !footwork.isEmpty else { return [:] }
        var out: [Int: Int] = [:]
        var next = 0
        for (i, spot) in spots.enumerated() where spot.point.onPlayerSide {
            out[i] = next % footwork.count
            next += 1
        }
        return out
    }

    private func livePoint<G: RandomNumberGenerator>(_ index: Int, using rng: inout G) -> RacketDiagramPoint {
        let spot = spots[index]
        guard spot.shortOrLong else { return spot.point }
        return Self.point(spot.point, length: Bool.random(using: &rng) ? .short : .long)
    }

    /// One pass through the pattern, with every random count and length picked now. A spot with a count gets that
    /// many balls, each one played back to where it came from before the pattern moves on; a spot that draws 0 is
    /// skipped. `atLeastOne` keeps every "0 to N" spot in (used when a pass would otherwise be empty).
    func cycle<G: RandomNumberGenerator>(using rng: inout G, atLeastOne: Bool = false) -> [RacketDiagramShot] {
        guard spots.count >= 2 else { return [] }
        let feet = footIndexBySpot
        var visits = [RacketDiagramVisit(index: 0, point: livePoint(0, using: &rng), stroke: nil)]
        for i in 1..<spots.count {
            let spot = spots[i]
            let balls = spot.count.upTo ? Int.random(in: (atLeastOne ? 1 : 0)...spot.count.max, using: &rng) : spot.count.max
            guard balls > 0, let back = visits.last else { continue }
            let returnStroke = i + 1 < spots.count ? spots[i + 1].stroke : nil
            for ball in 0..<balls {
                if ball > 0 { visits.append(RacketDiagramVisit(index: back.index, point: back.point, stroke: returnStroke)) }
                visits.append(RacketDiagramVisit(index: i, point: livePoint(i, using: &rng), stroke: spot.stroke))
            }
        }
        var shots: [RacketDiagramShot] = []
        var last = visits[0]
        for visit in visits.dropFirst() {
            // After a skipped spot the ball can already be where the next shot lands: nothing to play.
            if visit.point.distance(to: last.point) < Self.minGap { continue }
            shots.append(RacketDiagramShot(from: last.point, to: visit.point, stroke: visit.stroke, spotIndex: visit.index,
                                           length: Self.length(of: visit.point), towardPlayer: visit.point.onPlayerSide,
                                           foot: visit.point.onPlayerSide ? feet[visit.index] : nil))
            last = visit
        }
        return shots
    }
}

/// A diagram being played, one shot at a time. Each pass through the pattern is picked when it starts, so a random
/// drill never shows what comes next.
struct RacketDiagramRun: Sendable {
    let diagram: RacketDrillDiagram
    private(set) var current: RacketDiagramShot?
    private(set) var upcoming: [RacketDiagramShot] = []
    private(set) var played = 0

    init(diagram: RacketDrillDiagram) {
        self.diagram = diagram
    }

    /// The next shot, or nil when the diagram has nothing to play.
    @discardableResult
    mutating func advance<G: RandomNumberGenerator>(using rng: inout G) -> RacketDiagramShot? {
        if upcoming.isEmpty { refill(using: &rng) }
        guard !upcoming.isEmpty else {
            current = nil
            return nil
        }
        current = upcoming.removeFirst()
        played += 1
        if upcoming.isEmpty { refill(using: &rng) }
        return current
    }

    private mutating func refill<G: RandomNumberGenerator>(using rng: inout G) {
        for _ in 0..<4 {
            let pass = diagram.cycle(using: &rng)
            if !pass.isEmpty {
                upcoming = pass
                return
            }
        }
        upcoming = diagram.cycle(using: &rng, atLeastOne: true)
    }

    /// The player's own stroke to show: while the ball is coming, the shot they answer with; otherwise the shot in
    /// flight.
    var caption: String? {
        guard let current else { return nil }
        return current.towardPlayer ? upcoming.first?.stroke : current.stroke
    }
}

// MARK: - Standard drills

enum RacketDrillDiagramLibrary {
    struct Preset: Identifiable, Sendable {
        let name: String
        let diagram: RacketDrillDiagram
        var id: String { name }
    }

    /// The short stroke names on the editor's chips.
    static func strokes(_ sport: RacketSport) -> [String] {
        switch sport {
        case .tableTennis: return ["FH topspin", "BH topspin", "Block", "Push", "Flick", "Serve"]
        default: return RacketDrillChoices.strokes(sport)
        }
    }

    private static func p(_ x: Double, _ y: Double) -> RacketDiagramPoint { RacketDiagramPoint(x: x, y: y) }

    /// Falkenberg: backhand, forehand from the backhand corner, forehand from the wide forehand, all played to the
    /// partner's backhand block.
    static var falkenberg: RacketDrillDiagram {
        let partner = p(0.76, 0.12), backhand = p(0.22, 0.86), around = p(0.30, 0.80), wide = p(0.80, 0.84)
        return RacketDrillDiagram(
            spots: [RacketDiagramSpot(point: partner),
                    RacketDiagramSpot(point: backhand, stroke: "Block"),
                    RacketDiagramSpot(point: partner, stroke: "BH topspin"),
                    RacketDiagramSpot(point: around, stroke: "Block"),
                    RacketDiagramSpot(point: partner, stroke: "FH topspin"),
                    RacketDiagramSpot(point: wide, stroke: "Block"),
                    RacketDiagramSpot(point: partner, stroke: "FH topspin")],
            footwork: [p(0.20, 1.09), p(0.02, 1.09), p(0.86, 1.09)])
    }

    /// One backhand, one forehand, to the partner's backhand block.
    static var backhandForehandSwitch: RacketDrillDiagram {
        let partner = p(0.74, 0.13), backhand = p(0.24, 0.85), forehand = p(0.78, 0.85)
        return RacketDrillDiagram(
            spots: [RacketDiagramSpot(point: partner),
                    RacketDiagramSpot(point: backhand, stroke: "Block"),
                    RacketDiagramSpot(point: partner, stroke: "BH topspin"),
                    RacketDiagramSpot(point: forehand, stroke: "Block"),
                    RacketDiagramSpot(point: partner, stroke: "FH topspin")],
            footwork: [p(0.22, 1.09), p(0.80, 1.09)])
    }

    /// Up to two balls to the backhand, then up to two to the forehand: the count is picked live each time.
    static var randomUpToTwo: RacketDrillDiagram {
        var d = backhandForehandSwitch
        d.spots[1].count = RacketDiagramCount(max: 2, upTo: true)
        d.spots[3].count = RacketDiagramCount(max: 2, upTo: true)
        return d
    }

    static func presets(_ sport: RacketSport) -> [Preset] {
        guard sport == .tableTennis else { return [] }
        return [Preset(name: "Falkenberg", diagram: falkenberg),
                Preset(name: "Backhand, forehand", diagram: backhandForehandSwitch),
                Preset(name: "Random, up to 2 each side", diagram: randomUpToTwo)]
    }

    /// The diagram that ships with a library drill, by the drill's name.
    static func preset(sport: RacketSport, drillName: String) -> RacketDrillDiagram? {
        guard sport == .tableTennis else { return nil }
        let name = drillName.lowercased()
        if name.contains("falkenberg") { return falkenberg }
        if name.contains("backhand switch") { return backhandForehandSwitch }
        return nil
    }
}

// MARK: - Store

/// Diagrams the user drew, kept per sport and drill name in UserDefaults (small JSON; no SwiftData change — see
/// decisions.md, prompt 360).
enum RacketDrillDiagramStore {
    static let defaultsKey = "racket.drillDiagrams.v1"

    static func key(sport: RacketSport, name: String) -> String {
        "\(sport.rawValue)|\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func all(_ defaults: UserDefaults) -> [String: RacketDrillDiagram] {
        guard let data = defaults.data(forKey: defaultsKey),
              let map = try? JSONDecoder().decode([String: RacketDrillDiagram].self, from: data) else { return [:] }
        return map
    }

    /// The diagram the user saved for this drill, if any.
    static func saved(sport: RacketSport, name: String, defaults: UserDefaults = .standard) -> RacketDrillDiagram? {
        all(defaults)[key(sport: sport, name: name)]
    }

    /// The user's own diagram, or the standard one that ships with the drill.
    static func diagram(sport: RacketSport, name: String, defaults: UserDefaults = .standard) -> RacketDrillDiagram? {
        saved(sport: sport, name: name, defaults: defaults) ?? RacketDrillDiagramLibrary.preset(sport: sport, drillName: name)
    }

    /// Saves the diagram; an empty one clears what was saved, so the drill's standard diagram shows again.
    static func save(_ diagram: RacketDrillDiagram, sport: RacketSport, name: String, defaults: UserDefaults = .standard) {
        var map = all(defaults)
        let k = key(sport: sport, name: name)
        if diagram.isEmpty { map[k] = nil } else { map[k] = diagram }
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: defaultsKey) }
    }
}
