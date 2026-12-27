import SwiftUI

@main
struct FramePulseApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView(state: appState)
        }
    }
}
