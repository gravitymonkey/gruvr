import Foundation
import GruvrEngine

/// A JSON value, for schemas and state reports built in code.
public indirect enum JSONValue: Equatable, Sendable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int(n)) } else { try c.encode(n) }
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    /// Sorted, indented JSON text.
    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data(), as: UTF8.self)
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral,
                     ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
    public init(stringLiteral s: String) { self = .string(s) }
    public init(arrayLiteral a: JSONValue...) { self = .array(a) }
    public init(dictionaryLiteral pairs: (String, JSONValue)...) { self = .object(Dictionary(uniqueKeysWithValues: pairs)) }
    public init(booleanLiteral b: Bool) { self = .bool(b) }
    public init(floatLiteral n: Double) { self = .number(n) }
    public init(integerLiteral n: Int) { self = .number(Double(n)) }
}

extension JSONValue {
    /// Checks this value against the parts of JSON Schema the command schemas use (type,
    /// enum, minimum, maximum, required, properties, additionalProperties, items, minItems,
    /// anyOf). Returns what's wrong, or nothing.
    public func violations(of schema: JSONValue, at path: String = "$") -> [String] {
        let value = self
        guard case .object(let s) = schema else { return ["\(path): schema isn't an object"] }
        var problems: [String] = []
        if case .array(let options)? = s["anyOf"] {
            if !options.contains(where: { value.violations(of: $0, at: path).isEmpty }) { problems.append("\(path): matches no anyOf option") }
        }
        if case .string(let type)? = s["type"] {
            let ok: Bool
            switch (type, value) {
            case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("number", .number): ok = true
            case ("integer", .number(let n)): ok = n == n.rounded()
            default: ok = false
            }
            if !ok { return problems + ["\(path): expected \(type)"] }
        }
        if case .array(let allowed)? = s["enum"], !allowed.contains(value) { problems.append("\(path): \(value) not in enum") }
        if case .number(let n) = value {
            if case .number(let min)? = s["minimum"], n < min { problems.append("\(path): below \(min)") }
            if case .number(let max)? = s["maximum"], n > max { problems.append("\(path): above \(max)") }
        }
        if case .object(let o) = value {
            let properties: [String: JSONValue]
            if case .object(let p)? = s["properties"] { properties = p } else { properties = [:] }
            if case .array(let required)? = s["required"] {
                for case .string(let name) in required where o[name] == nil { problems.append("\(path): missing \(name)") }
            }
            for (name, v) in o {
                if let p = properties[name] { problems += v.violations(of: p, at: "\(path).\(name)") }
                else if s["additionalProperties"] == .bool(false) { problems.append("\(path): unexpected \(name)") }
            }
        }
        if case .array(let items) = value {
            if case .number(let min)? = s["minItems"], Double(items.count) < min { problems.append("\(path): too few items") }
            if let itemSchema = s["items"] {
                for (i, item) in items.enumerated() { problems += item.violations(of: itemSchema, at: "\(path)[\(i)]") }
            }
        }
        return problems
    }
}

// MARK: - Command schemas

/// JSON Schemas for the commands (docs/command-layer.md, step 6), so an AI knows exactly
/// what it may send. Built from the same limits the controller checks, and tested against
/// every command's JSON, so the two can't drift apart.
public enum CommandSchema {
    /// One field a command can carry.
    public enum Field: String, CaseIterable, Sendable {
        case text, bar, beat, chord, bars, bpm, swing, variation, key, bassStyle, hornStyle, hornVoicing, drumStyle, part, on

        /// The field's JSON name. Swing and variation both use `amount`, styles use `style`.
        public var name: String {
            switch self {
            case .swing, .variation: "amount"
            case .bassStyle, .hornStyle, .drumStyle: "style"
            case .hornVoicing: "voicing"
            default: rawValue
            }
        }

