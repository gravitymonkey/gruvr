import Foundation
import Testing
@testable import GrooveEngine

@Suite struct MIDICodingTests {
    @Test(arguments: [(0, [0x00]), (0x40, [0x40]), (0x7F, [0x7F]), (0x80, [0x81, 0x00]),
                      (0x2000, [0xC0, 0x00]), (0x3FFF, [0xFF, 0x7F]), (0x0FFF_FFFF, [0xFF, 0xFF, 0xFF, 0x7F])])
    func variableLengthQuantities(value: Int, bytes: [UInt8]) throws {
        #expect([UInt8](MIDIWriter.vlq(value)) == bytes)
        var r = ByteReader(bytes: bytes)
        #expect(try r.vlq() == value)
    }

    @Test func headerAndTrackChunks() throws {
        let file = MIDIFile(tracks: [MIDITrack(events: [MIDIEvent(tick: 0, .tempo(bpm: 100))]), MIDITrack()])
        let bytes = [UInt8](MIDIWriter.data(file))
        #expect(Array(bytes[0..<14]) == [0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0, 2, 0x01, 0xE0])
        #expect(String(decoding: bytes[14..<18], as: UTF8.self) == "MTrk")
        // tempo 600,000 µs/quarter = 0x0927C0
        #expect(Array(bytes[22..<29]) == [0x00, 0xFF, 0x51, 0x03, 0x09, 0x27, 0xC0])
    }

    @Test func everyMessageRoundTrips() throws {
        let events: [MIDIEvent] = [
            MIDIEvent(tick: 0, .trackName("Bass")),
            MIDIEvent(tick: 0, .tempo(microsecondsPerQuarter: 500_000)),
            MIDIEvent(tick: 0, .timeSignature(numerator: 4, denominator: 4)),
            MIDIEvent(tick: 0, .marker("C#m7b5")),
            MIDIEvent(tick: 0, .controlChange(channel: 9, controller: 0, value: 0x78)),
            MIDIEvent(tick: 0, .programChange(channel: 0, program: 33)),
            MIDIEvent(tick: 10, .noteOn(channel: 1, key: 60, velocity: 100)),
            MIDIEvent(tick: 400_000, .noteOff(channel: 1, key: 60)),
        ]
        let file = MIDIFile(tracks: [MIDITrack(events: events)])
        let back = try MIDIReader.read(MIDIWriter.data(file))
        #expect(back.ticksPerQuarter == 480)
        #expect(back.tracks[0].events == events)
    }

    @Test func noteOffSortsBeforeNoteOnAtTheSameTick() throws {
        let file = MIDIFile(tracks: [MIDITrack(events: [
            MIDIEvent(tick: 0, .noteOn(channel: 0, key: 40, velocity: 90)),
            MIDIEvent(tick: 120, .noteOn(channel: 0, key: 40, velocity: 90)),
            MIDIEvent(tick: 120, .noteOff(channel: 0, key: 40)),
            MIDIEvent(tick: 200, .noteOff(channel: 0, key: 40)),
        ])])
        let notes = try MIDIReader.read(MIDIWriter.data(file)).tracks[0].notes
        #expect(notes.map(\.length) == [120, 80])
    }

    @Test func readerHandlesRunningStatusAndZeroVelocityOffs() throws {
        let track: [UInt8] = [0x00, 0x90, 0x28, 0x64, 0x60, 0x28, 0x00, 0x00, 0x2B, 0x50, 0x30, 0x2B, 0x00,
                              0x00, 0xFF, 0x2F, 0x00]
        let data = Data([0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0x00, 0x60, 0x4D, 0x54, 0x72, 0x6B,
                         0, 0, 0, UInt8(track.count)] + track)
        let notes = try MIDIReader.read(data).tracks[0].notes
        #expect(notes == [MIDINote(channel: 0, key: 0x28, velocity: 0x64, tick: 0, length: 0x60),
                          MIDINote(channel: 0, key: 0x2B, velocity: 0x50, tick: 0x60, length: 0x30)])
    }

    @Test func rejectsJunk() {
        #expect(throws: MIDIReadError.notAMIDIFile) { try MIDIReader.read(Data("RIFF....".utf8)) }
        #expect(throws: MIDIReadError.truncated) { try MIDIReader.read(Data([0x4D, 0x54, 0x68, 0x64, 0, 0])) }
    }
}

