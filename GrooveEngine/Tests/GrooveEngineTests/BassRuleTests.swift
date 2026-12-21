import Testing
@testable import GrooveEngine

/// Hard rules as properties over 1,000 seeded lines each (SPEC §7), half 4-bar and half
/// 8-bar sections.
@Suite struct BassRuleTests {
    /// Reference progressions plus mid-bar changes, the extra chord qualities and 8-bar sections.
    static let harmonies: [HarmonyGrid] = Progressions.grids + [
        Progressions.grid(beats: ["Cm7", nil, "F7", nil, "Cm7", nil, nil, nil, "Abmaj7", nil, "G7", nil, "Cm7"]),
        Progressions.grid(["Bm7b5", "E7", "Am7", "Am7"]),
        Progressions.grid(["Fmaj7", "Fmaj7", "Bbmaj9", "C9"]),
        Progressions.grid(beats: ["D9", nil, nil, "G13", nil, nil, "C#dim", nil, "D6"]),
    ]
    static let sections: [HarmonyGrid] = [
        try! HarmonyGrid(text: "G | | Cm | Dm7 . G7 . | G | | Cm | D7"),
        try! HarmonyGrid(text: "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7"),
        try! HarmonyGrid(text: "E7 | | | | A7 | | E7 | B7"),
        try! HarmonyGrid(text: "Fm7 | Bbm7 | Fm7 | | Db7 | C7 | Fm7 | Gm7b5 C7"),
    ]

    static func lines(_ count: Int = 1000, seed: UInt64 = 1) -> [(HarmonyGrid, BassLine)] {
        var rng = SeededRNG(seed: seed)
        return (0..<count).map { i in
            let h = i % 2 == 0 ? harmonies[(i / 2) % harmonies.count] : sections[(i / 2) % sections.count]
            let style = BassStyle.allCases[i % BassStyle.allCases.count]
            return (h, BassGenerator.buildLine(harmony: h, style: style, rng: &rng))
        }
    }

    static let sample = lines()

    @Test func linesCoverTheWholeSection() {
        for (h, line) in Self.sample {
            #expect(line.bars == h.bars)
            #expect(line.fills.count == h.bars / 4)
        }
        #expect(Self.sample.contains { $0.1.bars == 8 })
    }

    @Test func everyBarStartsWithThePitchedRoot() {
        for (i, (h, line)) in Self.sample.enumerated() {
            for bar in 0..<line.bars {
                let n = line.notes.first { $0.bar == bar && $0.slot == 0 }
                #expect(n?.kind == .note, "line \(i) bar \(bar)")
                #expect(n?.pitch.map { $0 % 12 } == h.chord(bar: bar, slot: 0).root, "line \(i) bar \(bar)")
            }
        }
    }

    @Test func pitchesStayInRegister() {
        for (i, (_, line)) in Self.sample.enumerated() {
            for n in line.notes {
                if n.kind == .ghost {
                    #expect(n.pitch == nil, "line \(i)")
                } else {
                    #expect((28...55).contains(n.pitch!), "line \(i) pitch \(n.pitch!)")
                }
            }
        }
    }

