/// Port of `score()` in reference/funkbass.py (SPEC §4.9). Every term and weight is tuned
/// by ear; keep them exact. A parity test checks this against Python's scores. Python
/// scores 4-bar loops; longer sections use the same terms per bar.
public enum BassScoring {
    public static func score(_ line: BassLine) -> Double {
        let notes = line.notes
        let real = notes.filter(\.isPitched)
        let f = BassFeatures(line)
        let bars = Double(line.bars)
        var s = 0.0

        let perBar = Double(notes.count) / bars
        s -= abs(perBar - (line.style == .sparse ? 6.5 : 9)) * 0.6

        // Syncopation up to a sweet spot (round 9: at 4-5 the less syncopated line won 7 of 8).
        s += 1.2 * min(f.lhl, 3.75) - 2.0 * max(0, f.lhl - 4.0)
        s -= 0.8 * max(0, f.mainDensity - 5.5)                // pitched notes per bar
        s += 0.2 * min(f.ghostsPerBar, 3)                     // ghosts: mildly good
        s -= 2.0 * max(0, f.meanPitchedDuration - 1.3)        // short: staccato won 4-0
        s += 0.8 * Double(line.lateShifts) - 0.4 * Double(line.earlyShifts)   // laid back, not pushed

        let ps = real.map { $0.pitch! }
        let leaps = zip(ps, ps.dropFirst()).map { abs($0 - $1) }
        if !leaps.isEmpty {
            let mean = Double(leaps.reduce(0, +)) / Double(leaps.count)
            s -= max(0, mean - 7) * 0.8                       // not too jumpy
            s += leaps.contains(12) ? 0.3 : 0                 // one octave jump is fine...
            s += leaps.contains(1) ? 0.5 : 0                  // a chromatic step somewhere
        }
        s += Double(min(Set(ps.map { $0 % 12 }).count, 5)) * 0.3   // some pitch variety

        var run = 1, maxRun = 1
        for (a, b) in zip(ps, ps.dropFirst()) {
            run = a == b ? run + 1 : 1
            maxRun = max(maxRun, run)
        }
        s -= Double(max(0, maxRun - 3)) * 1.0                 // not one-note mush

        let beat3 = notes.filter { $0.slot == 8 || $0.slot == 9 }.count
        s += 0.4 * (bars - Double(beat3)) / bars              // leave air around beat 3

        // Harmony and connection (Jason, round 3).
        s -= max(0, f.rootShare - 0.45) * 6                   // root/octave pumping
        s -= f.octaveJumps * 4                                // octave bouncing: fewer won 25 of 31
        s -= max(0, 2 - f.otherPitchClasses) * 1.5            // 2+ tones besides the root per bar
        s += f.stepwise * 4                                   // notes connect by step or third
        s += f.leadIns * 2                                    // bars lead into the next downbeat
        s -= f.danglePerBar * 1.0                             // off-beat notes left hanging
        s -= f.hasChordChanges ? 0 : 1.0                      // one-chord vamps read as static

        let ghostRatio = Double(notes.count - real.count) / Double(max(1, notes.count))
        s += (0.1...0.35).contains(ghostRatio) ? 1.0 : 0      // some ghost-note texture...
        s -= max(0, ghostRatio - 0.35) * 10                   // ...but mostly real notes

        let need = line.style == .sparse ? 3.0 : 4.5
        s -= max(0, need - Double(real.count) / bars) * 2
        return s
    }
}
