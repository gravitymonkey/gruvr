import Testing
@testable import GrooveEngine

/// The variation setting (Jason, 2026-12-21): tight repetition of a 4-bar riff by default,
/// up to the reference's full variety at 1.
@Suite struct RepetitionTests {
    static let section = try! HarmonyGrid(text: "Em7 | A7 | Em7 | A7 | Em7 | A7 | Em7 | A7")

    static func lines(variation: Double, count: Int = 300) -> [BassLine] {
        var rng = SeededRNG(seed: 31)
        return (0..<count).map { _ in
            BassGenerator.buildLine(harmony: section, style: BassStyle.sample(using: &rng), variation: variation, rng: &rng)
        }
    }

    /// A bar's notes before the lead-in zone, as (slot, kind, pitch relative to the bar's root).
    static func shape(_ line: BassLine, bar: Int, below slot: Int = 12) -> [String] {
        line.notes.filter { $0.bar == bar && $0.slot < slot }.map { n in
            "\(n.slot) \(n.kind) \(n.pitch.map { $0 - n.root } ?? -99)"
        }
    }

    @Test func atZeroTheRiffRepeatsAndOnlyTheSectionEndFills() {
        for (i, line) in Self.lines(variation: 0).enumerated() {
            #expect(line.fillBars == [7], "line \(i)")
            for bar in 1..<7 {
                #expect(Self.shape(line, bar: bar) == Self.shape(line, bar: bar % 2), "line \(i) bar \(bar)")
            }
            #expect(Self.shape(line, bar: 7, below: 8) == Self.shape(line, bar: 1, below: 8), "line \(i)")
        }
    }

    @Test func atOneEveryPhraseHasItsTurnaround() {
        for line in Self.lines(variation: 1, count: 100) {
            #expect(line.fillBars == [3, 7])
        }
    }

    @Test func repetitionFallsAsVariationRises() {
        func repeatedBars(_ v: Double) -> Double {
            let lines = Self.lines(variation: v)
            let same = lines.map { line in (1..<7).filter { Self.shape(line, bar: $0) == Self.shape(line, bar: $0 % 2) }.count }
            return Double(same.reduce(0, +)) / Double(lines.count * 6)
        }
        let tight = repeatedBars(0), loose = repeatedBars(Variation.default), full = repeatedBars(1)
        #expect(tight == 1)
        #expect(loose < tight && full < loose, "\(tight) \(loose) \(full)")
    }

    @Test func hornsRepeatTheirRhythmAtZero() {
        let lines = Self.lines(variation: 0, count: 100)
        for (i, bass) in lines.enumerated() {
            let part = HornGenerator.part(harmony: Self.section, bass: bass, form: .stabs, variation: 0, seed: UInt64(i))
            let rhythm = { (bar: Int) in part.events.filter { $0.bar == bar && $0.slot < 8 }.map(\.slot) }
            for bar in 1..<8 {
                #expect(rhythm(bar) == rhythm(0), "part \(i) bar \(bar)")
            }
            #expect(part.events.allSatisfy { $0.bar == 7 || $0.slot <= 12 })
        }
    }

    @Test func hornsOffsetTheBassAndLandWithItOnlyOnEmphasisTakes() {
        var with = (hits: 0, landed: 0), without = (hits: 0, landed: 0)
        for (i, bass) in Self.lines(variation: Variation.default).enumerated() {
            let part = HornGenerator.part(harmony: Self.section, bass: bass, form: .stabs, seed: UInt64(i))
            let pitched = Set(bass.notes.filter(\.isPitched).map(\.time))
            let stabs = part.events.filter { $0.kind == .stab && !bass.fillBars.contains($0.bar) }
            let landed = stabs.filter { pitched.contains($0.time) }.count
            if part.genes.emphasis {
                with.hits += stabs.count; with.landed += landed
            } else {
                without.hits += stabs.count; without.landed += landed
            }
        }
        let withShare = Double(with.landed) / Double(with.hits)
        let withoutShare = Double(without.landed) / Double(without.hits)
        #expect(withoutShare < 0.2, "mostly in the gaps: \(withoutShare)")
        #expect(withShare > withoutShare + 0.15, "emphasis lands with the bass: \(withShare) vs \(withoutShare)")
        #expect(withShare < 0.8, "but not all the time: \(withShare)")
    }
}
