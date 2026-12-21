import Foundation
import GruvrEngine
import Testing
@testable import GruvrUI

/// Checks a JSON value against the parts of JSON Schema the command schemas use. Returns
/// what's wrong, or nothing.
func violations(_ value: JSONValue, _ schema: JSONValue, at path: String = "$") -> [String] {
    guard case .object(let s) = schema else { return ["\(path): schema isn't an object"] }
    var problems: [String] = []
    if case .array(let options)? = s["anyOf"] {
        if !options.contains(where: { violations(value, $0, at: path).isEmpty }) { problems.append("\(path): matches no anyOf option") }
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
            if let p = properties[name] { problems += violations(v, p, at: "\(path).\(name)") }
            else if s["additionalProperties"] == .bool(false) { problems.append("\(path): unexpected \(name)") }
        }
    }
    if case .array(let items) = value {
        if case .number(let min)? = s["minItems"], Double(items.count) < min { problems.append("\(path): too few items") }
        if let itemSchema = s["items"] {
            for (i, item) in items.enumerated() { problems += violations(item, itemSchema, at: "\(path)[\(i)]") }
        }
    }
    return problems
}

private func json(_ command: Command) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(command))
}

@Suite struct SchemaTests {
    @Test(arguments: pinned.indices)
    func everyCommandMatchesItsOwnSchemaAndNoOther(i: Int) throws {
        let command = pinned[i].0
        let value = try json(command)
        #expect(violations(value, CommandSchema.schema(command.kind)) == [])
        for other in Command.Kind.allCases where other != command.kind {
            #expect(!violations(value, CommandSchema.schema(other)).isEmpty, "\(command.kind) also matches \(other)")
        }
    }

    @Test func aBatchOfEveryCommandMatchesTheToolSchema() throws {
        let batch: JSONValue = ["commands": .array(try pinned.map { try json($0.0) })]
        #expect(violations(batch, CommandSchema.batch) == [])
        #expect(!violations(["commands": []], CommandSchema.batch).isEmpty)
        #expect(!violations(["commands": [["type": "make_it_funky"]]], CommandSchema.batch).isEmpty)
        #expect(!violations(["commands": [["type": "set_tempo", "bpm": 92, "feel": "loose"]]], CommandSchema.batch).isEmpty)
    }

    @Test func theSchemaFieldsAreExactlyTheEncodedFields() throws {
        for (command, _) in pinned {
            guard case .object(let o) = try json(command) else { Issue.record("not an object"); continue }
            #expect(Set(o.keys) == Set(["type"] + CommandSchema.fields(command.kind).map(\.name)), "\(command.kind)")
        }
    }

    @Test func everyStyleTheSchemaAllowsDecodes() throws {
        for (kind, field) in [(Command.Kind.setBassStyle, CommandSchema.Field.bassStyle), (.setHornStyle, .hornStyle), (.setDrumStyle, .drumStyle)] {
            guard case .object(let s) = field.schema, case .array(let names)? = s["enum"] else { Issue.record("no enum"); continue }
            for case .string(let name) in names {
                let data = try JSONEncoder().encode(JSONValue.object(["type": .string(kind.rawValue), "style": .string(name)]))
                #expect(throws: Never.self) { try JSONDecoder().decode(Command.self, from: data) }
            }
            #expect(names.count == (kind == .setHornStyle ? HornStyle.allCases.count
                                    : kind == .setBassStyle ? BassStyle.allCases.count + 1 : DrumStyle.allCases.count + 1))
        }
    }

    /// The schema and the controller agree on every limit: what one refuses, so does the other.
    @MainActor @Test(arguments: [
        (Command.setTempo(40), true), (.setTempo(240), true), (.setTempo(39.5), false), (.setTempo(240.5), false),
        (.setSwing(0), true), (.setSwing(0.5), true), (.setSwing(-0.01), false), (.setSwing(0.51), false),
        (.setVariation(0), true), (.setVariation(1), true), (.setVariation(1.01), false),
        (.setBars(4), true), (.setBars(32), true), (.setBars(6), false), (.setBars(36), false),
        (.setChord(bar: 1, beat: 4, chord: "D9"), true), (.setChord(bar: 1, beat: 5, chord: "D9"), false),
        (.setChord(bar: 0, beat: 1, chord: "D9"), false),
    ])
    func schemaAndControllerAgree(command: Command, valid: Bool) throws {
        let schemaOK = violations(try json(command), CommandSchema.schema(command.kind)).isEmpty
        let controller = Controller(doc: GrooveDocument(), transport: FakeTransport())
        let controllerOK = (try? controller.perform(command)) != nil
        #expect(schemaOK == valid)
        #expect(controllerOK == valid)
    }

    @Test func theToolSchemaIsPlainJSON() throws {
        let text = CommandSchema.batch.text
        let back = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(back == CommandSchema.batch)
        for kind in Command.Kind.allCases { #expect(text.contains("\"\(kind.rawValue)\"")) }
    }
}

