import GrooveUI
import SwiftUI

@main
struct GrooveBuilderApp: App {
    var body: some Scene {
        WindowGroup("grüvr") {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}
