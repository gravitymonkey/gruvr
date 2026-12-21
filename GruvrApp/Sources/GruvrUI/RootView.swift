import GruvrEngine
import SwiftUI

/// The whole window, laid out like a drum machine's top panel: the transport deck, the
/// chord pattern, then each part's channel strip beside its display lane.
public struct RootView: View {
    @State private var player: Player
    @State private var controller: Controller
    @Environment(\.undoManager) private var undoManager
    /// The local socket the MCP helper talks to (docs/mcp.md).
    @State private var link: LinkServer?
    private var doc: GrooveDocument { controller.doc }

    public init() {
        let player = Player()
        _player = State(initialValue: player)
        _controller = State(initialValue: Controller(doc: GrooveDocument(), transport: player))
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                TransportBar(controller: controller, player: player)
                ChordGridView(controller: controller)
                ArrangementView(controller: controller, player: player)
            }
            .padding(.horizontal, 16)
            .padding(.top, 30)       // clears the close and minimise buttons
            // A click on the bare panel ends any typing, so the keys and ⌘Z act on the panel.
            .background { Color.clear.contentShape(Rectangle()).onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) } }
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
        .onChange(of: undoManager, initial: true) { controller.undoManager = undoManager }
        .modifier(PanelKeys(controller: controller))
        .onAppear(perform: startLink)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            link?.stop()
        }
    }

    /// Starts taking requests from the MCP helper. If that fails (another copy of grüvr has
    /// the socket), the panel says so and everything else works as usual.
    private func startLink() {
        guard link == nil else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let handler = LinkHandler(controller: controller, appVersion: version,
                                  endEditing: { NSApp.keyWindow?.makeFirstResponder(nil) })
        let server = LinkServer { line in await handler.handle(line: line) }
        do {
            try server.start()
            link = server
        } catch {
            controller.announce("MCP off · \(error)")
        }
    }

    private func reload() {
        guard let a = doc.arrangement else { return }
        player.load(a, settings: doc.settings, audible: doc.isAudible)
    }
}

// MARK: - Transport

struct TransportBar: View {
    let controller: Controller
    let player: Player
    private var doc: GrooveDocument { controller.doc }
    @State private var variation = Variation.default
    @State private var swing = 0.0
    @State private var key = ""
    @State private var tempoText = ""
    @FocusState private var tempoFocused: Bool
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
                    Button { controller.send(player.isPlaying ? .stop : .play) } label: {
                        VStack(spacing: 3) {
                            LED(on: player.isPlaying, color: HW.ledGreen, size: 5)
                            Text(player.isPlaying ? "STOP" : "PLAY")
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(KeyStyle(face: HW.red, minWidth: 62, height: 34))
                    .disabled(doc.arrangement == nil)
                    .help("Play or stop (space)")

                    Toggle(isOn: Binding(get: { player.loop }, set: { controller.send(.setLoop($0)) })) { Text("LOOP") }
                        .toggleStyle(LEDKeyStyle(color: HW.ledAmber))
                }
            }

