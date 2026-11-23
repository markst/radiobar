import SwiftUI

@main
struct RadioBarApp: App {
    @State private var store = StationStore(defaults: Station.bundledDefaults())
    @State private var player = RadioPlayer()

    // MARK: - Scene

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environment(store)
                .environment(player)
        } label: {
            Image(systemName: player.status == .stopped ? "radio" : "dot.radiowaves.left.and.right")
        }
        .menuBarExtraStyle(.window)
    }
}
