/// A Standard MIDI File in memory: what the app exports and what the sequencer plays, so
/// what you hear is what you export (SPEC §2). No CoreMIDI or audio: plain bytes.
public struct MIDIFile: Equatable, Sendable {
    public var ticksPerQuarter: Int
    public var tracks: [MIDITrack]

    public init(ticksPerQuarter: Int = 480, tracks: [MIDITrack]) {
        self.ticksPerQuarter = ticksPerQuarter
        self.tracks = tracks
    }

    public var ticksPerSixteenth: Int { ticksPerQuarter / 4 }
}

public struct MIDITrack: Equatable, Sendable {
    public var events: [MIDIEvent]

    public init(events: [MIDIEvent] = []) {
        self.events = events
    }

    /// The track's name, from its first track-name meta event.
    public var name: String? {
        for e in events { if case .trackName(let n) = e.message { return n } }
        return nil
    }

    /// Notes rebuilt from note-on/note-off pairs, in start order.
    public var notes: [MIDINote] {
        var open: [Int: [(tick: Int, velocity: Int)]] = [:]   // key = channel*128 + key
        var out: [MIDINote] = []
        for e in events {
            switch e.message {
            case .noteOn(let ch, let key, let vel) where vel > 0:
                open[ch * 128 + key, default: []].append((e.tick, vel))
            case .noteOn(let ch, let key, _), .noteOff(let ch, let key):
                guard var stack = open[ch * 128 + key], !stack.isEmpty else { continue }
                let start = stack.removeFirst()
                open[ch * 128 + key] = stack
                out.append(MIDINote(channel: ch, key: key, velocity: start.velocity, tick: start.tick,
                                    length: e.tick - start.tick))
            default:
                continue
            }
        }
        return out.sorted { ($0.tick, $0.key) < ($1.tick, $1.key) }
    }
}

public struct MIDINote: Equatable, Hashable, Sendable {
    public var channel: Int
    public var key: Int
    public var velocity: Int
    public var tick: Int
    public var length: Int

    public init(channel: Int, key: Int, velocity: Int, tick: Int, length: Int) {
        self.channel = channel
        self.key = key
        self.velocity = velocity
        self.tick = tick
        self.length = length
    }
}

public struct MIDIEvent: Equatable, Sendable {
    public var tick: Int
    public var message: MIDIMessage

    public init(tick: Int, _ message: MIDIMessage) {
        self.tick = tick
        self.message = message
    }
}

/// Channels count from 0 (MIDI channel 1 is 0, drums on channel 10 is 9).
public enum MIDIMessage: Equatable, Sendable {
    case noteOn(channel: Int, key: Int, velocity: Int)
    case noteOff(channel: Int, key: Int)
    case controlChange(channel: Int, controller: Int, value: Int)
    case programChange(channel: Int, program: Int)
    case tempo(microsecondsPerQuarter: Int)
    case timeSignature(numerator: Int, denominator: Int)
    case trackName(String)
    case marker(String)
    case endOfTrack

    /// Order at the same tick: setup first, then note-offs before note-ons so a repeated
    /// note isn't cut by its own release.
    var sortRank: Int {
        switch self {
        case .trackName, .tempo, .timeSignature: 0
        case .marker: 1
        case .programChange, .controlChange: 2
        case .noteOff: 3
        case .noteOn: 4
        case .endOfTrack: 5
        }
    }
}

extension MIDIMessage {
    public static func tempo(bpm: Double) -> MIDIMessage {
        .tempo(microsecondsPerQuarter: Int(60_000_000 / bpm))   // truncated, as in the reference
    }
}
