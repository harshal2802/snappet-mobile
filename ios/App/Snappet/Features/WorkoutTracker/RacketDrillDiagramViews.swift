import SwiftUI
import AudioToolbox

// MARK: - Drill diagram screens (prompt 360)
//
// The table from above with the drill's pattern on it: `RacketDrillDiagramRow` (the row in Drill details),
// `RacketDrillDiagramEditor` (tap the table to draw the pattern) and `RacketDrillDiagramPlayer` (full screen: only the
// shot in flight is bright). All three draw with `RacketDiagramCanvas`. The rules are pure and live in
// `RacketDrillDiagram.swift`. One accent colour, one action per screen.

// MARK: Geometry

/// Where the table sits inside a drawing of `size`, and the mapping between the diagram's 0…1 points and the view.
struct RacketDiagramGeometry {
    let table: CGRect

    init(size: CGSize) {
        let ratio = CGFloat(1 / RacketDrillDiagram.lengthToWidth)   // width ÷ length
        let footRoom = size.height * 0.14                           // the player stands below the table
        let height = max(40, min(size.height - footRoom - 6, (size.width - 32) / ratio))
        let width = height * ratio
        table = CGRect(x: (size.width - width) / 2, y: 6, width: width, height: height)
    }

    func view(_ p: RacketDiagramPoint) -> CGPoint {
        CGPoint(x: table.minX + CGFloat(p.x) * table.width, y: table.minY + CGFloat(p.y) * table.height)
    }

    func diagram(_ c: CGPoint) -> RacketDiagramPoint {
        RacketDiagramPoint(x: Double((c.x - table.minX) / table.width), y: Double((c.y - table.minY) / table.height))
    }
}

// MARK: Drawing

/// Pure drawing code for the diagram (no view state), so the canvas, the editor and the player all look the same.
enum RacketDiagramPainter {
    static let tableFill = Color(red: 0x14 / 255, green: 0x26 / 255, blue: 0x3F / 255)

    struct Picture {
        var diagram: RacketDrillDiagram
        var accent: Color
        /// Playing: the shot in flight (nil before the first shot).
        var live: RacketDiagramShot?
        /// Playing: how far the ball is along `live`, 0…1.
        var ballProgress: Double
        /// The player screen: the whole pattern is faded and only `live` is bright.
        var playing: Bool
        /// The editor's footwork mode: the ball path fades, the footwork is bright.
        var footMode: Bool
        /// Playing: where the player's marker is now.
        var ring: RacketDiagramPoint?
        /// The editor: how far the newest arrow has drawn itself, 0…1.
        var drawIn: Double
        /// The small preview: thin lines, no badges.
        var compact: Bool
    }

    static func paint(_ ctx: inout GraphicsContext, size: CGSize, picture s: Picture) {
        let g = RacketDiagramGeometry(size: size)
        table(&ctx, g)
        let spots = s.diagram.spots
        let pathOpacity: Double = s.playing ? (s.live == nil ? 0.45 : 0.16) : (s.footMode ? 0.35 : 1)
        let line: CGFloat = s.compact ? 1.5 : 2.5

        // Blocks: a spot with a count, or a length picked live.
        var blocks: [CGRect] = []
        for (i, spot) in spots.enumerated() where spot.isBlock {
            guard let rect = blockRect(g, spot) else { continue }
            let lit = s.live?.spotIndex == i && s.live?.towardPlayer == spot.point.onPlayerSide
            block(&ctx, rect, spot: spot, accent: s.accent, lit: lit, badge: !s.compact)
            if !spot.count.isPlain { blocks.append(rect) }
        }
        if blocks.count >= 2, !s.compact { alternate(&ctx, g, from: blocks[0], to: blocks[1], color: s.accent.opacity(0.7)) }

        footwork(&ctx, g, points: s.diagram.footwork, ring: s.ring, strong: s.footMode, quiet: s.playing, compact: s.compact)

        // The drawn pattern.
        if spots.count >= 2 {
            for i in 0..<(spots.count - 1) {
                let newest = i == spots.count - 2
                let fade = s.playing || s.compact ? 1 : (newest ? 1 : 0.5)
                arrow(&ctx, from: g.view(spots[i].point), to: g.view(spots[i + 1].point),
                      color: s.accent.opacity(pathOpacity * fade), width: line,
                      progress: newest && !s.playing ? CGFloat(s.drawIn) : 1)
            }
        }
        for (i, spot) in spots.enumerated() {
            let newest = i == spots.count - 1 && !s.playing && !s.compact
            let fade = s.playing || s.compact ? 1 : (newest ? 1 : 0.5)
            let pop = newest ? popScale(s.drawIn) : 1
            dot(&ctx, at: g.view(spot.point), length: RacketDrillDiagram.length(of: spot.point),
                color: s.accent.opacity(pathOpacity * fade), radius: (s.compact ? 3.5 : 7) * pop, glow: newest && !s.footMode)
        }

        // The shot in flight.
        if let live = s.live {
            let a = g.view(live.from), b = g.view(live.to)
            arrow(&ctx, from: a, to: b, color: s.accent, width: 4, progress: 1)
            dot(&ctx, at: b, length: live.length, color: s.accent, radius: 7, glow: true)
            let t = CGFloat(max(0, min(1, s.ballProgress)))
            let ball = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            ctx.fill(Path(ellipseIn: square(ball, 13)), with: .color(s.accent.opacity(0.3)))
            ctx.fill(Path(ellipseIn: square(ball, 8)), with: .color(.white))
        }
    }

