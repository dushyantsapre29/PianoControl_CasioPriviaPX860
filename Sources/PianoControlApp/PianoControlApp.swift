import SwiftUI
@testable import PianoControl

@main
struct PianoControlApp: App {
    // Plain `let` ownership instead of `@StateObject` (the Command Line
    // Tools toolchain lacks the SwiftUI macro plugin). `ContentView` holds
    // these via `@ObservedObject`, so published changes still update the UI.
    private let midi = MIDIManager()
    private let presets = PresetStore()
    private let ui = DashboardState()

    var body: some Scene {
        WindowGroup("PX-860 Studio") {
            ContentView(midi: midi, presets: presets, ui: ui)
        }
        .defaultSize(width: 980, height: 760)
        .windowToolbarStyle(.unifiedCompact)
    }
}
