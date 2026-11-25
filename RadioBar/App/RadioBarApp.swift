import SwiftUI

@main
struct RadioBarApp: App {
    @State private var store = StationStore(defaults: Station.bundledDefaults())
    @State private var player: RadioPlayer
    private let resolver: ResolverClient

    init() {
        let resolver = ResolverClient()
        self.resolver = resolver
        _player = State(initialValue: RadioPlayer(resolver: resolver))
    }

    // MARK: - Scene

    var body: some Scene {
        MenuBarExtra {
            ContentView(resolver: resolver)
                .environment(store)
                .environment(player)
        } label: {
            Image(systemName: player.status == .stopped ? "radio" : "dot.radiowaves.left.and.right")
        }
        .menuBarExtraStyle(.window)
    }
}
