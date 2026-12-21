import Foundation

public enum MIDIWriter {
    /// A type-1 Standard MIDI File (type 0 if there's one track). Events in each track are
    /// sorted by tick (stable, setup before note-offs before note-ons) and an end-of-track
    /// is added after the last one.
    public static func data(_ file: MIDIFile) -> Data {
        var out = Data("MThd".utf8)
        out.append(be32(6))
        out.append(be16(file.tracks.count == 1 ? 0 : 1))
        out.append(be16(file.tracks.count))
        out.append(be16(file.ticksPerQuarter))
        for track in file.tracks {
            let body = encode(track)
            out.append(contentsOf: Array("MTrk".utf8))
            out.append(be32(body.count))
            out.append(body)
        }
        return out
    }

    public static func write(_ file: MIDIFile, to url: URL) throws {
        try data(file).write(to: url)
    }

    static func encode(_ track: MIDITrack) -> Data {
        let events = track.events.filter { $0.message != .endOfTrack }
            .enumerated()
            .sorted { a, b in
                (a.element.tick, a.element.message.sortRank, a.offset) < (b.element.tick, b.element.message.sortRank, b.offset)
            }
            .map(\.element)
        var out = Data()
        var last = 0
        for e in events {
            out.append(vlq(e.tick - last))
            out.append(bytes(e.message))
            last = e.tick
        }
        out.append(vlq(0))
        out.append(bytes(.endOfTrack))
        return out
    }

    static func bytes(_ m: MIDIMessage) -> Data {
        switch m {
        case .noteOn(let ch, let key, let vel): Data([0x90 | UInt8(ch), UInt8(key), UInt8(vel)])
        case .noteOff(let ch, let key): Data([0x80 | UInt8(ch), UInt8(key), 0])
        case .controlChange(let ch, let c, let v): Data([0xB0 | UInt8(ch), UInt8(c), UInt8(v)])
        case .programChange(let ch, let p): Data([0xC0 | UInt8(ch), UInt8(p)])
        case .tempo(let us): meta(0x51, Data([UInt8(us >> 16 & 0xFF), UInt8(us >> 8 & 0xFF), UInt8(us & 0xFF)]))
        case .timeSignature(let n, let d):
            meta(0x58, Data([UInt8(n), UInt8(d.trailingZeroBitCount), 24, 8]))
        case .trackName(let s): meta(0x03, Data(s.utf8))
        case .marker(let s): meta(0x06, Data(s.utf8))
        case .endOfTrack: meta(0x2F, Data())
        }
    }

    static func meta(_ type: UInt8, _ payload: Data) -> Data {
        Data([0xFF, type]) + vlq(payload.count) + payload
    }

    static func vlq(_ value: Int) -> Data {
        precondition(value >= 0, "negative delta time")
        var v = value
        var bytes = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        return Data(bytes.reversed())
    }

    static func be16(_ v: Int) -> Data { Data([UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]) }
    static func be32(_ v: Int) -> Data { Data((0..<4).map { UInt8(v >> (24 - 8 * $0) & 0xFF) }) }
}

public enum MIDIReadError: Error, Equatable, Sendable {
    case notAMIDIFile
    case truncated
    case unsupported(String)
}

/// Reads a Standard MIDI File back: used by the round-trip tests and to check exports.
/// Handles running status; skips SysEx and meta events it doesn't model.
public enum MIDIReader {
    public static func read(_ data: Data) throws(MIDIReadError) -> MIDIFile {
        var r = ByteReader(bytes: [UInt8](data))
        guard try r.ascii(4) == "MThd", try r.u32() == 6 else { throw .notAMIDIFile }
        _ = try r.u16()   // format
        let count = try r.u16()
        let division = try r.u16()
        guard division & 0x8000 == 0 else { throw .unsupported("SMPTE time division") }
        var tracks: [MIDITrack] = []
        for _ in 0..<count {
            guard try r.ascii(4) == "MTrk" else { throw .notAMIDIFile }
            let length = try r.u32()
            var t = ByteReader(bytes: try r.take(length))
            tracks.append(try readTrack(&t))
        }
        return MIDIFile(ticksPerQuarter: division, tracks: tracks)
    }

