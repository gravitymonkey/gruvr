import Foundation
import GruvrCommands
import GruvrEngine
import Testing
@testable import GruvrUI

/// Seeds 1, 2, 3, ... so tests know which take is which.
@MainActor
final class Counter {
    var n: UInt64 = 0
    func next() -> UInt64 { n += 1; return n }
}

@MainActor
@Suite struct PartHistoryTests {
    @Test func backForwardAndPush() {
        var h = PartHistory(seed: 10)
        #expect(!h.canGoBack && !h.canGoForward && h.position == "1 / 1")
        h.push(11); h.push(12)
        #expect(h.current == 12 && h.position == "3 / 3")
        h.back(); h.back(); h.back()
        #expect(h.current == 10 && !h.canGoBack)
        h.forward()
        #expect(h.current == 11 && h.canGoForward)
        h.push(13)
        #expect(h.seeds == [10, 11, 12, 13] && h.current == 13, "a refresh after going back keeps every take")
    }

    @Test func keepsAtLeastFiftyTakes() {
        var h = PartHistory(seed: 0)
        for s in 1...300 { h.push(UInt64(s)) }
        #expect(h.seeds.count == PartHistory.limit && PartHistory.limit >= 50)
        #expect(h.seeds.last == 300)
    }
}

@MainActor
@Suite struct GrooveDocumentTests {
    func makeDoc(_ progression: String = "Em7 | A7 | Em7 | A7") -> GrooveDocument {
        let c = Counter()
        return GrooveDocument(progression: progression, seeds: { c.next() })
    }

    @Test func startsWithAnArrangement() async {
        let doc = makeDoc()
        await doc.settle()
        #expect(doc.bars == 4 && doc.cells.count == 16)
        #expect(doc.arrangement?.bass.bars == 4)
        #expect(doc.revision >= 1)
    }

    @Test func refreshChangesOnlyThatPartsSeed() async {
        let doc = makeDoc()
        await doc.settle()
        let before = doc.controls
        doc.refresh(.horns)
        await doc.settle()
        #expect(doc.control(.horns).history.seeds.count == 2)
        #expect(doc.control(.bass) == before[.bass] && doc.control(.drums) == before[.drums])
    }

    @Test func backRestoresTheSameNotes() async {
        let doc = makeDoc()
        await doc.settle()
        let first = doc.arrangement!.bass
        doc.refresh(.bass)
        await doc.settle()
        #expect(doc.arrangement!.bass != first)
        doc.back(.bass)
        await doc.settle()
        #expect(doc.arrangement!.bass == first, "a take is its seed")
    }

    @Test func refreshAllSkipsLockedParts() async {
        let doc = makeDoc()
        doc.setLocked(.bass, true)
        doc.refreshAll()
        await doc.settle()
        #expect(doc.control(.bass).history.seeds.count == 1)
        #expect(doc.control(.horns).history.seeds.count == 2)
        #expect(doc.control(.drums).history.seeds.count == 2)
    }

    @Test func firstDrumTakeIsTheTestedDefault() async {
        let doc = makeDoc()
        await doc.settle()
        let a = doc.arrangement!
        #expect(a.drums == DrumGenerator.standard(bass: a.bass))
    }

    @Test func drumStyleRegeneratesTheDrums() async {
        let doc = makeDoc()
        await doc.settle()
        #expect(doc.arrangement!.drums.style == .tight, "take 1 under Any is the tested pattern")
        doc.drumStyle = .halfTime
        await doc.settle()
        let a = doc.arrangement!
        #expect(a.drums == DrumGenerator.standard(bass: a.bass, style: .halfTime))
        doc.refresh(.drums)
        await doc.settle()
        #expect(doc.arrangement!.drums.style == .halfTime)
    }

    @Test func soloOverridesMute() {
        let doc = makeDoc()
        #expect(Part.allCases.allSatisfy { doc.isAudible($0) })
        doc.setMuted(.bass, true)
        #expect(!doc.isAudible(.bass) && doc.isAudible(.horns))
        doc.setSoloed(.horns, true)
        #expect(doc.isAudible(.horns) && !doc.isAudible(.drums) && !doc.isAudible(.bass))
    }

