import GruvrEngine

/// The horn style menu (SPEC §1): Any, Stabs, Call-and-response, Chords + punch.
public enum HornStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case any, stabs, call, punch
    public var id: String { rawValue }

    public var form: HornForm? {
        switch self {
        case .any: nil
        case .stabs: .stabs
        case .call: .call
        case .punch: .padPunch
        }
    }

    public var title: String {
        switch self {
        case .any: "Any"
        case .stabs: "Stabs"
        case .call: "Call-and-response"
        case .punch: "Chords + punch"
        }
    }
}
