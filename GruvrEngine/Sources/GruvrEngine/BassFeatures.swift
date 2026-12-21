/// Measurements of a bass line: port of `shape`, `harmony_connect` and `syncopation` in
/// reference/features.py, generalised from Python's 4-bar loop to any number of 4-bar
/// phrases. Per-bar values divide by the bar count; for 4 bars they equal Python's exactly.
public struct BassFeatures: Equatable, Sendable {
    // shape()
    public var powerShare: Double          // root or 5th, among pitched notes
    public var mainDensity: Double         // pitched notes per bar before the turnaround
    public var turnaroundNotes: Double     // per fill
    public var ghostsPerBar: Double
    public var meanPitchedDuration: Double // "legato" in Python
    // harmony_connect()
    public var rootShare: Double
    public var octaveJumps: Double
    public var otherPitchClasses: Double
    public var stepwise: Double
    public var danglePerBar: Double
    public var leadIns: Double
    public var hasChordChanges: Bool
    // syncopation()
    public var lhl: Double

    /// Longuet-Higgins & Lee metrical weight of each 16th (stronger = higher).
    static let metric = [0, -4, -3, -4, -2, -4, -3, -4, -1, -4, -3, -4, -2, -4, -3, -4]

    public init(_ line: BassLine) {
        let notes = line.notes
        let real = notes.filter(\.isPitched)
        let realCount = max(1, real.count)
        let length = line.length
        let bars = Double(line.bars)
        let rel = real.map { (($0.pitch! - $0.root) % 12 + 12) % 12 }

        // shape
        powerShare = Double(rel.filter { $0 == 0 || $0 == 7 }.count) / Double(realCount)
        let fillBars = Set(line.fillBars)
        let inTurn = { (n: BassNote) in fillBars.contains(n.bar) && n.slot >= 8 }
        let fills = Double(fillBars.count)
        turnaroundNotes = Double(notes.filter(inTurn).count) / max(1, fills)
        // Python's 3.5: four bars less the half bar of fill.
        mainDensity = Double(notes.filter { !inTurn($0) && $0.isPitched }.count) / (bars - 0.5 * fills)
        ghostsPerBar = Double(notes.count - real.count) / bars
        meanPitchedDuration = Double(real.map(\.dur).reduce(0, +)) / Double(realCount)

        // harmony_connect
        rootShare = Double(rel.filter { $0 == 0 }.count) / Double(realCount)
        let pitches = real.map { $0.pitch! }
        let pairs = zip(pitches, pitches.dropFirst())
        octaveJumps = Double(pairs.filter { abs($0 - $1) == 12 }.count) / Double(max(1, real.count - 1))
        var pcsPerBar = 0.0
        for b in 0..<line.bars {
            pcsPerBar += Double(Set(zip(real, rel).filter { $0.0.bar == b && $0.1 != 0 }.map(\.1)).count)
        }
        otherPitchClasses = pcsPerBar / bars
        let looped = pitches + pitches.prefix(1)
        stepwise = Double(zip(looped, looped.dropFirst()).filter { (1...4).contains(abs($0 - $1)) }.count)
            / Double(realCount)

        let onsets = notes.map(\.time).sorted()
        var dangle = 0
        for n in real where n.slot % 4 != 0 {
            let next = onsets.first { $0 > n.time } ?? (length + onsets[0])
            if next - n.time >= 4 { dangle += 1 }
        }
        danglePerBar = Double(dangle) / bars

        var lead = 0
        for b in 0..<line.bars {
            guard let last = real.last(where: { $0.bar == b }),
                  let down = real.first(where: { $0.bar == (b + 1) % line.bars && $0.slot == 0 }) else { continue }
            if last.slot >= 12 && (1...2).contains(abs(last.pitch! - down.pitch!)) { lead += 1 }
        }
        leadIns = Double(lead) / bars
        hasChordChanges = Set(notes.map(\.root)).count > 1

        // syncopation: a note on a weak position followed by silence on a stronger one
        let on = Set(real.map(\.time)).sorted()
        var l = 0
        for (k, t) in on.enumerated() {
            let next = k + 1 < on.count ? on[k + 1] : on[0] + length
            let w = Self.metric[t % 16]
            if let strongest = (t + 1..<next).map({ Self.metric[$0 % 16] }).max(), strongest > w {
                l += strongest - w
            }
        }
        lhl = Double(l) / bars
    }
}
