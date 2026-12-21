import Foundation
import Testing
@testable import GruvrEngine

/// Hard rules over 1,000 seeded parts (SPEC §5.3, §7), over 4- and 8-bar harmony with
/// chord changes on any beat.
@Suite struct HornRuleTests {
    static let sample: [(HarmonyGrid, BassLine, HornPart)] = {
        let harmonies = BassRuleTests.harmonies + BassRuleTests.sections
        var rng = SeededRNG(seed: 11)
        return (0..<1000).map { i in
            let h = harmonies[i % harmonies.count]
            let bass = BassGenerator.buildLine(harmony: h, style: BassStyle.sample(using: &rng), rng: &rng)
            return (h, bass, HornGenerator.part(harmony: h, bass: bass, seed: UInt64(i)))
        }
    }()

    static func changes(_ h: HarmonyGrid) -> [Int] { (0..<h.totalSixteenths).filter { h.isChange(at: $0) } }

    @Test func rule1NoChordStartsBeforeItsChange() {
        for (i, (h, _, part)) in Self.sample.enumerated() {
            let changes = Self.changes(h)
            for e in part.events {
                #expect(!h.isChange(at: e.time + 1) && !h.isChange(at: e.time + 2), "part \(i): starts just before a change at \(e.time)")
                #expect(!changes.contains { $0 > e.time && $0 < e.end }, "part \(i): event at \(e.time) sounds across a change")
            }
        }
    }

    @Test func rule2NoStabAfterTheAndOfFour() {
        for (i, (_, _, part)) in Self.sample.enumerated() {
            for e in part.events where e.kind == .stab {
                #expect(e.slot <= 12, "part \(i): stab at slot \(e.slot)")
            }
        }
    }

