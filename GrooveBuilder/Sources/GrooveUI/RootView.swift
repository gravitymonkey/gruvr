import GrooveEngine
import SwiftUI

/// The whole window, laid out like a drum machine's top panel: the transport deck, the
/// chord pattern, then each part's channel strip beside its display lane.
public struct RootView: View {
    @State private var doc = GrooveDocument()
    @State private var player = Player()

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                TransportBar(doc: doc, player: player)
                ChordGridView(doc: doc)
                ArrangementView(doc: doc, player: player)
            }
            .padding(.horizontal, 16)
            .padding(.top, 30)       // clears the close and minimise buttons
            .padding(.bottom, 12)
            .frame(width: Enclosure.panel.width, height: Enclosure.panel.height, alignment: .top)
            .overlay(alignment: .bottomLeading) { Screw().padding(8) }
            .overlay(alignment: .bottomTrailing) { Screw().padding(8) }

            Chin().frame(height: Enclosure.chin - 14)
            Spacer(minLength: 0)
        }
        .overlay(alignment: .topTrailing) { Screw().padding(8) }
        .frame(width: Enclosure.size.width, height: Enclosure.size.height, alignment: .top)
        .background(Chassis())
        .clipShape(EnclosureShape())
        .overlay(EnclosureShape().stroke(Color.white.opacity(0.12), lineWidth: 1))
        .background(WindowConfigurator())
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .tint(HW.lcd)
        .onChange(of: doc.revision, initial: true) { reload() }
        .onChange(of: doc.controls) { player.updateMutes(doc.isAudible) }
    }

    private func reload() {
        guard let a = doc.arrangement else { return }
        player.load(a, settings: doc.settings, audible: doc.isAudible)
    }
}

// MARK: - Transport

