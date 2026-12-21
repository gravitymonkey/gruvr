import Foundation
import GruvrEngine

let usage = """
gruvr: generate bass, horn and drum takes over a chord progression and write them as MIDI.

Usage: gruvr "<chords>" [options]

Chords: bars split by |, 4/4. A blank bar keeps the chord before it. One chord fills
the bar, two land on beats 1 and 3, four give each beat (. holds):
    "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7"

Options:
  --style S     bass style: any (default), sparse, finger, slap or chromatic
  --horns H     any (default), stabs, call, punch, pads, or off
  --voicing V   horn voicing: any (default), close, cluster or close9
  --drums D     take (default: varied each seed), standard (the tested defaults), or off
  --drum-style S  tight (default: the tested pattern), sixteenths, ghost_notes, half_time,
                four_on_the_floor, sparse, or any
  --seed N      first seed (default: random, printed so you can get the take back);
                all three parts use it
  --takes N     how many takes, one per seed from --seed up (default 1)
  --variation X 0 to 1: how far takes stray from repeating the 4-bar riff (default 0.2;
                1 is the full variety of the Python reference)
  --best        take the top-scoring line instead of sampling the top 10%
  --bpm N       tempo (default 100)
  --swing X     0 to 1: odd 16ths are delayed by X of a 16th (default 0)
  --loops N     times the section repeats in the file (default 2)
  --out PATH    .mid file, or a folder when --takes is over 1
                (default: gruvr-<seed>.mid, or gruvr-takes/)
  --quiet       don't print the takes
"""

struct Options {
    var chords = ""
    var style: BassStyle?
    var horns = true
    var hornForm: HornForm?
    var hornVoicing: HornVoicing?
    var drums = "take"
    var drumStyle: DrumStyle? = .tight
    var variation = Variation.default
    var seed: UInt64 = UInt64.random(in: 1...999_999)
    var takes = 1
    var best = false
    var bpm = 100.0
    var swing = 0.0
    var loops = 2
    var out: String?
    var quiet = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("gruvr: \(message)\n".utf8))
    exit(1)
}

func parse(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    func value(_ name: String) -> String {
        i += 1
        guard i < args.count else { fail("\(name) needs a value") }
        return args[i]
    }
    func number<T: LosslessStringConvertible>(_ name: String, _ type: T.Type) -> T {
        let v = value(name)
        guard let n = T(v) else { fail("\(name): “\(v)” isn't a number") }
        return n
    }
    while i < args.count {
        let a = args[i]
        switch a {
        case "-h", "--help": print(usage); exit(0)
        case "--style":
            let v = value(a).lowercased()
            if v == "any" { o.style = nil } else if let s = BassStyle(rawValue: v) { o.style = s } else {
                fail("unknown style “\(v)”: use any, sparse, finger, slap or chromatic")
            }
        case "--horns":
            switch value(a).lowercased() {
            case "any": o.hornForm = nil
            case "off": o.horns = false
            case "stabs": o.hornForm = .stabs
            case "call": o.hornForm = .call
            case "punch", "pad_punch": o.hornForm = .padPunch
            case "pads": o.hornForm = .pads
            case let v: fail("unknown horn form “\(v)”: use any, stabs, call, punch, pads or off")
            }
        case "--voicing":
            let v = value(a).lowercased()
            if v == "any" { o.hornVoicing = nil }
            else if let s = HornVoicing(rawValue: v) { o.hornVoicing = s }
            else { fail("--voicing: use any, " + HornVoicing.allCases.map(\.rawValue).joined(separator: ", ")) }
        case "--drums":
            o.drums = value(a).lowercased()
            guard ["take", "standard", "off"].contains(o.drums) else { fail("--drums: use take, standard or off") }
        case "--drum-style":
            let v = value(a).lowercased()
            if v == "any" { o.drumStyle = nil }
            else if let s = DrumStyle(rawValue: v) { o.drumStyle = s }
            else { fail("--drum-style: use any, " + DrumStyle.allCases.map(\.rawValue).joined(separator: ", ")) }
        case "--variation":
            o.variation = number(a, Double.self)
            guard (0...1).contains(o.variation) else { fail("--variation must be 0 to 1") }
        case "--seed": o.seed = number(a, UInt64.self)
        case "--takes": o.takes = number(a, Int.self)
        case "--best": o.best = true
        case "--bpm": o.bpm = number(a, Double.self)
        case "--swing": o.swing = number(a, Double.self)
        case "--loops": o.loops = number(a, Int.self)
        case "--out", "-o": o.out = value(a)
        case "--quiet", "-q": o.quiet = true
        default:
            if a.hasPrefix("-") { fail("unknown option \(a) (see --help)") }
            guard o.chords.isEmpty else { fail("give the chords as one quoted argument") }
            o.chords = a
        }
        i += 1
    }
    if o.chords.isEmpty { print(usage); exit(1) }
    guard (1...999).contains(o.takes) else { fail("--takes must be 1 to 999") }
    guard (20...300).contains(o.bpm) else { fail("--bpm must be 20 to 300") }
    guard (0...1).contains(o.swing) else { fail("--swing must be 0 to 1") }
    guard (1...64).contains(o.loops) else { fail("--loops must be 1 to 64") }
    return o
}