    @Test func cellErrorsAndCarriedChords() async {
        let doc = makeDoc("G | | Cm | D7")
        #expect(doc.chordInEffect(at: 4) == "G", "a blank bar keeps the chord before it")
        doc.setCell(2, to: "Cadd9")
        #expect(doc.cellErrors[2] != nil)
        doc.setCell(2, to: "C")
        #expect(doc.cellErrors.isEmpty)
        #expect(doc.chordInEffect(at: 3) == "C")
        doc.setCell(0, to: "")
        #expect(doc.harmonyError == "Bar 1 needs a chord on beat 1")
    }

    @Test func progressionTextRoundTrips() {
        let doc = makeDoc("G | | Cm F7 | Dm7 . G7 C7")
        #expect(doc.progressionText == "G |  | Cm F7 | Dm7 . G7 C7")
        #expect(doc.setProgression("G C D") != nil, "three chords in a bar is ambiguous")
        #expect(doc.setProgression("A7 | D7 | A7 | E7 | A7 | D7 | A7 | E7") == nil)
        #expect(doc.bars == 8)
    }

    @Test func lengthChangesKeepTheChords() async {
        let doc = makeDoc()
        doc.setBars(8)
        #expect(doc.cells.count == 32 && doc.chordInEffect(at: 31) == "A7")
        await doc.settle()
        #expect(doc.arrangement?.bass.bars == 8)
        doc.setBars(4)
        #expect(doc.cells.count == 16)
        #expect(doc.cell(31) == "" && doc.chordInEffect(at: 31) == nil, "cells of removed bars read safely")
    }

    @Test func tempoDoesNotRegenerate() async {
        let doc = makeDoc()
        await doc.settle()
        let a = doc.arrangement, r = doc.revision
        doc.tempo = 112
        #expect(doc.arrangement == a && doc.revision == r + 1)
    }
}

@Suite struct PlayheadFollowerTests {
    @Test func pagesKeepTheLastBarInSight() {
        // 7 bars visible of 32: pages start every 6 bars.
        let starts = (0..<32).map { PlayheadFollower.pageStart(bar: $0, bars: 32, visibleBars: 7, playing: true)! }
        #expect(starts[0] == 0 && starts[5] == 0 && starts[6] == 6 && starts[12] == 12 && starts[31] == 30)
        // The bar the playhead is in is always on screen.
        for (bar, start) in starts.enumerated() { #expect(bar >= start && bar < start + 7) }
    }

    @Test func noScrollingWhenEverythingFitsOrStopped() {
        #expect(PlayheadFollower.pageStart(bar: 3, bars: 4, visibleBars: 7, playing: true) == 0)
        #expect(PlayheadFollower.pageStart(bar: 9, bars: 32, visibleBars: 7, playing: false) == nil)
    }
}

@MainActor @Suite struct ExportTests {
    @Test func oneFileHoldsEveryPartAsPlayed() async throws {
        let doc = GrooveDocument(seeds: { 7 })
        await doc.settle()
        let a = try #require(doc.arrangement)
        let files = Export.files(a, settings: doc.settings, baseName: "take", perPart: false)
        #expect(files.map(\.name) == ["take.mid"])
        #expect(files[0].data == PlaybackFile.data(a, settings: doc.settings))
        #expect(files[0].data.prefix(4) == Data("MThd".utf8))
    }

    @Test func perPartWritesThreeFilesWithTheConductor() async throws {
        let doc = GrooveDocument(seeds: { 7 })
        await doc.settle()
        let a = try #require(doc.arrangement)
        let files = Export.files(a, settings: doc.settings, baseName: "take", perPart: true)
        #expect(files.map(\.name) == ["take bass.mid", "take horns.mid", "take drums.mid"])
        // Track counts: conductor + bass, conductor + three horn voices, conductor + drums.
        let trackCounts = files.map { Int($0.data[10]) << 8 | Int($0.data[11]) }
        #expect(trackCounts == [2, 4, 2])
    }

    @Test func suggestedNameSaysLengthAndTempo() {
        #expect(Export.baseName(bars: 8, settings: SongSettings(tempo: 99.6)) == "grüvr 8 bars 100 bpm")
    }
}

@Test func logoLoadsFromTheBundle() throws {
    let image = try #require(Logo.image)
    #expect(image.size.width > image.size.height)
}
