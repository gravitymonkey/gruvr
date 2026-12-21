/// The three parts grüvr generates.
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

/// Parts key dictionaries as JSON objects, e.g. `{"bass": ..., "horns": ...}`.
extension Part: CodingKeyRepresentable {}
