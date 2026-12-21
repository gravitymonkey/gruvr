/// One part's takes, newest last, with back and forward (SPEC §1: keep at least the last 50).
/// A take is its seed: the notes come from `(part, seed, chords, settings)`.
public struct PartHistory: Equatable, Codable, Sendable {
    public static let limit = 100

    public private(set) var seeds: [UInt64]
    public private(set) var index: Int

    public init(seed: UInt64) {
        seeds = [seed]
        index = 0
    }

    public var current: UInt64 { seeds[index] }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index + 1 < seeds.count }
    /// "3 / 7" for the panel.
    public var position: String { "\(index + 1) / \(seeds.count)" }

    /// A new take goes on the end, so going back after a refresh and refreshing again never
    /// loses a take. The oldest drop off past `limit`.
    public mutating func push(_ seed: UInt64) {
        seeds.append(seed)
        if seeds.count > Self.limit { seeds.removeFirst(seeds.count - Self.limit) }
        index = seeds.count - 1
    }

    public mutating func back() {
        if canGoBack { index -= 1 }
    }

    public mutating func forward() {
        if canGoForward { index += 1 }
    }
}

/// What every part panel has (SPEC §1).
public struct PartControls: Equatable, Codable, Sendable {
    public var history: PartHistory
    /// "Refresh all" skips a locked part.
    public var locked = false
    public var muted = false
    public var soloed = false

    public init(seed: UInt64) {
        history = PartHistory(seed: seed)
    }
}

public enum Part: String, CaseIterable, Codable, Sendable, Identifiable {
    case bass, horns, drums
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bass: "Bass"
        case .horns: "Horns"
        case .drums: "Drums"
        }
    }
}
