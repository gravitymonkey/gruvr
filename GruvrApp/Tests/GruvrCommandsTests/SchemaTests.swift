import Foundation
import GruvrCommands
import GruvrEngine
import Testing

private func json(_ command: Command) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(command))
}

@Suite struct SchemaTests {
    @Test(arguments: pinned.indices)
    func everyCommandMatchesItsOwnSchemaAndNoOther(i: Int) throws {
        let command = pinned[i].0
        let value = try json(command)
        #expect(value.violations(of: CommandSchema.schema(command.kind)) == [])
        for other in Command.Kind.allCases where other != command.kind {
            #expect(!value.violations(of: CommandSchema.schema(other)).isEmpty, "\(command.kind) also matches \(other)")
        }
    }

    @Test func aBatchOfEveryCommandMatchesTheToolSchema() throws {
        let batch: JSONValue = ["commands": .array(try pinned.map { try json($0.0) })]
        #expect(batch.violations(of: CommandSchema.batch) == [])
        let empty: JSONValue = ["commands": []]
        let unknown: JSONValue = ["commands": [["type": "make_it_funky"]]]
        let extraField: JSONValue = ["commands": [["type": "set_tempo", "bpm": 92, "feel": "loose"]]]
        for bad in [empty, unknown, extraField] { #expect(!bad.violations(of: CommandSchema.batch).isEmpty) }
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

    @Test func everyVoicingTheSchemaAllowsDecodes() throws {
        guard case .object(let s) = CommandSchema.Field.hornVoicing.schema, case .array(let names)? = s["enum"] else { Issue.record("no enum"); return }
        #expect(names.count == HornVoicing.allCases.count + 1)
        for name in names {
            let data = try JSONEncoder().encode(JSONValue.object(["type": "set_horn_voicing", "voicing": name]))
            #expect(throws: Never.self) { try JSONDecoder().decode(Command.self, from: data) }
        }
    }

    @Test func theToolSchemaIsPlainJSON() throws {
        let text = CommandSchema.batch.text
        let back = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(back == CommandSchema.batch)
        for kind in Command.Kind.allCases { #expect(text.contains("\"\(kind.rawValue)\"")) }
    }
}
