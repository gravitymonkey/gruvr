import GruvrEngine
import SwiftUI

/// Each part's channel strip on the left, beside its lane on the display. The lanes sit
/// under a chord lane, scroll together and share one playhead.
struct ArrangementView: View {
    let controller: Controller
    let player: Player
    private var doc: GrooveDocument { controller.doc }

    /// The shortest a part's lane gets; lanes grow to fill the panel when the chord grid
    /// is short.
    static let minLaneHeight: CGFloat = 132
    static let chordLaneHeight: CGFloat = 26
    static let pointsPerSixteenth: CGFloat = 9
    static var pointsPerBar: CGFloat { pointsPerSixteenth * 16 }
    static func barID(_ bar: Int) -> String { "bar-\(bar)" }

    @State private var visibleWidth: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let lane = max(Self.minLaneHeight, ((geo.size.height - Self.chordLaneHeight - 24) / 3).rounded(.down))
            content(laneHeight: lane)
        }
        .frame(minHeight: Self.chordLaneHeight + Self.minLaneHeight * 3 + 24)
    }

    private func content(laneHeight: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Silk("Step")
                    StepLights(player: player)
                }
                .frame(height: Self.chordLaneHeight - 6)
                ForEach(Part.allCases) { part in
                    PartPanel(controller: controller, part: part)
                        .frame(height: laneHeight - 6)
                }
            }
            .frame(width: 380)
            display(laneHeight: laneHeight)
        }
    }

    /// The big screen: a recessed, bezelled display of every lane.
    private func display(laneHeight: CGFloat) -> some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal) {
            if let a = doc.arrangement {
                let width = CGFloat(a.harmony.totalSixteenths) * Self.pointsPerSixteenth
                VStack(spacing: 0) {
                    ChordLane(harmony: a.harmony).frame(height: Self.chordLaneHeight)
                    ForEach(Part.allCases) { part in
                        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                        PartLane(arrangement: a, part: part)
                            .frame(height: laneHeight - 1)
                            .opacity(doc.isAudible(part) ? 1 : 0.3)
                    }
                }
                .frame(width: width + 1)
                .background(alignment: .leading) { BarAnchors(bars: a.harmony.totalSixteenths / 16) }
                .overlay(alignment: .topLeading) { Playhead(player: player) }
                .padding(.trailing, 12)
            } else {
                Text((doc.harmonyError ?? "Fix the chords marked in red to hear a groove.").uppercased())
                    .font(HW.lcdFont(12))
                    .foregroundStyle(HW.lcd)
                    .padding()
            }
        }
        .scrollIndicators(.visible)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visibleWidth = $0 }
        .background {
            if let a = doc.arrangement {
                PlayheadFollower(player: player, proxy: proxy, visibleWidth: visibleWidth,
                                 bars: a.harmony.totalSixteenths / 16)
            }
        }
        }
        .opacity(doc.isGenerating ? 0.75 : 1)
        .padding(6)
        .frame(height: Self.chordLaneHeight + laneHeight * 3 + 24, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(red: 0.03, green: 0.035, blue: 0.04))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black, lineWidth: 2))
                .overlay(RoundedRectangle(cornerRadius: 6).inset(by: 2).stroke(Color.white.opacity(0.05), lineWidth: 1))
        )
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.09)))
    }
}

// MARK: - Channel strips

struct PartPanel: View {
    let controller: Controller
    let part: Part
    private var doc: GrooveDocument { controller.doc }

