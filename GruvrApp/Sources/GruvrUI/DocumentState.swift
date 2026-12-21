import Foundation
import GruvrCommands
import GruvrEngine

/// Everything a song's notes and sound depend on: settings, chords, styles and every part's
/// takes and mixer switches (docs/command-layer.md). Takes are seeds, so restoring a state
/// brings back exactly the same notes. Undo stores these, and as JSON it's what anything
/// driving grüvr (such as an AI) reads as "the current song".
public struct DocumentState: Equatable, Codable, Sendable {
    public var tempo: Double
    public var swing: Double
    public var key: String
    public var variation: Double
    public var bars: Int
    /// One per beat, `bars * 4`; blank keeps the chord before.
    public var cells: [String]
    /// nil is Any.
    public var bassStyle: BassStyle?
    public var hornStyle: HornStyle
    /// nil is Any.
    public var hornVoicing: HornVoicing?
    /// nil is Any.
    public var drumStyle: DrumStyle?
    public var controls: [Part: PartControls]
}

/// Why a state can't be restored. The document is left unchanged.
public enum DocumentStateError: Error, Equatable, CustomStringConvertible {
    case bars(Int)
    case cellCount(expected: Int, got: Int)
    case missingPart(Part)
    case takeIndex(Part)

    public var description: String {
        switch self {
        case .bars(let n):
            "\(n) bars isn't a section length; use one of \(GrooveDocument.barChoices.map(String.init).joined(separator: ", "))"
        case .cellCount(let expected, let got): "Expected \(expected) beat cells, got \(got)"
        case .missingPart(let p): "No controls for \(p.title.lowercased())"
        case .takeIndex(let p): "The \(p.title.lowercased()) take history points past its takes"
        }
    }
}

/// Parts key the controls in JSON as an object: `{"bass": {...}, "horns": {...}}`.

extension GrooveDocument {
    /// The current state.
    public var state: DocumentState {
        DocumentState(tempo: tempo, swing: swing, key: key, variation: variation, bars: bars, cells: cells,
                      bassStyle: bassStyle, hornStyle: hornStyle, hornVoicing: hornVoicing, drumStyle: drumStyle, controls: controls)
    }

    /// Puts the document back to `state` and regenerates once. A state that doesn't hang
    /// together (wrong cell count, a take index past its takes) is refused and nothing
    /// changes.
    public func restore(_ s: DocumentState) throws(DocumentStateError) {
        guard Self.barChoices.contains(s.bars) else { throw .bars(s.bars) }
        guard s.cells.count == s.bars * 4 else { throw .cellCount(expected: s.bars * 4, got: s.cells.count) }
        for part in Part.allCases {
            guard let c = s.controls[part] else { throw .missingPart(part) }
            guard c.history.seeds.indices.contains(c.history.index) else { throw .takeIndex(part) }
        }
        holdingGeneration {
            tempo = s.tempo
            swing = s.swing
            key = s.key
            variation = s.variation
            bassStyle = s.bassStyle
            hornStyle = s.hornStyle
            hornVoicing = s.hornVoicing
            drumStyle = s.drumStyle
            replaceChordsAndControls(bars: s.bars, cells: s.cells, controls: s.controls)
        }
    }
}
