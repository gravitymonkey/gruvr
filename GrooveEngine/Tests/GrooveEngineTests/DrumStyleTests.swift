import Testing
@testable import GrooveEngine

/// The drum styles (SPEC §6.1). `tight` is covered by DrumTests.
@Suite struct DrumStyleTests {
    static let basses: [BassLine] = {
        var rng = SeededRNG(seed: 77)
        let harmonies = BassRuleTests.harmonies + BassRuleTests.sections
        return (0..<200).map { i in
            BassGenerator.buildLine(harmony: harmonies[i % harmonies.count], style: BassStyle.sample(using: &rng),
                                    variation: Variation.default, rng: &rng)
        }
    }()

    static func takes(_ style: DrumStyle?) -> [(BassLine, DrumPart)] {
        basses.enumerated().map { i, bass in (bass, DrumGenerator.take(bass: bass, style: style, seed: UInt64(i))) }
    }

    static func slots(_ d: DrumPart, _ bar: Int, _ hits: DrumHit..., loud: Bool = false) -> [Int] {
        d.notes.filter { $0.bar == bar && hits.contains($0.hit) && (!loud || $0.velocity > DrumGenerator.ghostVelocity) }.map(\.slot)
    }

    @Test(arguments: DrumStyle.allCases)
    func everyStyleKeepsTheOneTheBackbeatAndTheBassFills(style: DrumStyle) {
        for (i, (bass, d)) in Self.takes(style).enumerated() {
            #expect(d.style == style)
            #expect(Set(d.fillBars).isSubset(of: bass.fillBars), "take \(i)")
            for b in 0..<d.bars {
                #expect(Self.slots(d, b, .kick).first == 0, "take \(i) bar \(b): kick on the one")
                let backbeat = style == .halfTime ? [8] : [4, 12]
                let snares = Self.slots(d, b, .snare, loud: true).filter { $0 < 13 }
                #expect(snares == backbeat, "take \(i) bar \(b): \(snares)")
                let fill = d.fillBars.contains(b)
                #expect(Self.slots(d, b, .snare, loud: true).filter { $0 >= 13 } == (fill ? [13, 14, 15] : []),
                        "take \(i) bar \(b): the roll only in a fill")
                if fill {
                    #expect(Self.slots(d, b, .closedHat, .openHat).allSatisfy { $0 < 13 }, "take \(i) bar \(b)")
                }
            }
            let keys = d.notes.map { "\($0.time) \($0.hit)" }
            #expect(Set(keys).count == keys.count, "take \(i): a hit twice at once")
            #expect(d.notes.allSatisfy { (0..<16).contains($0.slot) && (1...127).contains($0.velocity) })
        }
    }

    @Test func sixteenthHats() {
        for (i, (_, d)) in Self.takes(.sixteenths).enumerated() {
            for b in 0..<d.bars where !d.fillBars.contains(b) {
                #expect(Self.slots(d, b, .closedHat, .openHat) == Array(0..<16), "take \(i) bar \(b)")
                let hats = d.notes.filter { $0.bar == b && $0.hit == .closedHat }
                let odd = hats.filter { $0.slot % 2 == 1 }.map(\.velocity).max()!
                let even = hats.filter { $0.slot % 2 == 0 }.map(\.velocity).min()!
                #expect(odd < even, "take \(i): the in-between 16ths are softer")
            }
        }
    }

    @Test func ghostNotesAreSoftAndRepeatEveryBar() {
        for (i, (_, d)) in Self.takes(.ghostNotes).enumerated() {
            let ghosts = { (b: Int) in d.notes.filter { $0.bar == b && $0.hit == .snare && $0.velocity == DrumGenerator.ghostVelocity }.map(\.slot) }
            let first = ghosts(0)
            #expect((2...3).contains(first.count) && Set(first).isSubset(of: DrumGenerator.ghostSlots), "take \(i)")
            for b in 1..<d.bars {
                #expect(ghosts(b) == (d.fillBars.contains(b) ? first.filter { $0 < 13 } : first), "take \(i) bar \(b)")
            }
        }
        #expect(Self.takes(.tight).allSatisfy { $0.1.notes.allSatisfy { $0.hit != .snare || $0.velocity >= 70 } },
                "tight keeps the tested rule: no ghost notes")
    }

    @Test func fourOnTheFloor() {
        for (i, (_, d)) in Self.takes(.fourOnTheFloor).enumerated() {
            for b in 0..<d.bars {
                #expect(Self.slots(d, b, .kick) == [0, 4, 8, 12], "take \(i) bar \(b)")
                #expect(Self.slots(d, b, .openHat) == (d.fillBars.contains(b) ? [2, 6, 10] : [2, 6, 10, 14]), "take \(i) bar \(b)")
            }
        }
    }

    @Test func sparseKeepsSpace() {
        for (i, (_, d)) in Self.takes(.sparse).enumerated() {
            for b in 0..<d.bars {
                #expect(Self.slots(d, b, .closedHat) == [0, 4, 8, 12], "take \(i) bar \(b)")
                #expect(Self.slots(d, b, .openHat).isEmpty && Self.slots(d, b, .kick).count <= 2, "take \(i) bar \(b)")
            }
        }
    }

    @Test func anyMostlyPicksTheTestedStyle() {
        let styles = Self.takes(nil).map(\.1.style)
        let tight = Double(styles.filter { $0 == .tight }.count) / Double(styles.count)
        #expect(Set(styles) == Set(DrumStyle.allCases))
        #expect((0.25...0.5).contains(tight), "\(tight), weight 3 of 8")
    }

    @Test(arguments: DrumStyle.allCases)
    func standardIsReproducibleAndPlain(style: DrumStyle) {
        let bass = Self.basses[0]
        let d = DrumGenerator.standard(bass: bass, style: style)
        #expect(d == DrumGenerator.standard(bass: bass, style: style) && d.fillBars.isEmpty && d.style == style)
        #expect(DrumGenerator.take(bass: bass, style: style, seed: 9) == DrumGenerator.take(bass: bass, style: style, seed: 9))
    }

    @Test func tightTakesAreUnchangedByTheStyleParameter() {
        let bass = Self.basses[3]
        #expect(DrumGenerator.take(bass: bass, seed: 5) == DrumGenerator.take(bass: bass, style: .tight, seed: 5))
        #expect(DrumGenerator.standard(bass: bass).style == .tight)
    }
}