    var body: some View {
        let c = doc.control(part)
        HStack(alignment: .top, spacing: 0) {
            // The part's colour stripe, like a channel label.
            RoundedRectangle(cornerRadius: 2)
                .fill(HW.partColor(part))
                .frame(width: 4)
                .shadow(color: HW.partColor(part).opacity(0.6), radius: 3)
                .padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(part.title.uppercased())
                        .font(.system(size: 13, weight: .black).width(.expanded))
                        .foregroundStyle(HW.silk)
                    Spacer()
                    Silk("Take")
                    LCD {
                        Text(String(format: "%02d/%02d", c.history.index + 1, c.history.seeds.count))
                            .font(HW.lcdFont(12))
                    }
                }
                HStack(spacing: 5) {
                    Button { controller.send(.back(part)) } label: { Image(systemName: "backward.fill") }
                        .disabled(!c.history.canGoBack)
                        .help("Previous take")
                    Button { controller.send(.refresh(part)) } label: { Label("REFRESH", systemImage: "arrow.clockwise") }
                        .buttonStyle(KeyStyle(face: HW.cream, minWidth: 92, height: 34))
                        .help("A new take of this part only (\(PanelKeys.key(for: part).uppercased()))")
                    Button { controller.send(.forward(part)) } label: { Image(systemName: "forward.fill") }
                        .disabled(!c.history.canGoForward)
                        .help("Next take")
                    Spacer(minLength: 4)
                    toggle("LOCK", HW.ledAmber, "Lock: Refresh all skips this part", c.locked) { controller.send(.setLocked(part, $0)) }
                    toggle("MUTE", HW.ledRed, "Mute", c.muted) { controller.send(.setMuted(part, $0)) }
                    toggle("SOLO", HW.ledGreen, "Solo", c.soloed) { controller.send(.setSoloed(part, $0)) }
                }
                .buttonStyle(KeyStyle(minWidth: 28, height: 34))
                .font(.system(size: 9))
                HStack(spacing: 6) {
                    styleMenu
                    Spacer(minLength: 0)
                }
                Text(summary.uppercased())
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(HW.silk.opacity(0.55))
                    .lineLimit(2)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.06), lineWidth: 1))
        )
    }

    private func toggle(_ title: String, _ color: Color, _ help: String, _ on: Bool,
                        _ set: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) { Text(title) }
            .toggleStyle(LEDKeyStyle(color: color, minWidth: 44))
            .help(help)
    }

    @ViewBuilder private var styleMenu: some View {
        switch part {
        case .bass:
            Silk("Style")
            LCDMenu(selection: Binding(get: { doc.bassStyle }, set: { controller.send(.setBassStyle($0)) }),
                    label: (doc.bassStyle?.rawValue ?? "any").uppercased(), width: 150) {
                Text("Any").tag(BassStyle?.none)
                ForEach(BassStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(BassStyle?.some($0)) }
            }
        case .horns:
            Silk("Style")
            LCDMenu(selection: Binding(get: { doc.hornStyle }, set: { controller.send(.setHornStyle($0)) }),
                    label: doc.hornStyle.title.uppercased(), width: 150) {
                ForEach(HornStyle.allCases) { Text($0.title).tag($0) }
            }
        case .drums:
            Silk("Style")
            LCDMenu(selection: Binding(get: { doc.drumStyle }, set: { controller.send(.setDrumStyle($0)) }),
                    label: (doc.drumStyle?.title ?? "Any").uppercased(), width: 150) {
                Text("Any").tag(DrumStyle?.none)
                ForEach(DrumStyle.allCases, id: \.self) { Text($0.title).tag(DrumStyle?.some($0)) }
            }
        }
    }

    private var summary: String {
        guard let a = doc.arrangement else { return " " }
        switch part {
        case .bass:
            let fills = zip(a.bass.fillBars, a.bass.fills.compactMap { $0 })
                .map { "bar \($0 + 1) \($1.rawValue.replacingOccurrences(of: "_", with: " "))" }
            return "\(a.bass.style.rawValue) · fill \(fills.joined(separator: ", "))"
                + (a.bass.lateShifts > 0 ? " · laid back" : "")
        case .horns:
            let g = a.horns.genes
            return "\(HornStyle.allCases.first { $0.form == g.form }?.title ?? "Pads") · \(g.voicing.rawValue) voicing"
                + (g.emphasis ? " · lands with the bass" : "")
        case .drums:
            return "\(a.drums.style.title) · \(a.drums.accent.rawValue) hat accents"
                + (a.drums.fillBars.isEmpty ? "" : " · snare fill bar \(a.drums.fillBars.map { "\($0 + 1)" }.joined(separator: ", "))")
        }
    }
}

