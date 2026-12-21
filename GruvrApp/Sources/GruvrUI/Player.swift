import AVFoundation
import GruvrCommands
import GruvrEngine
import Observation

/// The MIDI the player loads, built exactly as for export (SPEC §2: what you hear is what
/// you export). Always the same six tracks, so the player can map them to samplers.
public enum PlaybackFile {
    /// Tracks after the conductor: Bass, Trombone, Alto Sax, Trumpet, Drums.
    public static let partTracks = 5

    public static func data(_ a: Arrangement, settings: SongSettings) -> Data {
        MIDIWriter.data(SongMIDI.file(harmony: a.harmony, settings: settings, bass: a.bass, horns: a.horns,
                                      drums: a.drums, loops: 1))
    }

    /// The part each of the five part tracks belongs to.
    public static let trackParts: [Part] = [.bass, .horns, .horns, .horns, .drums]
}

/// Plays an arrangement through macOS's built-in General MIDI bank, looping.
@MainActor
@Observable
public final class Player {
    public private(set) var isPlaying = false
    public var loop = true { didSet { applyLoop() } }
    public private(set) var errorMessage: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var samplers: [AVAudioUnitSampler] = []
    @ObservationIgnored private var sequencer: AVAudioSequencer?
    @ObservationIgnored private var lengthInBeats: Double = 16
    @ObservationIgnored private var bassProgram: UInt8 = 255

    static let soundBank = URL(fileURLWithPath:
        "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    public init() {
        // Bass, trombone, alto sax, trumpet, drums: the order of the part tracks.
        samplers = (0..<PlaybackFile.partTracks).map { _ in AVAudioUnitSampler() }
        for s in samplers {
            engine.attach(s)
            engine.connect(s, to: engine.mainMixerNode, format: nil)
        }
        do {
            for (i, voice) in GM.hornVoices.enumerated() {
                try load(samplers[1 + i], program: voice.program)
            }
            try samplers[4].loadSoundBankInstrument(at: Self.soundBank, program: 0,
                                                    bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB),
                                                    bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            try setBassProgram(GM.fingerBass)
            try engine.start()
            sequencer = AVAudioSequencer(audioEngine: engine)
        } catch {
            errorMessage = "Couldn't start audio: \(error.localizedDescription)"
        }
    }

    private func load(_ sampler: AVAudioUnitSampler, program: Int) throws {
        try sampler.loadSoundBankInstrument(at: Self.soundBank, program: UInt8(program),
                                            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                                            bankLSB: UInt8(kAUSampler_DefaultBankLSB))
    }

    private func setBassProgram(_ program: Int) throws {
        guard UInt8(program) != bassProgram else { return }
        try load(samplers[0], program: program)
        bassProgram = UInt8(program)
    }

    /// Where the playhead is, in 16ths from the start of the section.
    public var positionInSixteenths: Double {
        guard let sequencer, isPlaying else { return 0 }
        let beats = sequencer.currentPositionInBeats
        return (loop ? beats.truncatingRemainder(dividingBy: lengthInBeats) : min(beats, lengthInBeats)) * 4
    }

    /// Loads a new arrangement. While playing it carries on from the same spot in the loop.
    public func load(_ a: Arrangement, settings: SongSettings, audible: (Part) -> Bool) {
        guard let sequencer else { return }
        let wasPlaying = isPlaying
        let position = wasPlaying ? positionInSixteenths / 4 : 0
        sequencer.stop()
        do {
            try setBassProgram(a.bass.style == .slap ? GM.slapBass : GM.fingerBass)
            try sequencer.load(from: PlaybackFile.data(a, settings: settings), options: [])
        } catch {
            errorMessage = "Couldn't load the arrangement: \(error.localizedDescription)"
            isPlaying = false
            return
        }
        lengthInBeats = Double(a.harmony.bars * 4)
        let tracks = sequencer.tracks
        let parts = Array(tracks.suffix(PlaybackFile.partTracks))
        for (track, sampler) in zip(parts, samplers) {
            track.destinationAudioUnit = sampler
        }
        for t in tracks.dropLast(PlaybackFile.partTracks) { t.isMuted = true }
        applyLoop()
        updateMutes(audible)
        // A shorter section (e.g. 8 bars to 4) picks up at the same spot within the new loop.
        sequencer.currentPositionInBeats = position.truncatingRemainder(dividingBy: lengthInBeats)
        sequencer.prepareToPlay()
        if wasPlaying { start() }
    }

    public func updateMutes(_ audible: (Part) -> Bool) {
        guard let sequencer else { return }
        for (track, part) in zip(sequencer.tracks.suffix(PlaybackFile.partTracks), PlaybackFile.trackParts) {
            track.isMuted = !audible(part)
        }
    }

    private func applyLoop() {
        guard let sequencer else { return }
        for t in sequencer.tracks {
            t.loopRange = AVBeatRange(start: 0, length: lengthInBeats)
            t.isLoopingEnabled = loop
            t.numberOfLoops = AVMusicTrackLoopCount.forever.rawValue
        }
    }

    public func toggle() {
        isPlaying ? stop() : start()
    }

    public func start() {
        guard let sequencer else { return }
        do {
            if !engine.isRunning { try engine.start() }
            if !loop && sequencer.currentPositionInBeats >= lengthInBeats { sequencer.currentPositionInBeats = 0 }
            try sequencer.start()
            isPlaying = true
        } catch {
            errorMessage = "Couldn't play: \(error.localizedDescription)"
        }
    }

    public func stop() {
        sequencer?.stop()
        sequencer?.currentPositionInBeats = 0
        for s in samplers {
            for ch in 0..<16 { s.sendController(123, withValue: 0, onChannel: UInt8(ch)) }   // all notes off
        }
        isPlaying = false
    }

    /// Stops at the end of the section when not looping.
    public func tick() {
        guard isPlaying, !loop, let sequencer, sequencer.currentPositionInBeats >= lengthInBeats else { return }
        stop()
    }
}