            PanelSection(title: "Tempo") {
                HStack(spacing: 6) {
                    LCD {
                        // Text, committed on Return or when focus leaves, so typing "120" sends
                        // one change rather than 1, 12 and 120.
                        TextField("", text: $tempoText)
                            .focused($tempoFocused)
                            .onSubmit { tempoFocused = false }
                            .onChange(of: tempoFocused) { if !tempoFocused { commitTempo() } }
                            .textFieldStyle(.plain)
                            .font(HW.lcdFont(22))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 50)
                    }
                    VStack(spacing: 3) {
                        Button { controller.send(.setTempo(min(240, doc.tempo + 1))) } label: { Image(systemName: "chevron.up") }
                        Button { controller.send(.setTempo(max(40, doc.tempo - 1))) } label: { Image(systemName: "chevron.down") }
                    }
                    .buttonStyle(KeyStyle(minWidth: 22, height: 14))
                    .font(.system(size: 7, weight: .bold))
                    Silk("BPM")
                }
            }

            PanelSection(title: "Swing") {
                HStack(spacing: 4) {
                    Knob(value: $swing, range: 0...0.5, defaultValue: 0, size: 32) { controller.send(.setSwing(swing)) }
                    LCD { Text("\(Int((swing * 100).rounded()))%").font(HW.lcdFont(13)).frame(width: 34) }
                }
            }

            PanelSection(title: "Bars") {
                LCDMenu(selection: Binding(get: { doc.bars }, set: { controller.send(.setBars($0)) }), label: String(format: "%02d", doc.bars)) {
                    ForEach(GrooveDocument.barChoices, id: \.self) { Text("\($0) bars").tag($0) }
                }
            }

            PanelSection(title: "Key") {
                LCDField(text: $key, prompt: "E MIN", size: 13) { controller.send(.setKey(key)) }
                    .frame(width: 74)
            }

            PanelSection(title: "Variation") {
                HStack(spacing: 2) {
                    Silk("Tight")
                    Knob(value: $variation, defaultValue: Variation.default, size: 32) { controller.send(.setVariation(variation)) }
                    Silk("Loose")
                }
            }
            .help("How far the parts stray from repeating the 4-bar riff. Double-click the knob to reset it.")

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 6) {
                if let message = exportError ?? controller.refusal ?? player.errorMessage {
                    LCD { Text(message).font(HW.lcdFont(10)).foregroundStyle(HW.ledRed) }
                } else if let notice = controller.notice {
                    LCD { Text(notice.text).font(HW.lcdFont(10)).foregroundStyle(HW.ledAmber).lineLimit(1) }
                        .frame(maxWidth: 420, alignment: .trailing)
                        .help(notice.text)
                }
                HStack(spacing: 8) {
                    VStack(spacing: 3) {
                        LED(on: doc.isGenerating, color: HW.ledAmber)
                        Silk("Busy")
                    }
                    Button { controller.send(.refreshAll) } label: {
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
        // Undo, or anything else that changes these, moves the knobs and field to match.
        .onChange(of: doc.variation, initial: true) { variation = doc.variation }
        .onChange(of: doc.swing, initial: true) { swing = doc.swing }
        .onChange(of: doc.key, initial: true) { key = doc.key }
        .onChange(of: doc.tempo, initial: true) { tempoText = Controller.number(doc.tempo) }
        // A notice from the MCP link stays up for a few seconds.
        .task(id: controller.notice?.serial) {
            guard let serial = controller.notice?.serial else { return }
            try? await Task.sleep(for: .seconds(6))
            controller.clearNotice(serial)
        }
    }
}

extension TransportBar {
    /// Sends the typed tempo; whatever happens, the field then shows the tempo in effect.
    private func commitTempo() {
        if let bpm = Double(tempoText.trimmingCharacters(in: .whitespaces)), bpm != doc.tempo {
            controller.send(.setTempo(bpm))
        }
        tempoText = Controller.number(doc.tempo)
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
    let controller: Controller
    private var doc: GrooveDocument { controller.doc }
    @State private var progression = ""
    @State private var progressionError: String?

    private let barsPerRow = 8

    var body: some View {
        PanelSection(title: "Chord pattern") {
            HStack(spacing: 8) {
                LCDField(text: $progression, prompt: "EM7 | A7 | EM7 A7 …", size: 13, alignment: .leading)
                    .onSubmit {
                        progressionError = controller.send(.setProgression(progression))?.reason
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
                                BarCells(controller: controller, bar: bar)
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }
        }
        .onAppear { progression = doc.progressionText }
        .onChange(of: doc.progressionText) { progression = doc.progressionText; progressionError = nil }
    }
}

/// One bar: a numbered LCD window with a segment per beat.
struct BarCells: View {
    let controller: Controller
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
                        BeatCell(controller: controller, index: bar * 4 + beat)
                    }
                }
            }
        }
    }
}

/// One beat. Commits on Return or when focus leaves, so typing "Cm7" doesn't regenerate at
/// every letter. Blank cells show the chord carried from before, dimmed. A chord the parser
/// can't read stays in the cell, marked red, and the notes don't change.
struct BeatCell: View {
    let controller: Controller
    let index: Int
    private var doc: GrooveDocument { controller.doc }
    @State private var text = ""
    @State private var refusal: String?
    @FocusState private var focused: Bool

    var body: some View {
        let error = refusal ?? doc.cellErrors[index]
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
            .onChange(of: doc.cell(index)) { text = doc.cell(index); refusal = nil }
    }

    private func commit() {
        let chord = text.trimmingCharacters(in: .whitespaces)
        if chord == doc.cell(index) { refusal = nil; return }
        refusal = controller.send(.setChord(bar: index / 4 + 1, beat: index % 4 + 1, chord: chord))?.reason
    }
}
