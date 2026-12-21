import Foundation

/// The generator models two families (SPEC §3). Major-7 and half-diminished chords are
/// "dom-like" and "min-like": they follow their family's rules with their own chord tones.
public enum ChordFamily: String, Codable, Sendable {
    case min, dom
}

public enum ChordQuality: String, Codable, Sendable, CaseIterable {
    case minor       // m7 m9 m11 m6 m
    case dominant    // 7 9 13 7sus4, plain triad
    case major7      // maj7 maj9 6
    case halfDim     // m7b5 dim

    public var family: ChordFamily {
        switch self {
        case .minor, .halfDim: .min
        case .dominant, .major7: .dom
        }
    }

    /// Semitones from the root (SPEC §3).
    public var scale: [Int] {
        switch self {
        case .minor: [0, 2, 3, 5, 7, 9, 10]
        case .dominant: [0, 2, 4, 5, 7, 9, 10]
        case .major7: [0, 2, 4, 5, 7, 9, 11]
        case .halfDim: [0, 1, 3, 5, 6, 8, 10]
        }
    }

    public var chordTones: [Int] {
        switch self {
        case .minor: [0, 3, 7, 10]
        case .dominant: [0, 4, 7, 10]
        case .major7: [0, 4, 7, 11]
        case .halfDim: [0, 3, 6, 10]
        }
    }

    public var third: Int { chordTones[1] }
    public var fifth: Int { chordTones[2] }
    public var seventh: Int { chordTones[3] }
}

public struct Chord: Hashable, Codable, Sendable, CustomStringConvertible {
    /// Pitch class of the root, 0 = C.
    public var root: Int
    public var quality: ChordQuality
    /// What the user typed, normalised (slash part dropped).
    public var symbol: String

    public init(root: Int, quality: ChordQuality, symbol: String) {
        self.root = root
        self.quality = quality
        self.symbol = symbol
    }

    public var description: String { symbol }
}

public enum ChordParseError: Error, Equatable, Sendable, CustomStringConvertible {
    case empty
    case badRoot(String)
    case unknownQuality(String)
    case badSlashBass(String)

    public var description: String {
        switch self {
        case .empty: "No chord"
        case .badRoot(let s): "Unknown root in “\(s)”"
        case .unknownQuality(let q): "Unknown chord quality “\(q)”"
        case .badSlashBass(let b): "Unknown bass note “\(b)” after the slash"
        }
    }
}

public enum ChordParser {
    static let pitchClasses: [String: Int] = [
        "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "F": 5, "F#": 6, "Gb": 6,
        "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
    ]

    static let qualities: [String: ChordQuality] = [
        "m7": .minor, "m9": .minor, "m11": .minor, "m6": .minor, "m": .minor,
        "7": .dominant, "9": .dominant, "13": .dominant, "7sus4": .dominant, "": .dominant,
        "maj7": .major7, "maj9": .major7, "6": .major7,
        "m7b5": .halfDim, "dim": .halfDim,
    ]

    /// Parses a typed symbol such as `Cm7`, `F#9` or `C7/E`. Slash chords keep only the
    /// chord above the slash (SPEC §3: the bass ignores the slash for now).
    public static func parse(_ text: String) throws(ChordParseError) -> Chord {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw .empty }

        var body = Substring(trimmed)
        if let slash = body.firstIndex(of: "/") {
            let bass = String(body[body.index(after: slash)...])
            guard pitchClasses[bass] != nil else { throw .badSlashBass(bass) }
            body = body[..<slash]
        }

        let (root, rest) = try splitRoot(body)
        guard let quality = qualities[String(rest)] else { throw .unknownQuality(String(rest)) }
        return Chord(root: root, quality: quality, symbol: String(body))
    }

    private static func splitRoot(_ s: Substring) throws(ChordParseError) -> (Int, Substring) {
        guard let first = s.first, ("A"..."G").contains(first) else { throw .badRoot(String(s)) }
        if s.count >= 2 {
            let two = String(s.prefix(2))
            if let pc = pitchClasses[two] { return (pc, s.dropFirst(2)) }
        }
        guard let pc = pitchClasses[String(first)] else { throw .badRoot(String(s)) }
        return (pc, s.dropFirst())
    }
}
