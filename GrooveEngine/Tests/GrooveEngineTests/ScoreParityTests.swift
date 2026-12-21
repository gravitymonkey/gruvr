import Foundation
import Testing
@testable import GrooveEngine

/// Lines built by the Python reference with Python's own features and score
/// (Tools/make_score_fixture.py). The Swift port must agree term by term.
struct ParityLine: Decodable {
    struct Shape: Decodable {
        let power_share: Double, main_density: Double, turnaround_notes: Int
        let ghosts_per_bar: Double, legato: Double
    }
    struct Harmony: Decodable {
        let root_share: Double, octave_jumps: Double, other_pcs: Double, stepwise: Double
        let dangle_per_bar: Double, lead_ins: Double, chord_changes: Bool
    }
    let style: BassStyle, fill: FillType, late_shifts: Int, early_shifts: Int
    let notes: [BassNote], score: Double, shape: Shape, harmony: Harmony, lhl: Double

    var line: BassLine {
        BassLine(bars: 4, style: style, fills: [fill], lateShifts: late_shifts, earlyShifts: early_shifts, notes: notes)
    }

    static let all: [ParityLine] = {
        let url = Bundle.module.url(forResource: "score_parity", withExtension: "json", subdirectory: "Resources")!
        return try! JSONDecoder().decode([ParityLine].self, from: Data(contentsOf: url))
    }()
}

@Suite struct ScoreParityTests {
    @Test func fixtureLoaded() {
        #expect(ParityLine.all.count > 300)
    }

    @Test func featuresMatchPython() {
        for (i, p) in ParityLine.all.enumerated() {
            let f = BassFeatures(p.line)
            let close = { (a: Double, b: Double) in abs(a - b) < 1e-9 }
            #expect(close(f.powerShare, p.shape.power_share), "line \(i) powerShare")
            #expect(close(f.mainDensity, p.shape.main_density), "line \(i) mainDensity")
            #expect(f.turnaroundNotes == Double(p.shape.turnaround_notes), "line \(i) turnaroundNotes")
            #expect(close(f.ghostsPerBar, p.shape.ghosts_per_bar), "line \(i) ghostsPerBar")
            #expect(close(f.meanPitchedDuration, p.shape.legato), "line \(i) legato")
            #expect(close(f.rootShare, p.harmony.root_share), "line \(i) rootShare")
            #expect(close(f.octaveJumps, p.harmony.octave_jumps), "line \(i) octaveJumps")
            #expect(close(f.otherPitchClasses, p.harmony.other_pcs), "line \(i) otherPcs")
            #expect(close(f.stepwise, p.harmony.stepwise), "line \(i) stepwise")
            #expect(close(f.danglePerBar, p.harmony.dangle_per_bar), "line \(i) dangle")
            #expect(close(f.leadIns, p.harmony.lead_ins), "line \(i) leadIns")
            #expect(f.hasChordChanges == p.harmony.chord_changes, "line \(i) chordChanges")
            #expect(close(f.lhl, p.lhl), "line \(i) lhl")
        }
    }

    @Test func scoreMatchesPython() {
        for (i, p) in ParityLine.all.enumerated() {
            // Python rounds its score to 3 decimals.
            #expect(abs(BassScoring.score(p.line) - p.score) <= 0.0005 + 1e-9, "line \(i)")
        }
    }
}