@MainActor @Suite struct StateReportTests {
    private func make() -> Controller {
        var next: UInt64 = 0
        return Controller(doc: GrooveDocument(seeds: { next += 1; return next }), transport: FakeTransport())
    }

    @Test func reportsTheStartingState() async {
        let c = make()
        await c.doc.settle()
        let r = c.stateReport
        #expect(r.tempo == 100 && r.swing == 0 && r.key == "" && r.variation == Variation.default)
        #expect(r.bars == 8 && r.chords == "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7")
        #expect(r.chordProblems == [])
        #expect(Set(r.parts.keys) == ["bass", "horns", "drums"])
        #expect(r.parts["bass"]?.style == "any" && r.parts["horns"]?.style == "any")
        #expect(r.parts["drums"]?.take == 1 && r.parts["drums"]?.takes == 1)
        #expect(r.parts.values.allSatisfy { $0.summary != nil })
        #expect(!r.playing && r.loop && r.lastChange == nil)
    }

    @Test func valuesReadBackAsCommands() async throws {
        let c = make()
        try c.perform([.setDrumStyle(.halfTime), .setSwing(0.2), .refresh(.horns), .back(.horns),
                       .setMuted(.bass, true), .setLoop(false), .play])
        await c.doc.settle()
        let r = c.stateReport
        // The style reads as the name a command takes, so an AI can send it back unchanged.
        #expect(r.parts["drums"]?.style == "half_time")
        #expect(try JSONDecoder().decode(Command.self, from: Data(#"{"type":"set_drum_style","style":"\#(r.parts["drums"]!.style)"}"#.utf8))
                == .setDrumStyle(.halfTime))
        #expect(r.swing == 0.2)
        #expect(r.parts["horns"]?.take == 1 && r.parts["horns"]?.takes == 2)
        #expect(r.parts["bass"]?.muted == true)
        #expect(r.playing && !r.loop)
        #expect(r.lastChange == "5 Changes")
        #expect(r.parts["drums"]?.summary?.hasPrefix("Half-time") == true)
    }

    @Test func chordProblemsAreReported() throws {
        let c = make()
        var state = c.doc.state
        state.cells[6] = "Hm7"
        try c.doc.restore(state)
        #expect(c.stateReport.chordProblems.count == 1)
        #expect(c.stateReport.chordProblems.first?.hasPrefix("Bar 2 beat 3: ") == true)
    }

    @Test func stateJSONIsSortedAndDecodes() async throws {
        let c = make()
        await c.doc.settle()
        let text = c.stateJSON()
        #expect(try JSONDecoder().decode(StateReport.self, from: Data(text.utf8)) == c.stateReport)
        let bars = try #require(text.range(of: "\"bars\""))
        let tempo = try #require(text.range(of: "\"tempo\""))
        #expect(bars.lowerBound < tempo.lowerBound)
    }
}
