/// How far takes stray from strict repetition of the 4-bar riff, 0 (a tight loop) to 1
/// (the full variety of the Python reference). Tight is the default (Jason, 2026-12-21).
public enum Variation {
    public static let `default` = 0.2
}

/// How a take is picked from the scored pool (SPEC §4).
public enum BassSelection: Sendable, Equatable {
    /// The highest score.
    case best
    /// Weighted by score among the top `fraction` of the pool, so refreshes differ.
    case weightedTop(fraction: Double)

    public static let refresh = BassSelection.weightedTop(fraction: 0.1)
}

public struct BassTake: Equatable, Sendable {
    public var line: BassLine
    public var score: Double
    public var seed: UInt64
}

extension BassGenerator {
    public static let defaultPool = 600

    /// Builds `pool` candidates from `seed` and scores them, highest first.
    /// `style == nil` is "Any": each candidate samples a style by `samplingWeight`.
    public static func candidates(harmony: HarmonyGrid, style: BassStyle?, seed: UInt64,
                                  variation: Double = Variation.default,
                                  pool: Int = defaultPool) -> [(line: BassLine, score: Double)] {
        var rng = SeededRNG(seed: seed)
        var out: [(line: BassLine, score: Double)] = []
        out.reserveCapacity(pool)
        for _ in 0..<pool {
            let st = style ?? BassStyle.sample(using: &rng)
            let line = buildLine(harmony: harmony, style: st, variation: variation, rng: &rng)
            out.append((line, BassScoring.score(line)))
        }
        // Stable on ties so a seed always gives the same order.
        return out.enumerated()
            .sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
            .map(\.element)
    }

    /// One take, fully determined by `(harmony, style, seed, pool, selection)`.
    public static func take(harmony: HarmonyGrid, style: BassStyle?, seed: UInt64,
                            variation: Double = Variation.default,
                            pool: Int = defaultPool, selection: BassSelection = .refresh) -> BassTake {
        let ranked = candidates(harmony: harmony, style: style, seed: seed, variation: variation, pool: pool)
        switch selection {
        case .best:
            return BassTake(line: ranked[0].line, score: ranked[0].score, seed: seed)
        case .weightedTop(let fraction):
            let top = Array(ranked.prefix(max(1, Int((Double(pool) * fraction).rounded(.up)))))
            // Shift so the weakest of the top group still has weight 1 and the best the most.
            let floor = top.last!.score
            var rng = SeededRNG(seed: seed ^ 0xB055_B055_B055_B055)
            let pick = top[rng.weightedIndex(top.map { $0.score - floor + 1 })]
            return BassTake(line: pick.line, score: pick.score, seed: seed)
        }
    }
}
