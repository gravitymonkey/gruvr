import Testing
@testable import GrooveEngine

@Suite struct ChordParserTests {
    @Test(arguments: [
        ("Cm7", 0, ChordQuality.minor), ("F#m9", 6, .minor), ("Ebm11", 3, .minor), ("Am6", 9, .minor),
        ("Bbm", 10, .minor), ("C7", 0, .dominant), ("G9", 7, .dominant), ("Db13", 1, .dominant),
        ("A7sus4", 9, .dominant), ("E", 4, .dominant), ("Fmaj7", 5, .major7), ("Gbmaj9", 6, .major7),
        ("D6", 2, .major7), ("Bm7b5", 11, .halfDim), ("C#dim", 1, .halfDim), ("Ab7", 8, .dominant),
    ])
    func parsesSupportedSymbols(symbol: String, root: Int, quality: ChordQuality) throws {
        let c = try ChordParser.parse(symbol)
        #expect(c.root == root)
        #expect(c.quality == quality)
    }

    @Test func slashChordKeepsUpperChord() throws {
        let c = try ChordParser.parse("C7/E")
        #expect(c == (try ChordParser.parse("C7")))
    }

    @Test func trimsWhitespace() throws {
        #expect(try ChordParser.parse("  Dm7 ").root == 2)
    }

    @Test func rejectsUnknownInput() {
        #expect(throws: ChordParseError.empty) { try ChordParser.parse("") }
        #expect(throws: ChordParseError.badRoot("H7")) { try ChordParser.parse("H7") }
        #expect(throws: ChordParseError.unknownQuality("add9")) { try ChordParser.parse("Cadd9") }
        #expect(throws: ChordParseError.unknownQuality("#")) { try ChordParser.parse("E#") }
        #expect(throws: ChordParseError.badSlashBass("X")) { try ChordParser.parse("C7/X") }
        #expect(throws: ChordParseError.unknownQuality("M7")) { try ChordParser.parse("CM7") }
    }

    @Test func qualityTables() {
        #expect(ChordQuality.minor.family == .min)
        #expect(ChordQuality.halfDim.family == .min)
        #expect(ChordQuality.major7.family == .dom)
        #expect(ChordQuality.halfDim.scale == [0, 1, 3, 5, 6, 8, 10])
        #expect(ChordQuality.major7.seventh == 11)
    }
}

@Suite struct HarmonyGridTests {
    func c(_ s: String) -> Chord { try! ChordParser.parse(s) }

    @Test func chordLastsUntilNextOne() throws {
        // Cm7 on bar 1 beat 1, F7 on bar 1 beat 3: two chords in bar 1 (SPEC §1).
        var beats = [Chord?](repeating: nil, count: 16)
        beats[0] = c("Cm7")
        beats[2] = c("F7")
        let h = try HarmonyGrid(bars: 4, beats: beats)
        #expect(h.chord(bar: 0, slot: 7).symbol == "Cm7")
        #expect(h.chord(bar: 0, slot: 8).symbol == "F7")
        #expect(h.chord(bar: 3, slot: 15).symbol == "F7")
        #expect(h.isChange(at: 8))
        #expect(!h.isChange(at: 9))
        #expect(h.isChange(at: 0), "the loop wraps from F7 back to Cm7")
    }

    @Test func vampHasNoChanges() throws {
        let h = try HarmonyGrid(barChords: Array(repeating: c("E7"), count: 4))
        #expect(!h.hasChanges)
    }

    @Test func rejectsBadSetups() {
        #expect(throws: HarmonyError.badLength(6)) { try HarmonyGrid(bars: 6, beats: [c("C7")]) }
        #expect(throws: HarmonyError.badLength(36)) { try HarmonyGrid(bars: 36, beats: [c("C7")]) }
        #expect(throws: HarmonyError.noChordOnFirstBeat) { try HarmonyGrid(bars: 4, beats: [nil, c("C7")]) }
    }
}

@Suite struct SeededRNGTests {
    @Test func sameSeedSameSequence() {
        var a = SeededRNG(seed: 42), b = SeededRNG(seed: 42), c = SeededRNG(seed: 43)
        let xa = (0..<20).map { _ in a.next() }
        #expect(xa == (0..<20).map { _ in b.next() })
        #expect(xa != (0..<20).map { _ in c.next() })
    }

    @Test func unitIsInRangeAndWeightedFollowsWeights() {
        var r = SeededRNG(seed: 1)
        var counts = [0, 0, 0]
        for _ in 0..<30_000 {
            let u = r.unit()
            #expect(u >= 0 && u < 1)
            counts[r.weightedIndex([1, 2, 7])] += 1
        }
        #expect(abs(Double(counts[2]) / 30_000 - 0.7) < 0.02)
        #expect(abs(Double(counts[0]) / 30_000 - 0.1) < 0.02)
    }

    @Test func sampleIsDistinct() {
        var r = SeededRNG(seed: 9)
        for _ in 0..<200 {
            let s = r.sample([8, 9, 10, 11, 12], 3)
            #expect(Set(s).count == 3)
        }
    }
}

@Suite struct HarmonyEntryTests {
    @Test func blankBarKeepsThePreviousChord() throws {
        let h = try HarmonyGrid(barEntries: ["G", "", "Cm", "Dm7"])
        #expect(h.chord(bar: 1, slot: 9).symbol == "G")
        #expect(h.chord(bar: 2, slot: 0).symbol == "Cm")
        #expect(h.isChange(at: 32) && !h.isChange(at: 16))
    }

    @Test func twoChordsSplitTheBarAndFourGiveEachBeat() throws {
        let h = try HarmonyGrid(text: "Cm7 F7 | Dm7 . G7 C7 | Bb7 | - - - Eb7")
        #expect(h.chord(bar: 0, slot: 7).symbol == "Cm7")
        #expect(h.chord(bar: 0, slot: 8).symbol == "F7")
        #expect(h.chord(bar: 1, slot: 4).symbol == "Dm7")
        #expect(h.chord(bar: 1, slot: 8).symbol == "G7")
        #expect(h.chord(bar: 1, slot: 12).symbol == "C7")
        #expect(h.chord(bar: 3, slot: 11).symbol == "Bb7")
        #expect(h.chord(bar: 3, slot: 12).symbol == "Eb7")
    }

    @Test func eightBarSection() throws {
        let h = try HarmonyGrid(text: "G | | Cm | Dm7 . G7 . | G | | Cm | D7")
        #expect(h.bars == 8)
        #expect(h.chord(bar: 5, slot: 3).symbol == "G")
        #expect(h.chord(bar: 7, slot: 15).symbol == "D7")
    }

    @Test func errorsSayWhere() {
        #expect(throws: HarmonyEntryError.chord(bar: 2, beat: 3, .unknownQuality("add9"))) {
            try HarmonyGrid(text: "G | G Cadd9 | C | D")
        }
        #expect(throws: HarmonyEntryError.beatCount(bar: 1, count: 3)) {
            try HarmonyGrid(text: "G C D | | | ")
        }
        #expect(throws: HarmonyEntryError.harmony(.noChordOnFirstBeat)) {
            try HarmonyGrid(text: " | G | | ")
        }
        #expect(throws: HarmonyEntryError.harmony(.badLength(3))) {
            try HarmonyGrid(text: "G | C | D")
        }
    }
}