    @Test func rule3TheHornsStayOutOfTheBassFill() {
        for (i, (_, bass, part)) in Self.sample.enumerated() {
            for bar in bass.fillBars {
                let late = part.events.filter { $0.bar == bar && $0.slot >= 8 }
                #expect(late.allSatisfy { $0.kind == .stab && ($0.slot == 8 || $0.slot == 10) }, "part \(i) bar \(bar)")
                #expect(late.count <= 2, "part \(i) bar \(bar)")
                if part.genes.turnaround == .none { #expect(late.isEmpty, "part \(i) bar \(bar)") }
                if late.count == 2 {
                    let move = abs(late[1].pitches.last! - late[0].pitches.last!)
                    #expect((1...2).contains(move), "part \(i) bar \(bar): hits should be a scale step apart")
                }
                // Held chords end by beat 3 too.
                let pads = part.events.filter { $0.bar == bar && $0.kind == .pad }
                #expect(pads.allSatisfy { $0.slot + $0.dur <= 8 }, "part \(i) bar \(bar)")
            }
        }
    }

    @Test func voicingsAreTightAndFitTheChord() {
        for (i, (h, _, part)) in Self.sample.enumerated() {
            for e in part.events {
                let chord = h.chord(at: e.time)
                #expect(e.pitches.count == 3 && e.pitches == e.pitches.sorted(), "part \(i)")
                let span = e.pitches.last! - e.pitches.first!
                #expect(span <= (chord.quality == .halfDim ? 8 : 7), "part \(i): span \(span)")
                let pcs = Set(e.pitches.map { (($0 - chord.root) % 12 + 12) % 12 })
                let isTurnaroundHit = Self.sample[i].1.fillBars.contains(e.bar) && e.slot >= 8
                if isTurnaroundHit {
                    #expect(pcs.isSubset(of: chord.quality.scale), "part \(i): planing leaves the scale")
                } else {
                    let want = Set(part.genes.voicing.template(chord.quality).map { $0 % 12 })
                    #expect(pcs == want, "part \(i) at \(e.time): \(e.pitches) over \(chord)")
                    // The top voice sits in the band whenever some octave of the template fits.
                    let band = part.genes.bandLow...part.genes.bandHigh
                    let fits = (-3...3).contains { band.contains(e.pitches.last! + 12 * $0) }
                    #expect(band.contains(e.pitches.last!) || !fits, "part \(i): top \(e.pitches.last!) out of band \(band)")
                }
            }
        }
    }

    @Test func eventsDontOverlap() {
        for (i, (_, _, part)) in Self.sample.enumerated() {
            for (a, b) in zip(part.events, part.events.dropFirst()) {
                #expect(a.end <= b.time && a.time < b.time, "part \(i)")
                if a.kind == .pad { #expect(a.end < b.time, "part \(i): pads stop a 16th before the next event") }
            }
            #expect(part.events.allSatisfy { $0.dur >= 1 })
        }
    }

    @Test func majorSevenAndHalfDiminishedTemplates() {
        #expect(HornVoicing.close.template(.major7) == [4, 7, 11])
        #expect(HornVoicing.close.template(.halfDim) == [3, 6, 10])
        #expect(HornVoicing.cluster.template(.minor) == [10, 14, 15])
        #expect(HornVoicing.cluster.template(.dominant) == [9, 10, 16])
        #expect(HornVoicing.close9.template(.dominant) == [7, 10, 14])
    }

    /// Choosing a voicing keeps the take: same rhythm and form, other pitches.
    @Test func voicingCanBeChosenAndKeepsTheRhythm() {
        let h = Progressions.grid(["Em7", "A7", "Em7", "A7"])
        var rng = SeededRNG(seed: 1)
        let bass = BassGenerator.buildLine(harmony: h, style: .finger, rng: &rng)
        for seed in UInt64(1)...50 {
            let any = HornGenerator.part(harmony: h, bass: bass, seed: seed)
            for voicing in HornVoicing.allCases {
                let part = HornGenerator.part(harmony: h, bass: bass, voicing: voicing, seed: seed)
                var genes = any.genes
                genes.voicing = voicing
                #expect(part.genes == genes)
                #expect(part.events.map(\.time) == any.events.map(\.time) && part.events.map(\.dur) == any.events.map(\.dur))
                if voicing == any.genes.voicing { #expect(part == any) } else { #expect(part.events != any.events) }
            }
        }
    }

    @Test func formCanBeChosenAndPartsAreReproducible() {
        let h = Progressions.grid(["Em7", "A7", "Em7", "A7"])
        var rng = SeededRNG(seed: 1)
        let bass = BassGenerator.buildLine(harmony: h, style: .finger, rng: &rng)
        #expect(HornGenerator.part(harmony: h, bass: bass, form: .call, seed: 5).genes.form == .call)
        #expect(HornGenerator.part(harmony: h, bass: bass, seed: 5) == HornGenerator.part(harmony: h, bass: bass, seed: 5))
    }
}

/// Horn statistics against `targets.horns` in fixtures/calibration.json.
@Suite struct HornCalibrationTests {
    struct File: Decodable {
        struct T: Decodable { let horns: Horns }
        struct Horns: Decodable { let form_shares: [String: Double]; let stabs_per_bar: CalibrationTests.Spread }
        let targets: T
    }

    @Test func formsAndStabDensityMatchPython() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/calibration.json")
        let t = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).targets.horns
        var rng = SeededRNG(seed: 99)
        var parts: [HornPart] = []
        for i in 0..<3000 {
            let h = Progressions.grids[rng.weightedIndex(Progressions.weights)]
            let bass = BassGenerator.buildLine(harmony: h, style: BassStyle.sample(using: &rng), rng: &rng)
            parts.append(HornGenerator.part(harmony: h, bass: bass, seed: UInt64(i)))
        }
        for (form, want) in t.form_shares {
            let got = Double(parts.filter { $0.genes.form.rawValue == form }.count) / Double(parts.count)
            #expect(CalibrationTests.nearShare(got, want), "\(form): Swift \(got), Python \(want)")
        }
        let median = CalibrationTests.median(parts.map(\.stabsPerBar))
        #expect(CalibrationTests.near(median, t.stabs_per_bar.median), "stabs per bar: Swift \(median), Python \(t.stabs_per_bar.median)")
    }
}
