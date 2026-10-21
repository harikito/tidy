import SwiftUI
import AppCore

@main
struct AppMain: App {
    var body: some Scene {
        MenuBarExtra("Untitled App", systemImage: "internaldrive") {
            Text("Untitled App")
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