let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

func name(_ pitch: Int) -> String { "\(noteNames[pitch % 12])\(pitch / 12 - 1)" }

/// One row per bar, one 4-character cell per 16th: a note name where a note starts,
/// x for a ghost note, - while a note is held, . for silence.
func grid(_ line: BassLine, _ harmony: HarmonyGrid) -> String {
    var rows: [String] = []
    for bar in 0..<line.bars {
        var cells = Array(repeating: ".", count: 16)
        for n in line.notes where n.bar == bar {
            cells[n.slot] = n.kind == .ghost ? "x" : name(n.pitch!)
            for s in (n.slot + 1)..<min(16, n.slot + n.dur) where n.kind != .ghost { cells[s] = "-" }
        }
        var chords: [String] = []
        for slot in 0..<16 where slot == 0 || harmony.isChange(at: bar * 16 + slot) {
            chords.append(harmony.chord(bar: bar, slot: slot).symbol)
        }
        let beats = stride(from: 0, to: 16, by: 4).map { b in
            cells[b..<b + 4].map { $0.padding(toLength: 4, withPad: " ", startingAt: 0) }.joined()
        }
        let label = chords.joined(separator: " ").padding(toLength: 12, withPad: " ", startingAt: 0)
        rows.append(String(format: "%3d  ", bar + 1) + label + "| " + beats.joined(separator: "| ") + "|")
    }
    return rows.joined(separator: "\n")
}

/// The horn part on one line per bar: S where a stab hits, P where a held chord starts,
/// = while it's held.
func hornRow(_ part: HornPart) -> String {
    (0..<part.bars).map { bar in
        var cells = Array(repeating: ".", count: 16)
        for e in part.events where e.bar == bar {
            cells[e.slot] = e.kind == .stab ? "S" : "P"
            if e.kind == .pad { for s in (e.slot + 1)..<min(16, e.slot + e.dur) { cells[s] = "=" } }
        }
        let beats = stride(from: 0, to: 16, by: 4).map { cells[$0..<$0 + 4].joined() }
        return String(format: "%3d  ", bar + 1) + "".padding(toLength: 12, withPad: " ", startingAt: 0)
            + "| " + beats.joined(separator: " | ") + " |"
    }.joined(separator: "\n")
}

let o = parse(Array(CommandLine.arguments.dropFirst()))
let harmony: HarmonyGrid
do {
    harmony = try HarmonyGrid(text: o.chords)
} catch {
    fail("\(error)")
}

let settings = SongSettings(tempo: o.bpm, swing: o.swing)
let folder: URL? = o.takes > 1 ? URL(fileURLWithPath: o.out ?? "gruvr-takes", isDirectory: true) : nil
if let folder {
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
        fail("can't create \(folder.path): \(error.localizedDescription)")
    }
}

for k in 0..<o.takes {
    let seed = o.seed + UInt64(k)
    let take = BassGenerator.take(harmony: harmony, style: o.style, seed: seed, variation: o.variation, selection: o.best ? .best : .refresh)
    let line = take.line
    let horns = o.horns ? HornGenerator.part(harmony: harmony, bass: line, form: o.hornForm, voicing: o.hornVoicing,
                                                 variation: o.variation, seed: seed) : nil
    let drums: DrumPart? = switch o.drums {
    case "off": nil
    case "standard": DrumGenerator.standard(bass: line, style: o.drumStyle ?? .tight)
    default: DrumGenerator.take(bass: line, style: o.drumStyle, seed: seed)
    }
    let fileName = "gruvr-\(seed) \(line.style.rawValue).mid"
    let url = folder?.appendingPathComponent(String(format: "%02d ", k + 1) + fileName)
        ?? URL(fileURLWithPath: o.out ?? "gruvr-\(seed).mid")
    do {
        try MIDIWriter.write(SongMIDI.file(harmony: harmony, settings: settings, bass: line, horns: horns,
                                           drums: drums, loops: o.loops), to: url)
    } catch {
        fail("can't write \(url.path): \(error.localizedDescription)")
    }
    if !o.quiet {
        print("seed \(seed)  \(line.style.rawValue)  score \(String(format: "%.2f", take.score))  "
            + "fills " + zip(line.fillBars, line.fills.compactMap { $0 }).map { "bar \($0 + 1) \($1.rawValue)" }
                .joined(separator: ", ") + "  late shifts \(line.lateShifts)")
        print(grid(line, harmony))
        if let horns {
            let g = horns.genes
            print("horns: \(g.form.rawValue), \(g.voicing.rawValue) voicing, turnaround \(g.turnaround.rawValue)"
                + "\(g.swell && g.form != .stabs ? ", swells" : "")  (\(String(format: "%.2f", horns.stabsPerBar)) stabs/bar)")
            print(hornRow(horns))
        }
        if let drums {
            let fills = drums.fillBars.map { "\($0 + 1)" }.joined(separator: ", ")
            print("drums: \(drums.style.title), \(drums.accent.rawValue) hat accents" + (fills.isEmpty ? "" : ", snare fill in bar \(fills)"))
        }
        print("→ \(url.path)\n")
    }
}