    private static func square(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    /// The newest dot pops in: a quick overshoot, then its own size.
    private static func popScale(_ t: Double) -> CGFloat {
        guard t < 1 else { return 1 }
        let x = max(0, t)
        return CGFloat(x < 0.6 ? 1.3 * (x / 0.6) : 1.3 - 0.3 * ((x - 0.6) / 0.4))
    }

    private static func table(_ ctx: inout GraphicsContext, _ g: RacketDiagramGeometry) {
        let r = g.table
        let outline = Path(roundedRect: r, cornerRadius: 3)
        ctx.fill(outline, with: .color(tableFill))
        ctx.stroke(outline, with: .color(Color.white.opacity(0.55)), lineWidth: 1.5)
        var middle = Path()
        middle.move(to: CGPoint(x: r.midX, y: r.minY))
        middle.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        ctx.stroke(middle, with: .color(Color.white.opacity(0.22)), lineWidth: 1)
        var net = Path()
        net.move(to: CGPoint(x: r.minX - 8, y: r.midY))
        net.addLine(to: CGPoint(x: r.maxX + 8, y: r.midY))
        ctx.stroke(net, with: .color(Color.white.opacity(0.8)), lineWidth: 2)
    }

    /// An arrow from `a` to `b`, kept a few points to the side of the straight line so a return runs beside the ball
    /// that came in, not on top of it.
    private static func arrow(_ ctx: inout GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color, width: CGFloat,
                              progress: CGFloat) {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        let startInset: CGFloat = 10, endInset: CGFloat = 9, head: CGFloat = 10, lane: CGFloat = 4
        guard length > startInset + endInset + head else { return }
        let ux = dx / length, uy = dy / length
        let nx = -uy, ny = ux
        let reach = startInset + (length - endInset - startInset) * max(0, min(1, progress))
        let start = CGPoint(x: a.x + ux * startInset + nx * lane, y: a.y + uy * startInset + ny * lane)
        let tip = CGPoint(x: a.x + ux * reach + nx * lane, y: a.y + uy * reach + ny * lane)
        let base = CGPoint(x: tip.x - ux * head, y: tip.y - uy * head)
        if reach - head > startInset {
            var shaft = Path()
            shaft.move(to: start)
            shaft.addLine(to: base)
            ctx.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        var point = Path()
        point.move(to: tip)
        point.addLine(to: CGPoint(x: base.x + nx * 6, y: base.y + ny * 6))
        point.addLine(to: CGPoint(x: base.x - nx * 6, y: base.y - ny * 6))
        point.closeSubpath()
        ctx.fill(point, with: .color(color))
    }

    /// A long ball is a solid dot; a short ball is a smaller hollow one.
    private static func dot(_ ctx: inout GraphicsContext, at c: CGPoint, length: RacketBallLength, color: Color,
                            radius: CGFloat, glow: Bool) {
        if glow { ctx.fill(Path(ellipseIn: square(c, radius + 7)), with: .color(color.opacity(0.22))) }
        switch length {
        case .long:
            ctx.fill(Path(ellipseIn: square(c, radius)), with: .color(color))
        case .short:
            let r = radius * 0.75
            ctx.fill(Path(ellipseIn: square(c, r)), with: .color(tableFill))
            ctx.stroke(Path(ellipseIn: square(c, r)), with: .color(color), lineWidth: max(1.5, radius * 0.3))
        }
    }

    /// The shaded block around a spot with a count. "Short or long" covers the spot's half from net to end line.
    private static func blockRect(_ g: RacketDiagramGeometry, _ spot: RacketDiagramSpot) -> CGRect? {
        let c = g.view(spot.point)
        let width = g.table.width * 0.42
        var rect: CGRect
        if spot.shortOrLong {
            let top = spot.point.onPlayerSide ? g.table.midY : g.table.minY
            rect = CGRect(x: c.x - width / 2, y: top + g.table.height * 0.03, width: width, height: g.table.height * 0.44)
        } else {
            let height = g.table.height * 0.17
            rect = CGRect(x: c.x - width / 2, y: c.y - height / 2, width: width, height: height)
        }
        rect = rect.intersection(g.table.insetBy(dx: 3, dy: 3))
        return rect.isNull || rect.width < 8 || rect.height < 8 ? nil : rect
    }

    private static func block(_ ctx: inout GraphicsContext, _ rect: CGRect, spot: RacketDiagramSpot, accent: Color, lit: Bool,
                              badge: Bool) {
        let shape = Path(roundedRect: rect, cornerRadius: 8)
        ctx.fill(shape, with: .color(accent.opacity(lit ? 0.32 : 0.16)))
        ctx.stroke(shape, with: .color(accent.opacity(lit ? 0.9 : 0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        guard badge else { return }
        var parts: [String] = []
        if !spot.count.isPlain { parts.append(spot.count.badge) }
        if spot.shortOrLong { parts.append("short or long") }
        let text = ctx.resolve(Text(parts.joined(separator: " · ")).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(SnappetColor.ink))
        let size = text.measure(in: CGSize(width: 220, height: 40))
        let pill = CGRect(x: rect.midX - size.width / 2 - 7, y: rect.minY - size.height / 2 - 3,
                          width: size.width + 14, height: size.height + 6)
        let capsule = Path(roundedRect: pill, cornerRadius: pill.height / 2)
        ctx.fill(capsule, with: .color(SnappetColor.surface))
        ctx.stroke(capsule, with: .color(accent.opacity(0.7)), lineWidth: 1)
        ctx.draw(text, at: CGPoint(x: pill.midX, y: pill.midY))
    }

    /// A curved, two-headed arrow between two blocks: the drill alternates between them.
    private static func alternate(_ ctx: inout GraphicsContext, _ g: RacketDiagramGeometry, from a: CGRect, to b: CGRect,
                                  color: Color) {
        let lower = a.midY > g.table.midY
        let start = CGPoint(x: a.midX, y: lower ? a.maxY + 4 : a.minY - 4)
        let end = CGPoint(x: b.midX, y: lower ? b.maxY + 4 : b.minY - 4)
        guard abs(end.x - start.x) > 24 else { return }
        let edge = lower ? max(start.y, end.y) + 26 : min(start.y, end.y) - 26
        let control = CGPoint(x: (start.x + end.x) / 2, y: edge)
        var curve = Path()
        curve.move(to: start)
        curve.addQuadCurve(to: end, control: control)
        ctx.stroke(curve, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        tip(&ctx, at: start, awayFrom: control, color: color)
        tip(&ctx, at: end, awayFrom: control, color: color)
    }

    private static func tip(_ ctx: inout GraphicsContext, at p: CGPoint, awayFrom c: CGPoint, color: Color) {
        let dx = p.x - c.x, dy = p.y - c.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let base = CGPoint(x: p.x - ux * 7, y: p.y - uy * 7)
        var head = Path()
        head.move(to: p)
        head.addLine(to: CGPoint(x: base.x - uy * 4, y: base.y + ux * 4))
        head.addLine(to: CGPoint(x: base.x + uy * 4, y: base.y - ux * 4))
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
    }

    /// Where the player stands: rings joined by a dashed line, apart from the ball's path.
    private static func footwork(_ ctx: inout GraphicsContext, _ g: RacketDiagramGeometry, points: [RacketDiagramPoint],
                                 ring: RacketDiagramPoint?, strong: Bool, quiet: Bool, compact: Bool) {
        let pts = points.map { g.view($0) }
        let opacity: Double = strong ? 0.9 : (quiet ? 0.3 : 0.5)
        let ink = SnappetColor.ink.opacity(opacity)
        if pts.count > 1 {
            var path = Path()
            path.addLines(pts)
            ctx.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: compact ? 1 : 2, lineCap: .round, dash: [5, 4]))
        }
        let r: CGFloat = compact ? 3 : (quiet ? 5 : 9)
        for c in pts {
            ctx.fill(Path(ellipseIn: square(c, r)), with: .color(SnappetColor.paper))
            ctx.stroke(Path(ellipseIn: square(c, r)), with: .color(ink), lineWidth: compact ? 1 : 2)
        }
        if let ring {
            let c = g.view(ring)
            ctx.fill(Path(ellipseIn: square(c, 11)), with: .color(SnappetColor.paper))
            ctx.stroke(Path(ellipseIn: square(c, 11)), with: .color(SnappetColor.ink), lineWidth: 2.5)
        }
    }
}

/// The diagram, drawn. A plain drawing: the editor and the player put their own gestures on top.
struct RacketDiagramCanvas: View {
    var diagram: RacketDrillDiagram
    var live: RacketDiagramShot?
    var ballProgress: Double = 1
    var playing = false
    var footMode = false
    var ring: RacketDiagramPoint?
    var drawIn: Double = 1
    var compact = false

    var body: some View {
        let picture = RacketDiagramPainter.Picture(diagram: diagram, accent: SnappetColor.brand, live: live,
                                               ballProgress: ballProgress, playing: playing, footMode: footMode, ring: ring,
                                               drawIn: drawIn, compact: compact)
        Canvas { ctx, size in
            RacketDiagramPainter.paint(&ctx, size: size, picture: picture)
        }
    }
}

/// The diagram screens' chip: the Drill details chip, a little smaller.
struct RacketDiagramChip: View {
    let label: String
    let on: Bool
    let id: String
    let action: () -> Void

    init(_ label: String, on: Bool, id: String, action: @escaping () -> Void) {
        self.label = label
        self.on = on
        self.id = id
        self.action = action
    }

    var body: some View {
        Button {
            action()
            Haptics.tap()
        } label: {
            Text(label).font(.system(size: 13, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? SnappetColor.brand : SnappetColor.ink)
                .lineLimit(1).fixedSize()
                .frame(minWidth: 20)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(on ? SnappetColor.brand.opacity(0.14) : SnappetColor.surfaceMuted,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(on ? SnappetColor.brand : Color.clear, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The row in Drill details

/// "Shot diagram": a small picture of the drill's pattern, with Draw / Edit and Play.
struct RacketDrillDiagramRow: View {
    let sport: RacketSport
    let drillName: String

    private enum Cover: String, Identifiable {
        case edit, play
        var id: String { rawValue }
    }

    @State private var diagram = RacketDrillDiagram()
    @State private var cover: Cover?

    var body: some View {
        HStack(spacing: 12) {
            RacketDiagramCanvas(diagram: diagram, compact: true)
                .frame(width: 68, height: 128)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Shot diagram").font(SnappetType.title).foregroundStyle(SnappetColor.ink)
                Text(diagram.isEmpty ? "Draw where the ball goes" : diagram.summary)
                    .font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("racket.diagram.summary")
                HStack(spacing: 8) {
                    RacketDiagramChip(diagram.isEmpty ? "Draw" : "Edit", on: false, id: "racket.diagram.edit") { cover = .edit }
                    if !diagram.isEmpty {
                        RacketDiagramChip("Play", on: true, id: "racket.diagram.play") { cover = .play }
                    }
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: drillName) {
            diagram = RacketDrillDiagramStore.diagram(sport: sport, name: drillName) ?? RacketDrillDiagram()
        }
        .fullScreenCover(item: $cover) { which in
            switch which {
            case .edit:
                RacketDrillDiagramEditor(sport: sport, drillName: drillName, diagram: diagram) { edited in
                    RacketDrillDiagramStore.save(edited, sport: sport, name: drillName)
                    diagram = RacketDrillDiagramStore.diagram(sport: sport, name: drillName) ?? RacketDrillDiagram()
                }
            case .play:
                RacketDrillDiagramPlayer(drillName: drillName, diagram: diagram)
            }
        }
    }
}

// MARK: - Adding

/// Draw the pattern: tap where the ball lands and each tap adds one shot. The stroke chips and the count appear for
/// the shot you just placed, then tuck away. Swipe left on the table to undo. Footwork is a second layer.
struct RacketDrillDiagramEditor: View {
    let sport: RacketSport
    let drillName: String
    let onDone: (RacketDrillDiagram) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var diagram: RacketDrillDiagram
    @State private var footMode = false
    @State private var showTools = false
    @State private var showPresets = false
    @State private var changedAt = Date.distantPast
    @State private var animating = false

    init(sport: RacketSport, drillName: String, diagram: RacketDrillDiagram, onDone: @escaping (RacketDrillDiagram) -> Void) {
        self.sport = sport
        self.drillName = drillName
        self.onDone = onDone
        _diagram = State(initialValue: diagram)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                table
                slot.frame(height: 116)
                Picker("Layer", selection: $footMode) {
                    Text("Ball").tag(false)
                    Text("Footwork").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                .accessibilityIdentifier("racket.diagram.layer")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .background(SnappetColor.paper.ignoresSafeArea())
            .navigationTitle(drillName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("racket.diagram.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(diagram)
                        dismiss()
                    }
                    .accessibilityIdentifier("racket.diagram.done")
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: changedAt) {
            // The newest arrow draws itself for a moment after each change; then the drawing rests.
            animating = true
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { animating = false }
        }
    }

    // MARK: The table

    private var table: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: nil, paused: !animating)) { timeline in
                RacketDiagramCanvas(diagram: diagram, footMode: footMode, drawIn: drawProgress(at: timeline.date))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                handle(translation: value.translation, location: value.location, size: geo.size)
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Table from above")
        .accessibilityValue(Text(verbatim: tableValue))
        .accessibilityHint("Tap to place the ball. Swipe left to undo.")
        .accessibilityAction(named: "Undo") { undo() }
        .accessibilityIdentifier("racket.diagram.table")
    }

    private var tableValue: String {
        footMode ? "\(diagram.footwork.count) footwork spots" : "\(diagram.shotCount) shots"
    }

    private func drawProgress(at date: Date) -> Double {
        reduceMotion ? 1 : max(0, min(1, date.timeIntervalSince(changedAt) / 0.28))
    }

    /// One gesture for both: a short touch places a spot, a drag to the left undoes the last one.
    private func handle(translation: CGSize, location: CGPoint, size: CGSize) {
        if translation.width < -60, abs(translation.height) < 60 {
            undo()
            return
        }
        guard abs(translation.width) < 14, abs(translation.height) < 14 else { return }
        let p = RacketDiagramGeometry(size: size).diagram(location)
        if footMode {
            guard diagram.addFoot(at: p) else { return }
        } else {
            // A touch well away from the table is not a landing spot.
            guard p.x > -0.12, p.x < 1.12, p.y > -0.06, p.y < 1.06, diagram.addSpot(at: p) else { return }
            showTools = diagram.spots.count >= 2
            showPresets = false
        }
        changedAt = Date()
        Haptics.tap()
    }

    private func undo() {
        if footMode {
            guard !diagram.footwork.isEmpty else { return }
            diagram.removeLastFoot()
        } else {
            guard !diagram.spots.isEmpty else { return }
            diagram.removeLastSpot()
            showTools = false
        }
        Haptics.tap()
    }

    // MARK: Under the table: one thing at a time

    private var lastSpot: RacketDiagramSpot? { diagram.spots.last }

    private var caption: String {
        let stroke = lastSpot?.stroke.map { " · \($0)" } ?? ""
        return "Shot \(diagram.shotCount)\(stroke)"
    }

    private var footCaption: String {
        switch diagram.footwork.count {
        case 0: return "Footwork"
        case 1: return "Footwork · 1 spot"
        default: return "Footwork · \(diagram.footwork.count) spots"
        }
    }

    private var slot: some View {
        VStack(spacing: 6) {
            if footMode {
                Text(footCaption).font(SnappetType.body).foregroundStyle(SnappetColor.ink)
                Text("Tap where you stand for each shot").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            } else if diagram.spots.isEmpty {
                if showPresets {
                    presetChips
                } else {
                    Text("Tap where the ball starts").font(SnappetType.body).foregroundStyle(SnappetColor.ink)
                    if !RacketDrillDiagramLibrary.presets(sport).isEmpty {
                        Button("Start from a standard drill") { showPresets = true }
                            .font(.system(size: 15, weight: .semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("racket.diagram.presets")
                    }
                }
            } else if diagram.spots.count == 1 {
                Text("Now tap where it lands").font(SnappetType.body).foregroundStyle(SnappetColor.ink)
                Text("Each tap adds one shot").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            } else if showTools {
                tools
            } else {
                Button { showTools = true } label: {
                    Text(caption).font(SnappetType.title).foregroundStyle(SnappetColor.ink).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("racket.diagram.caption")
                Text("Swipe left on the table to undo").font(SnappetType.detail).foregroundStyle(SnappetColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(RacketDrillDiagramLibrary.presets(sport)) { preset in
                    RacketDiagramChip(preset.name, on: false, id: "racket.diagram.preset.\(preset.name)") {
                        diagram = preset.diagram
                        showPresets = false
                        showTools = false
                        changedAt = Date()
                    }
                }
            }
        }
    }

    /// The stroke for the shot just placed; and, for a ball that lands on the player's side, how many balls go there
    /// and whether its length is picked live.
    private var tools: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RacketDrillDiagramLibrary.strokes(sport), id: \.self) { stroke in
                        RacketDiagramChip(stroke, on: lastSpot?.stroke == stroke, id: "racket.diagram.stroke.\(stroke)") {
                            editLast { $0.stroke = $0.stroke == stroke ? nil : stroke }
                            showTools = false
                        }
                    }
                }
            }
            if let spot = lastSpot, spot.point.onPlayerSide {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        RacketDiagramChip("−", on: false, id: "racket.diagram.count.minus") {
                            editLast { $0.count = $0.count.stepped(by: -1) }
                        }
                        Text(spot.count.badge).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(SnappetColor.ink).frame(minWidth: 48)
                            .accessibilityIdentifier("racket.diagram.count")
                        RacketDiagramChip("+", on: false, id: "racket.diagram.count.plus") {
                            editLast { $0.count = $0.count.stepped(by: 1) }
                        }
                        RacketDiagramChip("Random", on: spot.count.upTo, id: "racket.diagram.random") {
                            editLast { $0.count.upTo.toggle() }
                        }
                        RacketDiagramChip("Short or long", on: spot.shortOrLong, id: "racket.diagram.length") {
                            editLast { $0.shortOrLong.toggle() }
                        }
                    }
                }
            }
        }
    }

    private func editLast(_ change: (inout RacketDiagramSpot) -> Void) {
        guard !diagram.spots.isEmpty else { return }
        change(&diagram.spots[diagram.spots.count - 1])
    }
}

// MARK: - Playing

/// Full screen: the table, and only the shot in flight is bright. Tap anywhere to start or pause. Each shot comes with
/// a tone; random counts and lengths are picked as the drill goes, so nothing is shown ahead.
struct RacketDrillDiagramPlayer: View {
    let drillName: String
    let diagram: RacketDrillDiagram

    static let tempos: [Double] = [0.7, 0.9, 1.1, 1.4, 1.8]
    private static let awakeID = "drillDiagramPlayer"

    @Environment(\.dismiss) private var dismiss
    @Environment(\.screenAwake) private var screenAwake
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("racket.diagram.beatSec") private var beatSec = 0.9
    @State private var run: RacketDiagramRun
    @State private var running = false
    @State private var shotStart = Date.distantPast
    @State private var ringFrom: RacketDiagramPoint?
    @State private var ringTo: RacketDiagramPoint?

    init(drillName: String, diagram: RacketDrillDiagram) {
        self.drillName = drillName
        self.diagram = diagram
        _run = State(initialValue: RacketDiagramRun(diagram: diagram))
        _ringTo = State(initialValue: diagram.footwork.first)
    }

    var body: some View {
        ZStack {
            SnappetColor.paper.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(SnappetColor.textSecondary).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("racket.diagram.play.close")
                    Spacer()
                    Button { nextTempo() } label: {
                        Text(String(format: "%.1f s", beatSec)).font(SnappetType.body).monospacedDigit()
                            .foregroundStyle(SnappetColor.textSecondary).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Seconds per shot")
                    .accessibilityValue(String(format: "%.1f", beatSec))
                    .accessibilityIdentifier("racket.diagram.play.tempo")
                }
                TimelineView(.animation(minimumInterval: nil, paused: !running)) { timeline in
                    RacketDiagramCanvas(diagram: diagram, live: run.current, ballProgress: ballProgress(at: timeline.date),
                                        playing: true, ring: ring(at: timeline.date))
                }
                .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(caption).font(.system(size: 28, weight: .semibold)).foregroundStyle(SnappetColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityIdentifier("racket.diagram.play.caption")
                    Text(detail).font(SnappetType.body).foregroundStyle(SnappetColor.textSecondary)
                }
                .frame(height: 76)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .accessibilityAction(named: Text(running ? "Pause" : "Start")) { toggle() }
        .preferredColorScheme(.dark)
        .task(id: running) { await playLoop() }
        // The screen stays on while the drill runs. A named hold, so closing this never turns auto-lock back on under
        // a workout that is still open (prompt 135).
        .onChange(of: running) { _, on in screenAwake?.set(Self.awakeID, reason: .timer, active: on) }
        .onDisappear { screenAwake?.release(Self.awakeID) }
    }

    private var caption: String {
        guard run.current != nil else { return "Tap to start" }
        return run.caption ?? ""
    }

    private var detail: String {
        if run.current == nil { return "\(drillName) · \(diagram.summary)" }
        return running ? "" : "Paused · tap to go on"
    }

    private func toggle() {
        guard !diagram.isEmpty else { return }
        running.toggle()
        Haptics.tap()
    }

    private func nextTempo() {
        let i = Self.tempos.firstIndex { abs($0 - beatSec) < 0.05 } ?? 0
        beatSec = Self.tempos[(i + 1) % Self.tempos.count]
        Haptics.tap()
    }

    /// One shot per beat while running. Pausing cancels the loop; starting again carries on with the next shot.
    private func playLoop() async {
        guard running else { return }
        while !Task.isCancelled {
            step()
            try? await Task.sleep(for: .seconds(beatSec))
        }
    }

    private func step() {
        var rng = SystemRandomNumberGenerator()
        guard let shot = run.advance(using: &rng) else {
            running = false
            return
        }
        if let foot = shot.foot, diagram.footwork.indices.contains(foot) {
            ringFrom = ringTo
            ringTo = diagram.footwork[foot]
        } else {
            ringFrom = ringTo
        }
        shotStart = Date()
        // The app's timers use the same system tones: a light tick for the ball coming in, a sharper one for your shot.
        AudioServicesPlaySystemSound(shot.towardPlayer ? 1104 : 1057)
        Haptics.tap()
    }

    private func ballProgress(at date: Date) -> Double {
        reduceMotion ? 1 : max(0, min(1, date.timeIntervalSince(shotStart) / (beatSec * 0.9)))
    }

    /// The player's marker glides to where they stand for the ball that is coming.
    private func ring(at date: Date) -> RacketDiagramPoint? {
        guard let to = ringTo else { return nil }
        guard let from = ringFrom, !reduceMotion else { return to }
        let t = max(0, min(1, date.timeIntervalSince(shotStart) / 0.4))
        let eased = t * t * (3 - 2 * t)
        return RacketDiagramPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased)
    }
}