    @Test func notesAreOrderedWithoutOverlap() {
        for (i, (_, line)) in Self.sample.enumerated() {
            let times = line.notes.map(\.time)
            #expect(times == times.sorted() && Set(times).count == times.count, "line \(i)")
            for (k, n) in line.notes.enumerated() {
                let next = k + 1 < line.notes.count ? line.notes[k + 1].time : line.length
                #expect(n.dur >= 1 && n.time + n.dur <= next, "line \(i) note \(k)")
                if n.kind == .ghost { #expect(n.dur == 1) }
                #expect((0..<16).contains(n.slot) && (0..<line.bars).contains(n.bar))
            }
        }
    }

    @Test func everyPhraseEndsWithAFourToSixNoteRun() {
        for (i, (_, line)) in Self.sample.enumerated() {
            for bar in stride(from: 3, to: line.bars, by: 4) {
                let fill = line.notes.filter { $0.bar == bar && $0.slot >= 8 }
                #expect((4...6).contains(fill.count), "line \(i) bar \(bar)")
                #expect(fill.allSatisfy { $0.kind == .note && $0.dur == 1 }, "line \(i) bar \(bar)")
                #expect(Set(fill.map(\.slot)).isSuperset(of: [13, 14, 15]), "line \(i) bar \(bar)")
            }
        }
    }

    @Test func turnaroundsLandAHalfStepOrStepFromTheNextPhrase() {
        // Every fill type ends a half step from its target, the next phrase's first root.
        for (i, (h, line)) in Self.sample.enumerated() {
            for bar in stride(from: 3, to: line.bars, by: 4) {
                let last = line.notes.last { $0.bar == bar }!
                let next = h.chord(bar: bar + 1, slot: 0).root
                let dist = ((last.pitch! - next) % 12 + 12) % 12
                #expect(dist == 1 || dist == 11, "line \(i) bar \(bar)")
            }
        }
    }

    @Test func eightBarPhrasesShareTheMotif() {
        // Bars 1 and 3 of each phrase are the motif, so their rhythms match across phrases.
        for (i, (_, line)) in Self.sample.enumerated() where line.bars == 8 {
            let rhythm = { (bar: Int) in line.notes.filter { $0.bar == bar && $0.slot < 12 }.map(\.slot) }
            #expect(rhythm(0) == rhythm(4), "line \(i)")
            #expect(rhythm(2) == rhythm(6), "line \(i)")
        }
    }

    @Test func notesFollowTheChordAtTheirSixteenth() {
        // Approach notes at slot 15 are filed under the next root, as in Python.
        for (i, (h, line)) in Self.sample.enumerated() {
            for n in line.notes where !(n.slot == 15 && n.bar % 4 != 3) {
                #expect(n.root == BassGenerator.rootMidi(h.chord(at: n.time).root), "line \(i) at \(n.time)")
            }
        }
    }

    @Test func bassAvoidsTheSeventhOnMajorSevenChords() {
        // Motif notes (before the lead-in zone at slot 12) never sit on a major 7th chord's 7th.
        var checked = 0
        for (i, (h, line)) in Self.sample.enumerated() {
            for n in line.notes where n.isPitched && n.slot < 12 {
                let chord = h.chord(at: n.time)
                guard chord.quality == .major7 else { continue }
                checked += 1
                let rel = ((n.pitch! - BassGenerator.rootMidi(chord.root)) % 12 + 12) % 12
                #expect(rel != 10 && rel != 11, "line \(i) at \(n.time)")
            }
        }
        #expect(checked > 100)
    }

    @Test func styleRhythmCellsStayInRange() {
        var rng = SeededRNG(seed: 5)
        for style in BassStyle.allCases {
            for _ in 0..<1000 {
                let cell = BassGenerator.makeRhythm(&rng, style)
                #expect(cell.first == 0)
                #expect(style.onsetRange.contains(cell.count))
            }
        }
    }

    @Test func degreeAdaptationUsesTheChordsOwnTones() {
        var rng = SeededRNG(seed: 3)
        #expect(BassGenerator.adapt(4, to: .minor, &rng) == 3)
        #expect(BassGenerator.adapt(10, to: .major7, &rng) == 9)
        #expect(BassGenerator.adapt(11, to: .major7, &rng) == 9)
        #expect(BassGenerator.adapt(7, to: .halfDim, &rng) == 6)
        #expect(BassGenerator.adapt(-5, to: .halfDim, &rng) == -6)
        #expect(BassGenerator.adapt(11, to: .dominant, &rng) == 10)
        #expect(!BassGenerator.degreeWeights(.major7).contains { $0.0 == 10 || $0.0 == 11 })
        let majorThirds = (0..<4000).filter { _ in BassGenerator.adapt(3, to: .dominant, &rng) == 4 }.count
        #expect(abs(Double(majorThirds) / 4000 - 0.75) < 0.03)
    }
}

@Suite struct BassTakeTests {
    let harmony = Progressions.grid(["Em7", "A7", "Em7", "A7"])

    @Test func takesAreReproducibleFromTheirSeed() {
        let a = BassGenerator.take(harmony: harmony, style: nil, seed: 77, pool: 120)
        let b = BassGenerator.take(harmony: harmony, style: nil, seed: 77, pool: 120)
        #expect(a == b)
    }

    @Test func refreshesDiffer() {
        let lines = (0..<10).map { BassGenerator.take(harmony: harmony, style: nil, seed: $0, pool: 120).line }
        #expect(Set(lines.map { "\($0.notes)" }).count >= 9)
    }

    @Test func bestIsTheTopScore() {
        let ranked = BassGenerator.candidates(harmony: harmony, style: .finger, seed: 4, pool: 120)
        #expect(zip(ranked, ranked.dropFirst()).allSatisfy { $0.score >= $1.score })
        let best = BassGenerator.take(harmony: harmony, style: .finger, seed: 4, pool: 120, selection: .best)
        #expect(best.score == ranked[0].score)
        #expect(best.line.style == .finger)
    }

    @Test func refreshPicksFromTheTopTenPercent() {
        for seed in UInt64(1)...5 {
            let ranked = BassGenerator.candidates(harmony: harmony, style: nil, seed: seed, pool: 200)
            let t = BassGenerator.take(harmony: harmony, style: nil, seed: seed, pool: 200)
            #expect(t.score >= ranked[19].score, "seed \(seed)")
        }
    }

    @Test func eightBarSectionTake() throws {
        let h = try HarmonyGrid(text: "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7")
        let t = BassGenerator.take(harmony: h, style: nil, seed: 12)
        #expect(t.line.bars == 8)
        #expect(t.line.notes.contains { $0.bar == 7 })
    }
}