@Suite struct SongMIDITests {
    let harmony = try! HarmonyGrid(text: "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7")

    @Test func bassTakeRoundTripsThroughAFile() throws {
        let take = BassGenerator.take(harmony: harmony, style: nil, seed: 3, pool: 120)
        let settings = SongSettings(tempo: 104, swing: 0.08)
        let file = SongMIDI.file(harmony: harmony, settings: settings, bass: take.line, loops: 2)
        let back = try MIDIReader.read(MIDIWriter.data(file))
        #expect(back == file.normalized)

        let notes = back.tracks[1].notes
        #expect(notes.count == take.line.notes.count * 2)
        let swingTicks = Int(0.08 * 120)
        for (n, m) in zip(take.line.notes + take.line.notes, notes) {
            #expect(m.key == (n.pitch ?? n.root))
            #expect(m.channel == 0)
            #expect(m.tick % 120 == (n.slot % 2 == 1 ? swingTicks : 0))
            #expect(m.velocity == SongMIDI.velocity(n))
        }
        #expect(notes[take.line.notes.count].tick == 8 * 16 * 120, "second loop starts after 8 bars")
    }

    @Test func conductorHasTempoMeterAndChordMarkers() {
        let track = SongMIDI.conductorTrack(harmony: harmony, settings: SongSettings(tempo: 100), loops: 1)
        #expect(track.events.contains(MIDIEvent(tick: 0, .tempo(microsecondsPerQuarter: 600_000))))
        #expect(track.events.contains(MIDIEvent(tick: 0, .timeSignature(numerator: 4, denominator: 4))))
        let markers = track.events.compactMap { e -> String? in
            if case .marker(let s) = e.message { return "\(e.tick / 1920).\(e.tick % 1920 / 480 + 1) \(s)" }
            return nil
        }
        #expect(markers == ["0.1 Em7", "1.1 A7", "2.1 Em7", "3.1 A7", "4.1 Cmaj7", "5.1 B7", "6.1 Em7", "7.3 A7"])
    }

    @Test func slapStyleUsesSlapBass() {
        let line = BassLine(bars: 4, style: .slap, fills: [.runUp], lateShifts: 0, notes: [
            BassNote(bar: 0, slot: 0, kind: .note, pitch: 28, dur: 1, root: 28),
        ])
        let track = SongMIDI.bassTrack(line, settings: SongSettings(), loops: 1)
        #expect(track.events.contains(MIDIEvent(tick: 0, .programChange(channel: 0, program: 36))))
    }

    /// The Python reference's own .mid files for fixtures/examples.json
    /// (Tools/make_midi_fixture.py): the Swift writer must give the same notes.
    @Test func matchesPythonWriteMidi() throws {
        struct Entry: Decodable {
            let file: String, bpm: Double, swing: Double, style: BassStyle, fill: FillType
            let late_shifts: Int, notes: [BassNote]
        }
        let dir = Bundle.module.url(forResource: "python_midi", withExtension: nil, subdirectory: "Resources")!
        let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        #expect(entries.count == 12)
        for e in entries {
            let python = try MIDIReader.read(Data(contentsOf: dir.appendingPathComponent(e.file)))
            let line = BassLine(bars: 4, style: e.style, fills: [e.fill], lateShifts: e.late_shifts, notes: e.notes)
            let ours = SongMIDI.bassTrack(line, settings: SongSettings(tempo: e.bpm, swing: e.swing), loops: 2)
            #expect(ours.notes == python.tracks[0].notes, "\(e.file)")
            #expect(python.tracks[0].events.contains(MIDIEvent(tick: 0, .tempo(bpm: e.bpm))), "\(e.file)")
            let program = e.style == .slap ? 36 : 33
            #expect(ours.events.contains(MIDIEvent(tick: 0, .programChange(channel: 0, program: program))))
            #expect(python.tracks[0].events.contains(MIDIEvent(tick: 0, .programChange(channel: 0, program: program))))
        }
    }
}

