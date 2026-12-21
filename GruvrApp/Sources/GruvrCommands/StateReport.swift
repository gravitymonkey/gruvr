import Foundation

/// The current state for an AI to read alongside a request (docs/command-layer.md, step
/// 6). Values use the same names and units as the commands, so what it reads here is what
/// it can send back: `swing` 0–0.5, styles as `"half_time"` or `"any"`.
public struct StateReport: Codable, Equatable, Sendable {
    public struct PartState: Codable, Equatable, Sendable {
        /// As in `set_bass_style` and the others; `"any"` lets each take pick.
        public var style: String
        /// The horns' setting, as in `set_horn_voicing`; nil for the other parts.
        public var voicing: String?
        /// Which take is current, from 1, of how many.
        public var take: Int
        public var takes: Int
        public var locked: Bool
        public var muted: Bool
        public var soloed: Bool
        /// How the current take came out; nil while there are no notes.
        public var summary: String?

        public init(style: String, voicing: String? = nil, take: Int, takes: Int, locked: Bool, muted: Bool, soloed: Bool, summary: String?) {
            self.style = style; self.voicing = voicing; self.take = take; self.takes = takes
            self.locked = locked; self.muted = muted; self.soloed = soloed; self.summary = summary
        }
    }

    public var tempo: Double
    public var swing: Double
    public var key: String
    public var variation: Double
    public var bars: Int
    /// The chords as `set_progression` text, e.g. "Em7 | A7 | Em7 | A7 Bb7".
    public var chords: String
    /// What's wrong with the chords, if anything; while there is, the notes are the last
    /// ones that worked.
    public var chordProblems: [String]
    public var parts: [String: PartState]
    public var playing: Bool
    public var loop: Bool
    /// What ⌘Z would take back, e.g. "Tempo 100 → 92 BPM".
    public var lastChange: String?

    public init(tempo: Double, swing: Double, key: String, variation: Double, bars: Int, chords: String,
                chordProblems: [String], parts: [String: PartState], playing: Bool, loop: Bool, lastChange: String?) {
        self.tempo = tempo; self.swing = swing; self.key = key; self.variation = variation
        self.bars = bars; self.chords = chords; self.chordProblems = chordProblems; self.parts = parts
        self.playing = playing; self.loop = loop; self.lastChange = lastChange
    }
}
