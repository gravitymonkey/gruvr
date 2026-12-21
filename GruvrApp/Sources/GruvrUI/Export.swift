import AppKit
import Foundation
import GruvrCommands
import GruvrEngine
import UniformTypeIdentifiers

/// MIDI export (SPEC §1 step 5): a type-1 file with the tempo and chord markers, either the
/// whole arrangement in one file or one file per part. It's built from the same MIDI data
/// as playback, so what you hear is what you export. Every part goes in, whatever is muted.
public enum Export {
    public struct File: Equatable {
        public var name: String
        public var data: Data
    }

    /// The suggested file name, without the extension.
    public static func baseName(bars: Int, settings: SongSettings) -> String {
        "grüvr \(bars) bars \(Int(settings.tempo.rounded())) bpm"
    }

    /// The files to write for `baseName`: one file, or `<base> bass/horns/drums.mid`.
    public static func files(_ a: Arrangement, settings: SongSettings, baseName: String, perPart: Bool) -> [File] {
        guard perPart else {
            return [File(name: "\(baseName).mid", data: PlaybackFile.data(a, settings: settings))]
        }
        func file(_ part: Part, bass: BassLine? = nil, horns: HornPart? = nil, drums: DrumPart? = nil) -> File {
            let midi = SongMIDI.file(harmony: a.harmony, settings: settings, bass: bass, horns: horns, drums: drums)
            return File(name: "\(baseName) \(part.title.lowercased()).mid", data: MIDIWriter.data(midi))
        }
        return [file(.bass, bass: a.bass), file(.horns, horns: a.horns), file(.drums, drums: a.drums)]
    }

    /// Asks where to save, starting in Downloads, then writes the files (with `perPart`,
    /// the three part files beside each other, named from what was typed). Returns an error
    /// message, or nil when saved or cancelled.
    @MainActor
    public static func run(_ a: Arrangement, bars: Int, settings: SongSettings, perPart split: Bool) -> String? {
        let panel = NSSavePanel()
        panel.title = "Export MIDI"
        panel.prompt = "Export"
        panel.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .midi]
        panel.nameFieldStringValue = baseName(bars: bars, settings: settings) + ".mid"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        do {
            for f in files(a, settings: settings, baseName: base, perPart: split) {
                try f.data.write(to: folder.appendingPathComponent(f.name), options: .atomic)
            }
            NSWorkspace.shared.activateFileViewerSelecting([split ? folder.appendingPathComponent("\(base) bass.mid") : url])
            return nil
        } catch {
            return "Couldn't export: \(error.localizedDescription)"
        }
    }
}
