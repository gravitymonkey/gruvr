import Foundation
import Testing
@testable import GrooveEngine

/// Statistics of the Swift generator against the Python reference (SPEC §7): the top
/// quarter of scored candidates must match `targets.bass` in fixtures/calibration.json,
/// medians within ±15%.
@Suite struct CalibrationTests {
    struct Spread: Decodable { let p10: Double, median: Double, p90: Double }
    struct Targets: Decodable {
        let pitched_notes_per_bar_before_turnaround: Spread
        let ghost_notes_per_bar: Spread
        let mean_note_length_16ths: Spread
        let turnaround_notes: Spread
        let syncopation_lhl_per_bar: Spread
        let root_or_fifth_share: Spread
        let stepwise_share: Spread
        let octave_jump_share: Spread
        let share_with_late_shifts: Double
        let share_with_note_on_beat_2: Double
        let style_mix: [String: Double]
    }
    struct File: Decodable {
        struct T: Decodable { let bass: Targets }
        let targets: T
        let bass_all_candidates: Targets
    }

    static let file: File = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("fixtures/calibration.json")
        return try! JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }()

    /// 12,000 candidates over the reference progressions, top quarter after scoring.
    /// Shares like "note on beat 2" (~0.12) need the size: at 1,200 lines a ±15% band is only
    /// about two standard errors, and Python itself ranges 0.105-0.136 across seeds.
    static let (all, top): ([BassLine], [BassLine]) = {
        var rng = SeededRNG(seed: 20_261_220)
        var scored: [(BassLine, Double)] = []
        for _ in 0..<12_000 {
            let h = Progressions.grids[rng.weightedIndex(Progressions.weights)]
            let line = BassGenerator.buildLine(harmony: h, style: BassStyle.sample(using: &rng), rng: &rng)
            scored.append((line, BassScoring.score(line)))
        }
        let ranked = scored.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
        return (scored.map(\.0), Array(ranked.prefix(ranked.count / 4)))
    }()

    static let topFeatures = top.map(BassFeatures.init)
    static let allFeatures = all.map(BassFeatures.init)

    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    static func share(_ lines: [BassLine], _ p: (BassLine) -> Bool) -> Double {
        Double(lines.filter(p).count) / Double(lines.count)
    }

    /// ±15% of the target, or ±0.05 when the target is zero.
    static func near(_ got: Double, _ want: Double) -> Bool {
        want == 0 ? abs(got) <= 0.05 : abs(got - want) <= 0.15 * abs(want)
    }

    /// Lines behind each `targets` share: the top quarter of 1,200 Python candidates.
    static let fixtureSampleSize = 300.0

    /// A share passes within ±15%, or within 3 standard errors of the fixture's own sample.
    /// The fixture's style mix comes from only 300 lines: with 12,000 candidates Python itself
    /// gives finger 0.25-0.28 and sparse 0.31-0.32 against the fixture's 0.23 and 0.36.
    static func nearShare(_ got: Double, _ want: Double) -> Bool {
        let se = (want * (1 - want) / fixtureSampleSize).squareRoot()
        return near(got, want) || abs(got - want) <= 3 * se
    }

    typealias Metric = (name: String, value: (BassFeatures) -> Double, target: KeyPath<Targets, Spread>)
    nonisolated(unsafe) static let metrics: [Metric] = [
        ("pitched notes per bar", { $0.mainDensity }, \.pitched_notes_per_bar_before_turnaround),
        ("ghosts per bar", { $0.ghostsPerBar }, \.ghost_notes_per_bar),
        ("mean note length", { $0.meanPitchedDuration }, \.mean_note_length_16ths),
        ("turnaround notes", { $0.turnaroundNotes }, \.turnaround_notes),
        ("LHL syncopation", { $0.lhl }, \.syncopation_lhl_per_bar),
        ("root/5th share", { $0.powerShare }, \.root_or_fifth_share),
        ("stepwise share", { $0.stepwise }, \.stepwise_share),
        ("octave-jump share", { $0.octaveJumps }, \.octave_jump_share),
    ]

    @Test(arguments: metrics.indices)
    func topQuarterMedianMatches(_ i: Int) {
        let m = Self.metrics[i]
        let got = Self.median(Self.topFeatures.map(m.value))
        let want = Self.file.targets.bass[keyPath: m.target].median
        #expect(Self.near(got, want), "\(m.name): Swift median \(got), Python \(want)")
    }

    @Test func topQuarterSharesMatch() {
        let t = Self.file.targets.bass
        let late = Self.share(Self.top) { $0.lateShifts > 0 }
        let beat2 = Self.share(Self.top) { $0.notes.contains { $0.slot == 4 } }
        #expect(Self.nearShare(late, t.share_with_late_shifts), "late shifts: Swift \(late), Python \(t.share_with_late_shifts)")
        #expect(Self.nearShare(beat2, t.share_with_note_on_beat_2), "beat 2: Swift \(beat2), Python \(t.share_with_note_on_beat_2)")
        for (style, want) in t.style_mix {
            let got = Self.share(Self.top) { $0.style.rawValue == style }
            #expect(Self.nearShare(got, want), "\(style) share: Swift \(got), Python \(want)")
        }
    }

    /// 8-bar sections (two phrases) should sit where the tuned 4-bar lines do: the same
    /// targets, per bar, over the reference progressions played twice.
    @Test func eightBarSectionsMatchTheSameTargets() {
        let grids = Progressions.all.map { Progressions.grid($0 + $0) }
        var rng = SeededRNG(seed: 8)
        var scored: [(BassLine, Double)] = []
        for _ in 0..<6000 {
            let h = grids[rng.weightedIndex(Progressions.weights)]
            let line = BassGenerator.buildLine(harmony: h, style: BassStyle.sample(using: &rng), rng: &rng)
            scored.append((line, BassScoring.score(line)))
        }
        let top = scored.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .prefix(1500).map(\.element.0)
        let features = top.map(BassFeatures.init)
        let t = Self.file.targets.bass
        for m in Self.metrics {
            let got = Self.median(features.map(m.value))
            #expect(Self.near(got, t[keyPath: m.target].median), "8-bar \(m.name): Swift \(got), Python \(t[keyPath: m.target].median)")
        }
        let late = Self.share(top) { $0.lateShifts > 0 }
        #expect(Self.nearShare(late, t.share_with_late_shifts), "8-bar late shifts: \(late)")
    }

    /// Context only (SPEC §7): the raw generator before scoring.
    @Test func rawGeneratorIsInTheSamePlace() {
        let t = Self.file.bass_all_candidates
        for m in Self.metrics {
            let got = Self.median(Self.allFeatures.map(m.value))
            #expect(Self.near(got, t[keyPath: m.target].median), "raw \(m.name): Swift \(got), Python \(t[keyPath: m.target].median)")
        }
    }
}
