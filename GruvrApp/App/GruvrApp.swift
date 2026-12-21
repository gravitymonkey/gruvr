import GruvrUI
import SwiftUI

@main
struct GruvrApp: App {
    var body: some Scene {
        WindowGroup("grüvr") {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}