// MARK: - Lanes

struct ChordLane: View {
    let harmony: HarmonyGrid

    var body: some View {
        Canvas { ctx, size in
            let px = ArrangementView.pointsPerSixteenth
            for t in 0..<harmony.totalSixteenths where t == 0 || harmony.isChange(at: t) {
                let x = CGFloat(t) * px
                ctx.draw(Text(harmony.chord(at: t).symbol).font(HW.lcdFont(12)).foregroundStyle(HW.lcd),
                         at: CGPoint(x: x + 4, y: size.height / 2), anchor: .leading)
            }
            for bar in 0..<harmony.bars {
                ctx.draw(Text("\(bar + 1)").font(HW.lcdFont(9)).foregroundStyle(HW.lcd.opacity(0.4)),
                         at: CGPoint(x: CGFloat(bar * 16 + 16) * px - 4, y: size.height / 2), anchor: .trailing)
            }
        }
    }
}

struct PartLane: View {
    let arrangement: Arrangement
    let part: Part

    var body: some View {
        Canvas { ctx, size in
            let px = ArrangementView.pointsPerSixteenth
            drawGrid(ctx, size, bars: arrangement.harmony.bars, px: px)
            var ctx = ctx
            ctx.addFilter(.shadow(color: HW.partColor(part).opacity(0.8), radius: 3))
            switch part {
            case .bass: drawBass(ctx, size, px)
            case .horns: drawHorns(ctx, size, px)
            case .drums: drawDrums(ctx, size, px)
            }
        }
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize, bars: Int, px: CGFloat) {
        for t in 0...(bars * 16) where t % 4 == 0 {
            let x = CGFloat(t) * px
            let line = Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }
            ctx.stroke(line, with: .color(.white.opacity(t % 16 == 0 ? 0.22 : 0.06)), lineWidth: t % 16 == 0 ? 1 : 0.5)
        }
        // Alternate bars slightly lighter, like a sequencer's display.
        for bar in stride(from: 1, to: bars, by: 2) {
            ctx.fill(Path(CGRect(x: CGFloat(bar * 16) * px, y: 0, width: 16 * px, height: size.height)),
                     with: .color(.white.opacity(0.018)))
        }
    }

    /// Maps a pitch range onto the lane's height, low at the bottom.
    private func y(_ pitch: Int, in range: ClosedRange<Int>, _ size: CGSize) -> CGFloat {
        let span = CGFloat(range.upperBound - range.lowerBound)
        return size.height - 8 - CGFloat(pitch - range.lowerBound) / span * (size.height - 16)
    }

    private func drawBass(_ ctx: GraphicsContext, _ size: CGSize, _ px: CGFloat) {
        let range = 26...57
        for bar in arrangement.bass.fillBars {
            let r = CGRect(x: CGFloat(bar * 16 + 8) * px, y: 0, width: 8 * px, height: size.height)
            ctx.fill(Path(r), with: .color(HW.lcd.opacity(0.07)))
        }
        for n in arrangement.bass.notes {
            let x = CGFloat(n.time) * px
            if let p = n.pitch {
                let r = CGRect(x: x + 0.5, y: y(p, in: range, size) - 3, width: CGFloat(n.dur) * px - 1, height: 6)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(n.kind == .pop ? .white : HW.partColor(.bass)))
            } else {
                let c = CGPoint(x: x + px / 2, y: y(n.root, in: range, size))
                let cross = Path {
                    $0.move(to: CGPoint(x: c.x - 2.5, y: c.y - 2.5)); $0.addLine(to: CGPoint(x: c.x + 2.5, y: c.y + 2.5))
                    $0.move(to: CGPoint(x: c.x - 2.5, y: c.y + 2.5)); $0.addLine(to: CGPoint(x: c.x + 2.5, y: c.y - 2.5))
                }
                ctx.stroke(cross, with: .color(HW.partColor(.bass).opacity(0.5)), lineWidth: 1.2)
            }
        }
    }

    private func drawHorns(_ ctx: GraphicsContext, _ size: CGSize, _ px: CGFloat) {
        let range = 52...84
        for e in arrangement.horns.events {
            let x = CGFloat(e.time) * px
            let color: Color = e.kind == .stab ? HW.partColor(.horns) : HW.partColor(.horns).opacity(0.45)
            for p in e.pitches {
                let r = CGRect(x: x + 0.5, y: y(p, in: range, size) - 2.5, width: CGFloat(e.dur) * px - 1, height: 5)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(color))
            }
        }
    }

    private func drawDrums(_ ctx: GraphicsContext, _ size: CGSize, _ px: CGFloat) {
        let rows: [DrumHit] = [.openHat, .closedHat, .snare, .kick]
        let rowHeight = size.height / CGFloat(rows.count)
        for (i, hit) in rows.enumerated() {
            ctx.draw(Text(hit == .closedHat ? "hat" : hit == .openHat ? "open" : hit.rawValue).font(HW.lcdFont(8))
                        .foregroundStyle(HW.partColor(.drums).opacity(0.35)),
                     at: CGPoint(x: 3, y: rowHeight * (CGFloat(i) + 0.5)), anchor: .leading)
        }
        for n in arrangement.drums.notes {
            guard let row = rows.firstIndex(of: n.hit) else { continue }
            let d = 3 + CGFloat(n.velocity) / 127 * 5
            let c = CGPoint(x: CGFloat(n.time) * px + px / 2, y: rowHeight * (CGFloat(row) + 0.5))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)), with: .color(HW.partColor(.drums).opacity(0.4 + Double(n.velocity) / 127 * 0.6)))
        }
    }
}

