import Testing
@testable import GrooveEngine

/// SPEC §6 and §7 over 1,000 seeded takes.
@Suite struct DrumTests {
    static let sample: [(BassLine, DrumPart)] = {
        var rng = SeededRNG(seed: 21)
        let harmonies = BassRuleTests.harmonies + BassRuleTests.sections
        return (0..<1000).map { i in
            let bass = BassGenerator.buildLine(harmony: harmonies[i % harmonies.count],
                                               style: BassStyle.sample(using: &rng), rng: &rng)
            return (bass, DrumGenerator.take(bass: bass, seed: UInt64(i)))
        }
    }()

    @Test func snareOnlyOnTwoAndFourOutsideFills() {
        for (i, (_, d)) in Self.sample.enumerated() {
            for n in d.notes where n.hit == .snare && !d.fillBars.contains(n.bar) {
                #expect(n.slot == 4 || n.slot == 12, "take \(i): snare at \(n.slot)")
            }
            for b in 0..<d.bars {
                let snares = d.notes.filter { $0.bar == b && $0.hit == .snare }.map(\.slot)
                #expect(snares.contains(4) && snares.contains(12), "take \(i) bar \(b)")
            }
        }
    }

    @Test func fillsAreRareAndOnlyAtPhraseEnds() {
        var bars = 0, fills = 0
        for (i, (bass, d)) in Self.sample.enumerated() {
            #expect(Set(d.fillBars).isSubset(of: bass.fillBars), "take \(i): drum fill without a bass fill")
            for b in d.fillBars {
                let snares = d.notes.filter { $0.bar == b && $0.hit == .snare }.map(\.slot)
                #expect(snares == [4, 12, 13, 14, 15], "take \(i)")
            }
            bars += d.bars / 4
            fills += d.fillBars.count
        }
        #expect((0.08...0.22).contains(Double(fills) / Double(bars)))
    }

    @Test func kickIsTheOnePlusUpToTwoBassOnsets() {
        for (i, (bass, d)) in Self.sample.enumerated() {
            let onsets = Set(bass.notes.filter(\.isPitched).map(\.time))
            for b in 0..<d.bars {
                let kicks = d.notes.filter { $0.bar == b && $0.hit == .kick }.map(\.slot)
                #expect(kicks.first == 0, "take \(i) bar \(b)")
                #expect(kicks.count <= 3, "take \(i) bar \(b)")
                for s in kicks.dropFirst() {
                    #expect(DrumGenerator.kickSlots.contains(s) && onsets.contains(b * 16 + s), "take \(i) bar \(b) kick \(s)")
                }
            }
        }
    }

    @Test func eighthHatsWithOpenHatOnTheAndOfFour() {
        for (i, (_, d)) in Self.sample.enumerated() {
            for b in 0..<d.bars {
                let hats = d.notes.filter { $0.bar == b && ($0.hit == .closedHat || $0.hit == .openHat) }
                let fill = d.fillBars.contains(b)
                #expect(hats.map(\.slot) == (fill ? [0, 2, 4, 6, 8, 10, 12] : [0, 2, 4, 6, 8, 10, 12, 14]), "take \(i) bar \(b)")
                #expect(hats.contains { $0.hit == .openHat && $0.slot == 14 } == !fill, "take \(i) bar \(b)")
            }
        }
    }

    @Test func standardIsTheTestedDefault() {
        let line = BassLine(bars: 4, style: .finger, fills: [.runUp], lateShifts: 0, notes: [
            BassNote(bar: 0, slot: 0, kind: .note, pitch: 28, dur: 1, root: 28),
            BassNote(bar: 0, slot: 3, kind: .note, pitch: 31, dur: 1, root: 28),
            BassNote(bar: 0, slot: 5, kind: .ghost, pitch: nil, dur: 1, root: 28),
            BassNote(bar: 0, slot: 7, kind: .note, pitch: 33, dur: 1, root: 28),
            BassNote(bar: 0, slot: 11, kind: .note, pitch: 35, dur: 1, root: 28),
            BassNote(bar: 1, slot: 0, kind: .note, pitch: 28, dur: 1, root: 28),
            BassNote(bar: 1, slot: 6, kind: .ghost, pitch: nil, dur: 1, root: 28),
        ])
        let d = DrumGenerator.standard(bass: line)
        let kicks = { (bar: Int) in d.notes.filter { $0.bar == bar && $0.hit == .kick }.map(\.slot) }
        #expect(kicks(0) == [0, 3, 7], "the first two bass onsets from 3, 6, 7, 10, 11, 14")
        #expect(kicks(1) == [0], "ghost notes don't count")
        #expect(d.accent == .downbeats && d.fillBars.isEmpty)
        let hats = d.notes.filter { $0.bar == 0 && $0.hit == .closedHat }
        #expect(hats.filter { $0.slot % 4 == 0 }.allSatisfy { $0.velocity > hats.first { $0.slot == 2 }!.velocity })
    }

    @Test func takesAreReproducibleAndVary() {
        let bass = Self.sample[0].0
        #expect(DrumGenerator.take(bass: bass, seed: 4) == DrumGenerator.take(bass: bass, seed: 4))
        #expect(Set((UInt64(0)..<20).map { "\(DrumGenerator.take(bass: bass, seed: $0).notes)" }).count > 1)
    }
}
