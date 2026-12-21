/// Song-wide settings (SPEC §1).
public struct SongSettings: Equatable, Codable, Sendable {
    public var tempo: Double
    /// 0...1: odd 16ths are delayed by `swing` × one 16th (SPEC §2).
    public var swing: Double
    public var key: String

    public init(tempo: Double = 100, swing: Double = 0, key: String = "") {
        self.tempo = tempo
        self.swing = swing
        self.key = key
    }
}

/// General MIDI programs and channels (SPEC §2). Channels and programs count from 0.
public enum GM {
    public static let bassChannel = 0
    public static let drumChannel = 9
    public static let fingerBass = 33
    public static let slapBass = 36

    /// The section, bottom to top: trombone, alto sax, trumpet. Each voice has its own
    /// channel (2, 3 and 4) and track, since one channel can hold only one instrument.
    public static let hornVoices: [(name: String, channel: Int, program: Int)] = [
        ("Trombone", 3, 57), ("Alto Sax", 2, 65), ("Trumpet", 1, 56),
    ]
}

/// Turns takes into MIDI (port of `write_midi` and `velocity` in funkbass.py).
public enum SongMIDI {
    public static let ticksPerQuarter = 480
    static var ticksPerSixteenth: Int { ticksPerQuarter / 4 }

    /// Tick of a 16th, with swing on the odd ones.
    public static func tick(sixteenth t: Int, swing: Double) -> Int {
        t * ticksPerSixteenth + (t % 2 == 1 ? Int(swing * Double(ticksPerSixteenth)) : 0)
    }

    /// Velocity by note kind and position, tuned by ear in the reference.
    public static func velocity(_ n: BassNote) -> Int {
        switch n.kind {
        case .ghost: 40
        case .pop: 118
        case .note: n.slot == 0 ? 112 : (n.slot % 4 == 0 ? 96 : 88)
        }
    }

    /// The tempo, time signature and a chord-symbol marker at every chord change.
    public static func conductorTrack(harmony: HarmonyGrid, settings: SongSettings, loops: Int) -> MIDITrack {
        var events = [
            MIDIEvent(tick: 0, .trackName(settings.key.isEmpty ? "Groove" : "Groove in \(settings.key)")),
            MIDIEvent(tick: 0, .tempo(bpm: settings.tempo)),
            MIDIEvent(tick: 0, .timeSignature(numerator: 4, denominator: 4)),
        ]
        for loop in 0..<loops {
            for t in 0..<harmony.totalSixteenths where t == 0 || harmony.isChange(at: t) {
                let tick = tick(sixteenth: loop * harmony.totalSixteenths + t, swing: settings.swing)
                events.append(MIDIEvent(tick: tick, .marker(harmony.chord(at: t).symbol)))
            }
        }
        return MIDITrack(events: events)
    }

    /// The bass on channel 1: finger bass, or slap bass for the slap style. Ghost notes
    /// sound the root, short and soft; other notes last 85% of their length.
    public static func bassTrack(_ line: BassLine, settings: SongSettings, loops: Int) -> MIDITrack {
        let ch = GM.bassChannel
        var events = [
            MIDIEvent(tick: 0, .trackName("Bass")),
            MIDIEvent(tick: 0, .programChange(channel: ch, program: line.style == .slap ? GM.slapBass : GM.fingerBass)),
        ]
        let t16 = ticksPerSixteenth
        for loop in 0..<loops {
            for n in line.notes {
                let start = tick(sixteenth: loop * line.length + n.time, swing: settings.swing)
                let key = n.pitch ?? n.root
                let length = n.kind == .ghost ? t16 / 3 : Int(Double(n.dur * t16) * 0.85)
                events.append(MIDIEvent(tick: start, .noteOn(channel: ch, key: key, velocity: velocity(n))))
                events.append(MIDIEvent(tick: start + length, .noteOff(channel: ch, key: key)))
            }
        }
        return MIDITrack(events: events)
    }

    /// Horn tracks, one per voice (SPEC §5.5). Stabs: velocity 110 (the turnaround hits a
    /// little harder), 80% of their length. Held chords: velocity 70, held to their end (a
    /// 16th before the next event), with a CC11 swell from 45 to 90 when the part swells.
    public static func hornTracks(_ part: HornPart, harmony: HarmonyGrid, settings: SongSettings, loops: Int) -> [MIDITrack] {
        let t16 = ticksPerSixteenth
        let length = harmony.totalSixteenths
        return GM.hornVoices.enumerated().map { voice, v in
            var events = [
                MIDIEvent(tick: 0, .trackName(v.name)),
                MIDIEvent(tick: 0, .programChange(channel: v.channel, program: v.program)),
            ]
            for loop in 0..<loops {
                for e in part.events {
                    let start = tick(sixteenth: loop * length + e.time, swing: settings.swing)
                    let key = e.pitches[voice]
                    switch e.kind {
                    case .stab:
                        let ticks = max(1, Int(Double(e.dur * t16) * 0.8))
                        events.append(MIDIEvent(tick: start, .controlChange(channel: v.channel, controller: 11, value: 127)))
                        events.append(MIDIEvent(tick: start, .noteOn(channel: v.channel, key: key, velocity: e.level >= 1 ? 116 : 110)))
                        events.append(MIDIEvent(tick: start + ticks, .noteOff(channel: v.channel, key: key)))
                    case .pad:
                        let ticks = e.dur * t16
                        if e.swell {
                            for k in 0...e.dur {
                                let value = 45 + (90 - 45) * k / max(1, e.dur)
                                events.append(MIDIEvent(tick: start + k * t16,
                                                        .controlChange(channel: v.channel, controller: 11, value: value)))
                            }
                        } else {
                            events.append(MIDIEvent(tick: start, .controlChange(channel: v.channel, controller: 11, value: 127)))
                        }
                        events.append(MIDIEvent(tick: start, .noteOn(channel: v.channel, key: key, velocity: 70)))
                        events.append(MIDIEvent(tick: start + ticks, .noteOff(channel: v.channel, key: key)))
                    }
                }
            }
            return MIDITrack(events: events)
        }
    }

    /// Drums on channel 10, short hits.
    public static func drumTrack(_ part: DrumPart, settings: SongSettings, loops: Int) -> MIDITrack {
        let ch = GM.drumChannel
        var events = [MIDIEvent(tick: 0, .trackName("Drums"))]
        for loop in 0..<loops {
            for n in part.notes {
                let start = tick(sixteenth: loop * part.bars * Grid.slotsPerBar + n.time, swing: settings.swing)
                events.append(MIDIEvent(tick: start, .noteOn(channel: ch, key: n.hit.key, velocity: n.velocity)))
                events.append(MIDIEvent(tick: start + ticksPerSixteenth / 2, .noteOff(channel: ch, key: n.hit.key)))
            }
        }
        return MIDITrack(events: events)
    }

    /// A type-1 file: the conductor track, then the parts given (pass one part for a
    /// one-part file).
    public static func file(harmony: HarmonyGrid, settings: SongSettings, bass: BassLine? = nil,
                            horns: HornPart? = nil, drums: DrumPart? = nil, loops: Int = 1) -> MIDIFile {
        var tracks = [conductorTrack(harmony: harmony, settings: settings, loops: loops)]
        if let bass { tracks.append(bassTrack(bass, settings: settings, loops: loops)) }
        if let horns { tracks += hornTracks(horns, harmony: harmony, settings: settings, loops: loops) }
        if let drums { tracks.append(drumTrack(drums, settings: settings, loops: loops)) }
        return MIDIFile(ticksPerQuarter: ticksPerQuarter, tracks: tracks)
    }
}