struct TransportBar: View {
    @Bindable var doc: GrooveDocument
    @Bindable var player: Player
    @State private var variation = Variation.default
    @State private var swing = 0.0
    @State private var exportError: String?
    @AppStorage("exportPerPart") private var exportPerPart = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("grüvr")
                    .font(.system(size: 26, weight: .black).width(.expanded))
                    .foregroundStyle(HW.silk)
                Silk("Groove generation")
            }
            .padding(.trailing, 6)

            PanelSection(title: "Transport") {
                HStack(spacing: 8) {
                    Button { player.toggle() } label: {
                        VStack(spacing: 3) {
                            LED(on: player.isPlaying, color: HW.ledGreen, size: 5)
                            Text(player.isPlaying ? "STOP" : "PLAY")
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(KeyStyle(face: HW.red, minWidth: 62, height: 34))
                    .disabled(doc.arrangement == nil)
                    .keyboardShortcut(.space, modifiers: [])

                    Toggle(isOn: $player.loop) { Text("LOOP") }
                        .toggleStyle(LEDKeyStyle(color: HW.ledAmber))
                }
            }

            PanelSection(title: "Tempo") {
                HStack(spacing: 6) {
                    LCD {
                        TextField("", value: $doc.tempo, format: .number.precision(.fractionLength(0)))
                            .textFieldStyle(.plain)
                            .font(HW.lcdFont(22))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 50)
                    }
                    VStack(spacing: 3) {
                        Button { doc.tempo = min(240, doc.tempo + 1) } label: { Image(systemName: "chevron.up") }
                        Button { doc.tempo = max(40, doc.tempo - 1) } label: { Image(systemName: "chevron.down") }
                    }
                    .buttonStyle(KeyStyle(minWidth: 22, height: 14))
                    .font(.system(size: 7, weight: .bold))
                    Silk("BPM")
                }
            }

            PanelSection(title: "Swing") {
                HStack(spacing: 4) {
                    Knob(value: $swing, range: 0...0.5, defaultValue: 0, size: 32) { doc.swing = swing }
                    LCD { Text("\(Int((swing * 100).rounded()))%").font(HW.lcdFont(13)).frame(width: 34) }
                }
            }

            PanelSection(title: "Bars") {
                LCDMenu(selection: Binding(get: { doc.bars }, set: { doc.setBars($0) }), label: String(format: "%02d", doc.bars)) {
                    ForEach(GrooveDocument.barChoices, id: \.self) { Text("\($0) bars").tag($0) }
                }
            }

            PanelSection(title: "Key") {
                LCDField(text: $doc.key, prompt: "E MIN", size: 13).frame(width: 74)
            }

            PanelSection(title: "Variation") {
                HStack(spacing: 2) {
                    Silk("Tight")
                    Knob(value: $variation, defaultValue: Variation.default, size: 32) { doc.variation = variation }
                    Silk("Loose")
                }
            }
            .help("How far the parts stray from repeating the 4-bar riff. Double-click the knob to reset it.")

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 6) {
                if let message = exportError ?? player.errorMessage {
                    LCD { Text(message).font(HW.lcdFont(10)).foregroundStyle(HW.ledRed) }
                }
                HStack(spacing: 8) {
                    VStack(spacing: 3) {
                        LED(on: doc.isGenerating, color: HW.ledAmber)
                        Silk("Busy")
                    }
                    Button { doc.refreshAll() } label: {
                        Label("REFRESH ALL", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(KeyStyle(face: HW.cream, minWidth: 120, height: 40))
                    .help("New takes of every part that isn't locked")

                    Button {
                        guard let a = doc.arrangement else { return }
                        exportError = Export.run(a, bars: doc.bars, settings: doc.settings, perPart: exportPerPart)
                    } label: {
                        Label("EXPORT", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(KeyStyle(face: HW.cream, minWidth: 96, height: 40))
                    .disabled(doc.arrangement == nil)
                    .keyboardShortcut("e", modifiers: .command)
                    .help("Save the arrangement as a MIDI file (⌘E)")

                    Toggle(isOn: $exportPerPart) { Text("SPLIT") }
                        .toggleStyle(LEDKeyStyle(color: HW.ledAmber))
                        .help("Export one file per part: bass, horns and drums")
                }
            }
        }
        .onAppear {
            variation = doc.variation
            swing = doc.swing
        }
    }
}

/// Sixteen step lights, one per 16th of the bar, lit at the playhead.
struct StepLights: View {
    let player: Player

    var body: some View {
        TimelineView(.animation(paused: !player.isPlaying)) { _ in
            let step = player.isPlaying ? Int(player.positionInSixteenths) % 16 : -1
            HStack(spacing: 0) {
                ForEach(0..<16, id: \.self) { i in
                    LED(on: i == step, color: i % 4 == 0 ? HW.ledRed : HW.ledAmber, size: 6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(i / 4 % 2 == 0 ? Color.white.opacity(0.03) : .clear)
                }
            }
        }
    }
}

// MARK: - Chords

struct ChordGridView: View {
    let doc: GrooveDocument
    @State private var progression = ""
    @State private var progressionError: String?

    private let barsPerRow = 8

    var body: some View {
        PanelSection(title: "Chord pattern") {
            HStack(spacing: 8) {
                LCDField(text: $progression, prompt: "EM7 | A7 | EM7 A7 …", size: 13, alignment: .leading)
                    .onSubmit {
                        progressionError = doc.setProgression(progression)
                        if progressionError == nil { progression = doc.progressionText }
                    }
                    .help("Bars split by |. One chord fills the bar, two land on beats 1 and 3, four give each beat (. holds). A blank bar keeps the chord before it.")
                if let message = progressionError ?? doc.harmonyError {
                    HStack(spacing: 5) {
                        LED(on: true, color: HW.ledRed)
                        Text(message.uppercased()).font(HW.lcdFont(10)).foregroundStyle(HW.ledRed)
                    }
                }
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0..<(doc.bars + barsPerRow - 1) / barsPerRow, id: \.self) { row in
                    GridRow {
                        ForEach(0..<barsPerRow, id: \.self) { col in
                            let bar = row * barsPerRow + col
                            if bar < doc.bars {
                                BarCells(doc: doc, bar: bar)
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }
        }
        .onAppear { progression = doc.progressionText }
        .onChange(of: doc.bars) { progression = doc.progressionText }
    }
}

/// One bar: a numbered LCD window with a segment per beat.
struct BarCells: View {
    let doc: GrooveDocument
    let bar: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Silk(String(format: "Bar %02d", bar + 1))
            LCD(padding: 2) {
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { beat in
                        if beat > 0 {
                            Rectangle().fill(HW.lcd.opacity(0.15)).frame(width: 1, height: 16)
                        }
                        BeatCell(doc: doc, index: bar * 4 + beat)
                    }
                }
            }
        }
    }
}

/// One beat. Commits on Return or when focus leaves, so typing "Cm7" doesn't regenerate at
/// every letter. Blank cells show the chord carried from before, dimmed.
struct BeatCell: View {
    let doc: GrooveDocument
    let index: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let error = doc.cellErrors[index]
        let carried = doc.cell(index).isEmpty ? (doc.chordInEffect(at: index) ?? "") : ""
        TextField("", text: $text, prompt: Text(carried).foregroundStyle(HW.lcd.opacity(0.28)))
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: index % 4 == 0 ? .bold : .medium, design: .monospaced))
            .foregroundStyle(error != nil ? HW.ledRed : HW.lcd)
            .multilineTextAlignment(.center)
            .frame(minWidth: 26, maxWidth: .infinity, minHeight: 22)
            .background(focused ? HW.lcd.opacity(0.12) : .clear)
            .overlay(alignment: .bottom) {
                if error != nil { Rectangle().fill(HW.ledRed).frame(height: 1.5) }
            }
            .help(error ?? "Bar \(index / 4 + 1), beat \(index % 4 + 1)")
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { if !focused { commit() } }
            .onAppear { text = doc.cell(index) }
            .onChange(of: doc.cell(index)) { text = doc.cell(index) }
    }

    private func commit() {
        doc.setCell(index, to: text.trimmingCharacters(in: .whitespaces))
    }
}
