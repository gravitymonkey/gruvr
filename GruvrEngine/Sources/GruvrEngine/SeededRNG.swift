/// SplitMix64: the one random generator the engine uses, so every take is reproducible
/// from its seed (SPEC §2). Never use `SystemRandomNumberGenerator` in the engine.
public struct SeededRNG: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1), like Python's `random.random()`.
    public mutating func unit() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    /// Uniform integer in `range`.
    public mutating func int(in range: Range<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    /// Uniform pick, like `random.choice`.
    public mutating func choice<T>(_ items: [T]) -> T {
        precondition(!items.isEmpty, "choice from an empty list")
        return items[int(in: 0..<items.count)]
    }

    /// Weighted index, like `random.choices(range(n), weights=w)[0]`.
    public mutating func weightedIndex(_ weights: [Double]) -> Int {
        let total = weights.reduce(0, +)
        precondition(total > 0, "weights must sum to more than zero")
        var x = unit() * total
        for (i, w) in weights.enumerated() {
            x -= w
            if x < 0 { return i }
        }
        return weights.count - 1
    }

    /// Weighted pick of a key, like `wchoice` in funkbass.py.
    public mutating func weighted<T>(_ pairs: [(T, Double)]) -> T {
        pairs[weightedIndex(pairs.map(\.1))].0
    }

    /// `k` distinct items in random order, like `random.sample`.
    public mutating func sample<T>(_ items: [T], _ k: Int) -> [T] {
        precondition(k <= items.count, "sample larger than population")
        var pool = items
        var out: [T] = []
        for _ in 0..<k {
            out.append(pool.remove(at: int(in: 0..<pool.count)))
        }
        return out
    }
}
