import Foundation
import GruvrEngine

/// One change a person can make in grüvr (docs/command-layer.md). The panel's controls send
/// these, and so can anything else that drives the app, such as an AI. Bars and beats count
/// from 1, as on the panel.
public enum Command: Equatable, Sendable {
    // Chords
    case setProgression(String)
    case setChord(bar: Int, beat: Int, chord: String)
    case setBars(Int)
    // Song
    case setTempo(Double)
    case setSwing(Double)
    case setKey(String)
    case setVariation(Double)
    // Styles: nil means Any.
    case setBassStyle(BassStyle?)
    case setHornStyle(HornStyle)
    case setHornVoicing(HornVoicing?)
    case setDrumStyle(DrumStyle?)
    // Takes
    case refresh(Part)
    case refreshAll
    case back(Part)
    case forward(Part)
    // Mixer
    case setLocked(Part, Bool)
    case setMuted(Part, Bool)
    case setSoloed(Part, Bool)
    // Transport
    case play
    case stop
    case setLoop(Bool)

    /// Which command this is, by its JSON `type` name.
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case setProgression = "set_progression"
        case setChord = "set_chord"
        case setBars = "set_bars"
        case setTempo = "set_tempo"
        case setSwing = "set_swing"
        case setKey = "set_key"
        case setVariation = "set_variation"
        case setBassStyle = "set_bass_style"
        case setHornStyle = "set_horn_style"
        case setHornVoicing = "set_horn_voicing"
        case setDrumStyle = "set_drum_style"
        case refresh
        case refreshAll = "refresh_all"
        case back
        case forward
        case setLocked = "set_locked"
        case setMuted = "set_muted"
        case setSoloed = "set_soloed"
        case play
        case stop
        case setLoop = "set_loop"
    }

    public var kind: Kind {
        switch self {
        case .setProgression: .setProgression
        case .setChord: .setChord
        case .setBars: .setBars
        case .setTempo: .setTempo
        case .setSwing: .setSwing
        case .setKey: .setKey
        case .setVariation: .setVariation
        case .setBassStyle: .setBassStyle
        case .setHornStyle: .setHornStyle
        case .setHornVoicing: .setHornVoicing
        case .setDrumStyle: .setDrumStyle
        case .refresh: .refresh
        case .refreshAll: .refreshAll
        case .back: .back
        case .forward: .forward
        case .setLocked: .setLocked
        case .setMuted: .setMuted
        case .setSoloed: .setSoloed
        case .play: .play
        case .stop: .stop
        case .setLoop: .setLoop
        }
    }
}

extension Command {
    /// Play, stop and loop: they drive playback, not the document, so undo skips them.
    public var isTransport: Bool {
        switch self {
        case .play, .stop, .setLoop: true
        default: false
        }
    }
}

// MARK: - JSON

/// Commands are flat JSON objects named by `type`, e.g. `{"type": "set_tempo", "bpm": 92}`
/// or `{"type": "set_muted", "part": "horns", "on": true}`. Styles are their names, with
/// `"any"` for Any. These names are a contract (an AI's tool calls and saved files rely on
/// them), so CommandTests pins every one.
extension Command: Codable {
    enum Key: String, CodingKey {
        case type, text, bar, beat, chord, bars, bpm, amount, key, style, voicing, part, on
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let name = try c.decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: name) else {
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c,
                debugDescription: "Unknown command “\(name)”. Known: \(Kind.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        func part() throws -> Part { try c.decode(Part.self, forKey: .part) }
        func on() throws -> Bool { try c.decode(Bool.self, forKey: .on) }
        func style<S: RawRepresentable & CaseIterable>(_: S.Type, orAny: Bool = false, key: Key = .style) throws -> S where S.RawValue == String {
            let raw = try c.decode(String.self, forKey: key)
            guard let s = S(rawValue: raw) else {
                let known = (orAny ? ["any"] : []) + S.allCases.map(\.rawValue)
                throw DecodingError.dataCorruptedError(forKey: key, in: c,
                                                       debugDescription: "Unknown \(key.rawValue) “\(raw)”. Known: \(known.joined(separator: ", "))")
            }
            return s
        }
        func optionalStyle<S: RawRepresentable & CaseIterable>(_ t: S.Type, key: Key = .style) throws -> S? where S.RawValue == String {
            try c.decode(String.self, forKey: key) == "any" ? nil : style(t, orAny: true, key: key)
        }

        switch kind {
        case .setProgression: self = .setProgression(try c.decode(String.self, forKey: .text))
        case .setChord: self = .setChord(bar: try c.decode(Int.self, forKey: .bar),
                                         beat: try c.decode(Int.self, forKey: .beat),
                                         chord: try c.decode(String.self, forKey: .chord))
        case .setBars: self = .setBars(try c.decode(Int.self, forKey: .bars))
        case .setTempo: self = .setTempo(try c.decode(Double.self, forKey: .bpm))
        case .setSwing: self = .setSwing(try c.decode(Double.self, forKey: .amount))
        case .setKey: self = .setKey(try c.decode(String.self, forKey: .key))
        case .setVariation: self = .setVariation(try c.decode(Double.self, forKey: .amount))
        case .setBassStyle: self = .setBassStyle(try optionalStyle(BassStyle.self))
        case .setHornStyle: self = .setHornStyle(try style(HornStyle.self))
        case .setHornVoicing: self = .setHornVoicing(try optionalStyle(HornVoicing.self, key: .voicing))
        case .setDrumStyle: self = .setDrumStyle(try optionalStyle(DrumStyle.self))
        case .refresh: self = .refresh(try part())
        case .refreshAll: self = .refreshAll
        case .back: self = .back(try part())
        case .forward: self = .forward(try part())
        case .setLocked: self = .setLocked(try part(), try on())
        case .setMuted: self = .setMuted(try part(), try on())
        case .setSoloed: self = .setSoloed(try part(), try on())
        case .play: self = .play
        case .stop: self = .stop
        case .setLoop: self = .setLoop(try on())
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(kind.rawValue, forKey: .type)
        switch self {
        case .setProgression(let text): try c.encode(text, forKey: .text)
        case .setChord(let bar, let beat, let chord):
            try c.encode(bar, forKey: .bar)
            try c.encode(beat, forKey: .beat)
            try c.encode(chord, forKey: .chord)
        case .setBars(let n): try c.encode(n, forKey: .bars)
        case .setTempo(let bpm): try c.encode(bpm, forKey: .bpm)
        case .setSwing(let x), .setVariation(let x): try c.encode(x, forKey: .amount)
        case .setKey(let key): try c.encode(key, forKey: .key)
        case .setBassStyle(let s): try c.encode(s?.rawValue ?? "any", forKey: .style)
        case .setHornStyle(let s): try c.encode(s.rawValue, forKey: .style)
        case .setHornVoicing(let v): try c.encode(v?.rawValue ?? "any", forKey: .voicing)
        case .setDrumStyle(let s): try c.encode(s?.rawValue ?? "any", forKey: .style)
        case .refresh(let p), .back(let p), .forward(let p): try c.encode(p, forKey: .part)
        case .setLocked(let p, let on), .setMuted(let p, let on), .setSoloed(let p, let on):
            try c.encode(p, forKey: .part)
            try c.encode(on, forKey: .on)
        case .setLoop(let on): try c.encode(on, forKey: .on)
        case .refreshAll, .play, .stop: break
        }
    }
}