        public var schema: JSONValue {
            switch self {
            case .text:
                return ["type": "string",
                        "description": .string("Bars split by |, e.g. \"Em7 | A7 | Em7 | A7 Bb7\". One chord fills the bar, two land on beats 1 and 3, four give each beat (. holds the chord before). A blank bar keeps the chord before it. The number of bars must be one of \(Self.barList), and sets the section's length.")]
            case .bar:
                return ["type": "integer", "minimum": 1, "maximum": .number(Double(Limits.bars.last!)),
                        "description": "The bar, counting from 1. Must be within the section's current length."]
            case .beat:
                return ["type": "integer", "minimum": 1, "maximum": 4, "description": "The beat in the bar, 1 to 4."]
            case .chord:
                return ["type": "string",
                        "description": "A chord symbol such as \"Cmaj7\", \"F#m7b5\", \"Bb7\" or \"G7#9\", or \"\" to clear the beat so the chord before carries on. Bar 1 beat 1 can't be cleared."]
            case .bars:
                return ["type": "integer", "enum": .array(Limits.bars.map { .number(Double($0)) }),
                        "description": "The section's length in bars. Longer keeps the chords and carries the last one on; shorter cuts the end."]
            case .bpm:
                return range(Limits.tempo, "Tempo in beats per minute. Changes playback and export only, not the notes.")
            case .swing:
                return range(Limits.swing, "Swing of the off-beat 16ths: 0 is straight, 0.5 the most. Changes playback and export only.")
            case .variation:
                return range(Limits.variation, "How far the parts stray from repeating their 4-bar riff: 0 tight, 1 loose. The default is \(NumberText.plain(Variation.default)).")
            case .key:
                return ["type": "string", "description": "The key's name for display, e.g. \"E MIN\". It doesn't change the notes; the chords do."]
            case .bassStyle:
                return ["type": "string", "enum": .array((["any"] + BassStyle.allCases.map(\.rawValue)).map(JSONValue.string)),
                        "description": "\"any\" lets each take pick. sparse: the fewest notes and the most space. finger: busier, few popped notes. slap: busy, with the most pops and ghost notes and the shortest notes, played on a slap bass sound. chromatic: the busiest, with the most chromatic approach notes."]
            case .hornStyle:
                return ["type": "string", "enum": .array(HornStyle.allCases.map { .string($0.rawValue) }),
                        "description": "\"any\" lets each take pick, and may also pick held chords throughout. stabs: short stabs. call: held chords in bars 1 and 3 of each 4, stabs in bars 2 and 4. punch: a held chord cut off by one stab between beat 3 and beat 4."]
            case .hornVoicing:
                return ["type": "string", "enum": .array((["any"] + HornVoicing.allCases.map(\.rawValue)).map(JSONValue.string)),
                        "description": "How the three horns stack each chord, for the whole part. \"any\" lets each take pick. All are tight, within about a 5th. close: the 3rd, 5th and 7th. cluster: the 7th, 9th and 3rd on minor chords; the 13th, 7th and 3rd on the others. close9: the 5th, 7th and 9th, with no 3rd. There are no wide voicings, and one chord can't have its own."]
            case .drumStyle:
                return ["type": "string", "enum": .array((["any"] + DrumStyle.allCases.map(\.rawValue)).map(JSONValue.string)),
                        "description": .string("\"any\" lets each take pick. " + DrumStyle.allCases.map { "\($0.rawValue): \($0.title)" }.joined(separator: ". ") + ".")]
            case .part:
                return ["type": "string", "enum": .array(Part.allCases.map { .string($0.rawValue) })]
            case .on:
                return ["type": "boolean"]
            }
        }

        private func range(_ r: ClosedRange<Double>, _ description: String) -> JSONValue {
            ["type": "number", "minimum": .number(r.lowerBound), "maximum": .number(r.upperBound), "description": .string(description)]
        }

        private static var barList: String { Limits.bars.map(String.init).joined(separator: ", ") }
    }

    /// The fields each command carries, besides `type`. All are required.
    public static func fields(_ kind: Command.Kind) -> [Field] {
        switch kind {
        case .setProgression: [.text]
        case .setChord: [.bar, .beat, .chord]
        case .setBars: [.bars]
        case .setTempo: [.bpm]
        case .setSwing: [.swing]
        case .setKey: [.key]
        case .setVariation: [.variation]
        case .setBassStyle: [.bassStyle]
        case .setHornStyle: [.hornStyle]
        case .setHornVoicing: [.hornVoicing]
        case .setDrumStyle: [.drumStyle]
        case .refresh, .back, .forward: [.part]
        case .setLocked, .setMuted, .setSoloed: [.part, .on]
        case .setLoop: [.on]
        case .refreshAll, .play, .stop: []
        }
    }

    /// What each command does, for the AI.
    public static func summary(_ kind: Command.Kind) -> String {
        switch kind {
        case .setProgression: "Replace all the chords, and set the length to match."
        case .setChord: "Set or clear the chord on one beat."
        case .setBars: "Change the section's length."
        case .setTempo: "Set the tempo."
        case .setSwing: "Set the swing."
        case .setKey: "Set the key's display name."
        case .setVariation: "Set how much the parts vary from their 4-bar riff."
        case .setBassStyle: "Set the bass style. Regenerates the bass from its current take."
        case .setHornStyle: "Set the horn style. Regenerates the horns from their current take."
        case .setHornVoicing: "Set the horn voicing. Keeps the current take's rhythm and changes its notes."
        case .setDrumStyle: "Set the drum style. Regenerates the drums from their current take."
        case .refresh: "A new take of one part, keeping the others. Horns and drums follow the bass, so a new bass take changes how they sit."
        case .refreshAll: "New takes of every part that isn't locked."
        case .back: "Go back to the part's previous take."
        case .forward: "Go forward to the part's next take."
        case .setLocked: "Lock or unlock a part. Refresh all skips a locked part."
        case .setMuted: "Mute or unmute a part in playback. Export still includes it."
        case .setSoloed: "Solo a part in playback, or stop soloing it."
        case .play: "Start playback."
        case .stop: "Stop playback."
        case .setLoop: "Turn looping playback on or off."
        }
    }

    /// The schema of one command: an object with its `type` and its fields.
    public static func schema(_ kind: Command.Kind) -> JSONValue {
        var properties: [String: JSONValue] = ["type": ["type": "string", "enum": [.string(kind.rawValue)]]]
        for field in fields(kind) { properties[field.name] = field.schema }
        return ["type": "object",
                "description": .string(summary(kind)),
                "properties": .object(properties),
                "required": .array((["type"] + fields(kind).map(\.name)).map(JSONValue.string)),
                "additionalProperties": false]
    }

    /// The input of one tool that applies a batch: `{"commands": [...]}`, any of the
    /// commands in order. The controller checks the whole batch first and applies all of it
    /// or none.
    public static var batch: JSONValue {
        ["type": "object",
         "properties": [
            "commands": ["type": "array", "minItems": 1,
                         "description": "Commands to apply in order, as one change: all are checked first, and if any is refused none is applied. One undo takes the whole batch back.",
                         "items": ["anyOf": .array(Command.Kind.allCases.map(schema))]],
         ],
         "required": ["commands"],
         "additionalProperties": false]
    }
}