/// Invisible markers, one per bar, that the display scrolls to.
private struct BarAnchors: View {
    let bars: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<bars, id: \.self) { bar in
                Color.clear.frame(width: ArrangementView.pointsPerBar).id(ArrangementView.barID(bar))
            }
        }
    }
}

/// Keeps the playhead on screen while playing by turning the display a page at a time, the
/// way a DAW's "catch playhead" does: when the playhead reaches the last visible bar the
/// view jumps on, keeping that bar in sight at the left as context.
struct PlayheadFollower: View {
    let player: Player
    let proxy: ScrollViewProxy
    let visibleWidth: CGFloat
    let bars: Int

    var body: some View {
        TimelineView(.animation(paused: !player.isPlaying)) { _ in
            let page = Self.pageStart(bar: Int(player.positionInSixteenths / 16), bars: bars,
                                      visibleBars: Int(visibleWidth / ArrangementView.pointsPerBar),
                                      playing: player.isPlaying)
            Color.clear
                .onChange(of: page, initial: true) { _, start in
                    guard let start else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(ArrangementView.barID(start), anchor: .leading)
                    }
                }
        }
        .allowsHitTesting(false)
    }

    /// The first bar to show for a playhead in `bar`, or nil when not playing (so the user
    /// can scroll freely).
    static func pageStart(bar: Int, bars: Int, visibleBars: Int, playing: Bool) -> Int? {
        guard playing, visibleBars > 0 else { return nil }
        if bars <= visibleBars { return 0 }
        let stride = max(1, visibleBars - 1)
        return min(bar / stride * stride, bars - 1)
    }
}

struct Playhead: View {
    let player: Player

    var body: some View {
        TimelineView(.animation(paused: !player.isPlaying)) { _ in
            let x = player.positionInSixteenths * ArrangementView.pointsPerSixteenth
            Rectangle()
                .fill(Color.white)
                .shadow(color: HW.lcd, radius: 4)
                .frame(width: 2)
                .offset(x: x)
                .opacity(player.isPlaying ? 1 : 0)
                .onChange(of: x) { player.tick() }
        }
        .allowsHitTesting(false)
    }
}