    static func readTrack(_ r: inout ByteReader) throws(MIDIReadError) -> MIDITrack {
        var events: [MIDIEvent] = []
        var tick = 0
        var status: UInt8 = 0
        while !r.atEnd {
            tick += try r.vlq()
            var b = try r.u8()
            if b == 0xFF {
                let type = try r.u8()
                let payload = try r.take(try r.vlq())
                switch type {
                case 0x51 where payload.count == 3:
                    events.append(MIDIEvent(tick: tick, .tempo(microsecondsPerQuarter:
                        Int(payload[0]) << 16 | Int(payload[1]) << 8 | Int(payload[2]))))
                case 0x58 where payload.count >= 2:
                    events.append(MIDIEvent(tick: tick, .timeSignature(numerator: Int(payload[0]), denominator: 1 << Int(payload[1]))))
                case 0x03:
                    events.append(MIDIEvent(tick: tick, .trackName(String(decoding: payload, as: UTF8.self))))
                case 0x06:
                    events.append(MIDIEvent(tick: tick, .marker(String(decoding: payload, as: UTF8.self))))
                case 0x2F:
                    return MIDITrack(events: events)
                default:
                    break
                }
                continue
            }
            if b == 0xF0 || b == 0xF7 {
                _ = try r.take(try r.vlq())
                continue
            }
            if b & 0x80 != 0 {
                status = b
                b = try r.u8()
            } else if status == 0 {
                throw .unsupported("running status with no status byte")
            }
            let ch = Int(status & 0x0F)
            switch status & 0xF0 {
            case 0x80:
                _ = try r.u8()
                events.append(MIDIEvent(tick: tick, .noteOff(channel: ch, key: Int(b))))
            case 0x90:
                let v = Int(try r.u8())
                events.append(MIDIEvent(tick: tick, v == 0 ? .noteOff(channel: ch, key: Int(b))
                                                           : .noteOn(channel: ch, key: Int(b), velocity: v)))
            case 0xB0:
                events.append(MIDIEvent(tick: tick, .controlChange(channel: ch, controller: Int(b), value: Int(try r.u8()))))
            case 0xC0:
                events.append(MIDIEvent(tick: tick, .programChange(channel: ch, program: Int(b))))
            case 0xA0, 0xE0:
                _ = try r.u8()
            case 0xD0:
                break
            default:
                throw .unsupported(String(format: "status byte %02X", status))
            }
        }
        return MIDITrack(events: events)
    }
}

struct ByteReader {
    let bytes: [UInt8]
    var pos = 0

    var atEnd: Bool { pos >= bytes.count }

    mutating func u8() throws(MIDIReadError) -> UInt8 {
        guard pos < bytes.count else { throw .truncated }
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func take(_ n: Int) throws(MIDIReadError) -> [UInt8] {
        guard n >= 0, pos + n <= bytes.count else { throw .truncated }
        defer { pos += n }
        return Array(bytes[pos..<pos + n])
    }

    mutating func u16() throws(MIDIReadError) -> Int {
        let b = try take(2)
        return Int(b[0]) << 8 | Int(b[1])
    }

    mutating func u32() throws(MIDIReadError) -> Int {
        try take(4).reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func ascii(_ n: Int) throws(MIDIReadError) -> String {
        String(decoding: try take(n), as: UTF8.self)
    }

    mutating func vlq() throws(MIDIReadError) -> Int {
        var v = 0
        for _ in 0..<4 {
            let b = try u8()
            v = v << 7 | Int(b & 0x7F)
            if b & 0x80 == 0 { return v }
        }
        throw .unsupported("variable-length value over 4 bytes")
    }
}