extension MIDIFile {
    /// As the writer stores it: events in sorted order, each track closed by end-of-track.
    var normalized: MIDIFile {
        MIDIFile(ticksPerQuarter: ticksPerQuarter, tracks: tracks.map { t in
            let sorted = t.events.enumerated()
                .sorted { ($0.element.tick, $0.element.message.sortRank, $0.offset) < ($1.element.tick, $1.element.message.sortRank, $1.offset) }
                .map(\.element)
            return MIDITrack(events: sorted)
        })
    }
}

@Suite struct FullSongMIDITests {
    let harmony = try! HarmonyGrid(text: "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7")

    @Test func allThreePartsRoundTrip() throws {
        let bass = BassGenerator.take(harmony: harmony, style: nil, seed: 5, pool: 120).line
        let horns = HornGenerator.part(harmony: harmony, bass: bass, seed: 5)
        let drums = DrumGenerator.take(bass: bass, seed: 5)
        let file = SongMIDI.file(harmony: harmony, settings: SongSettings(swing: 0.1), bass: bass, horns: horns, drums: drums, loops: 2)
        let back = try MIDIReader.read(MIDIWriter.data(file))
        #expect(back == file.normalized)
        #expect(back.tracks.map(\.name) == ["Groove", "Bass", "Trombone", "Alto Sax", "Trumpet", "Drums"])

        for (voice, track) in back.tracks[2...4].enumerated() {
            let notes = track.notes
            #expect(notes.count == horns.events.count * 2)
            #expect(Set(notes.map(\.channel)) == [GM.hornVoices[voice].channel])
            let first = horns.events.map { $0.pitches[voice] }
            #expect(notes.prefix(first.count).map(\.key) == first)
            for (e, n) in zip(horns.events, notes) {
                #expect(n.velocity == (e.kind == .pad ? 70 : (e.level >= 1 ? 116 : 110)))
                #expect(n.length == (e.kind == .pad ? e.dur * 120 : Int(Double(e.dur * 120) * 0.8)))
            }
        }
        let drumNotes = back.tracks[5].notes
        #expect(drumNotes.count == drums.notes.count * 2)
        #expect(drumNotes.allSatisfy { $0.channel == 9 && [36, 38, 42, 46].contains($0.key) })
    }

    @Test func swellPadsRampCC11() {
        var rng = SeededRNG(seed: 1)
        let part = HornPart(bars: 4, genes: HornGenerator.genes(form: .pads, rng: &rng), events: [
            HornEvent(bar: 0, slot: 0, dur: 15, pitches: [62, 65, 69], kind: .pad, level: 0.4, swell: true),
        ])
        let track = SongMIDI.hornTracks(part, harmony: harmony, settings: SongSettings(), loops: 1)[0]
        let values = track.events.compactMap { e -> Int? in
            if case .controlChange(_, 11, let v) = e.message { return v }
            return nil
        }
        #expect(values.first == 45 && values.last == 90 && values == values.sorted())
    }

    @Test func onePartFiles() {
        let bass = BassGenerator.take(harmony: harmony, style: .finger, seed: 1, pool: 60).line
        let drumsOnly = SongMIDI.file(harmony: harmony, settings: SongSettings(), drums: DrumGenerator.standard(bass: bass))
        #expect(drumsOnly.tracks.map(\.name) == ["Groove", "Drums"])
    }
}
