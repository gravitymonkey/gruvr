import AppKit
import GruvrCommands
import SwiftUI

/// The panel's single-key shortcuts (SPEC §9): space plays and stops, B, H and D refresh the
/// bass, horns and drums. They only act when no text field is being typed in, so a space in
/// the chord pattern or a "b" in "Bb7" stays text.
struct PanelKeys: ViewModifier {
    let controller: Controller
    @State private var monitor: Any?

    static func key(for part: Part) -> String {
        switch part {
        case .bass: "b"
        case .horns: "h"
        case .drums: "d"
        }
    }

    /// The command for a key, or nil if the key isn't a shortcut. Play needs something to
    /// play.
    static func command(for characters: String, isPlaying: Bool, canPlay: Bool) -> Command? {
        switch characters.lowercased() {
        case " ": isPlaying ? .stop : (canPlay ? .play : nil)
        case "b": .refresh(.bass)
        case "h": .refresh(.horns)
        case "d": .refresh(.drums)
        default: nil
        }
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    MainActor.assumeIsolated { handle(event) } ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    /// Whether the key was a shortcut and was used.
    @MainActor private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        guard modifiers.isEmpty, !event.isARepeat,
              let window = event.window, !(window.firstResponder is NSText),
              let characters = event.charactersIgnoringModifiers,
              let command = Self.command(for: characters, isPlaying: controller.transport.isPlaying,
                                         canPlay: controller.doc.arrangement != nil)
        else { return false }
        controller.send(command)
        return true
    }
}
