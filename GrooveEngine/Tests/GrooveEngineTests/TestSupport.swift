@testable import GrooveEngine

/// The reference's 4-bar progressions (`PROGRESSIONS` in funkbass.py), with its weights:
/// one-chord vamps 0.3, the rest 1.0 (`PROG_W`).
enum Progressions {
    static let all: [[String]] = [
        ["E7", "E7", "E7", "E7"], ["Am7", "Am7", "Am7", "Am7"], ["Em7", "A7", "Em7", "A7"],
        ["Dm7", "Dm7", "G7", "G7"], ["Gm7", "C7", "Gm7", "C7"], ["F#m7", "F#m7", "B7", "B7"],
        ["Cm7", "F7", "Cm7", "F7"], ["E7", "A7", "E7", "B7"], ["Bbm7", "Bbm7", "Bbm7", "Bbm7"],
        ["G7", "G7", "F7", "F7"], ["Am7", "D7", "Am7", "D7"], ["E7", "E7", "A7", "B7"],
        ["Cm7", "Fm7", "Cm7", "Bb7"], ["Em7", "A7", "Dm7", "G7"],
    ]
    static let weights: [Double] = all.map { Set($0).count == 1 ? 0.3 : 1.0 }
    static let grids: [HarmonyGrid] = all.map(grid)

    static func grid(_ bars: [String]) -> HarmonyGrid {
        try! HarmonyGrid(barChords: bars.map { try! ChordParser.parse($0) })
    }

    static func grid(beats: [String?], bars: Int = 4) -> HarmonyGrid {
        try! HarmonyGrid(bars: bars, beats: beats.map { $0.map { try! ChordParser.parse($0) } })
    }
}
