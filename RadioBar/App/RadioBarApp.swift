import SwiftUI

@main
struct RadioBarApp: App {
    @State private var store = StationStore(defaults: Station.bundledDefaults())
    @State private var player: RadioPlayer
    @State private var recognizer: SongRecognizer
    @State private var speakers = SpeakerMonitor()
    private let resolver: ResolverClient

    init() {
        let resolver = ResolverClient()
        self.resolver = resolver
        let player = RadioPlayer(resolver: resolver)
        _player = State(initialValue: player)
        _recognizer = State(initialValue: SongRecognizer(isExternalPlayback: { player.avPlayer.isExternalPlaybackActive }))
    }

    // MARK: - Scene

    var body: some Scene {
        MenuBarExtra {
            ContentView(resolver: resolver)
                .environment(store)
                .environment(player)
                .environment(recognizer)
                .environment(speakers)
        } label: {
            Image(systemName: player.status == .stopped ? "radio" : "dot.radiowaves.left.and.right")
        }
        .menuBarExtraStyle(.window)
    }
}
