import SwiftUI

struct ContentView: View {
    @Environment(StationStore.self) private var store
    @Environment(RadioPlayer.self) private var player
    @Environment(SongRecognizer.self) private var recognizer
    @Environment(SpeakerMonitor.self) private var speakers

    private enum Mode: Equatable {
        case browse
        case add
        case edit(Station)
    }

    @State private var mode: Mode = .browse
    @State private var scrub: Double?

    let resolver: ResolverClient

    private let columns = Array(repeating: GridItem(.fixed(88), spacing: 12, alignment: .top), count: 3)

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            switch mode {
            case .browse:
                header
                Divider()
                grid
                Divider()
                if showsRecognition {
                    RecognitionCard()
                    Divider()
                }
                footer
            case .add:
                StationEditor(station: nil, resolve: resolver.resolve, onSave: { store.add($0); mode = .browse }, onCancel: { mode = .browse })
            case .edit(let station):
                StationEditor(station: station, resolve: resolver.resolve, onSave: { store.update($0); mode = .browse }, onCancel: { mode = .browse })
            }
        }
        .frame(width: 328)
        .background { if mode == .browse { pasteShortcut } }
    }

    // MARK: - Header

    private var header: some View {
        @Bindable var player = player
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(text: player.current?.displayName ?? "RadioBar")
                        .font(.headline)
                    if let error = player.errorMessage {
                        MarqueeText(text: error)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    } else {
                        MarqueeText(text: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    // A pasted link that isn't in the grid yet can be kept once the resolver has named it.
                    if let station = player.current, !station.name.isEmpty, !MediaLink.isBandcampAlbum(station.streamURL),
                       !store.stations.contains(where: { $0.id == station.id }) {
                        Button("Save to grid") { store.add(station) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                Spacer(minLength: 0)
                AirPlayButton(player: player.avPlayer)
                    .frame(width: 28, height: 28)
                    .help("AirPlay")
                if let station = player.current {
                    if !station.isLive {
                        if let queue = player.queue {
                            Button { player.previousTrack() } label: { Image(systemName: "backward.end.fill").font(.system(size: 16)) }
                                .buttonStyle(.borderless)
                                .help("Previous track")
                            Button { player.nextTrack() } label: { Image(systemName: "forward.end.fill").font(.system(size: 16)) }
                                .buttonStyle(.borderless)
                                .help("Next track")
                                .disabled(!queue.hasNext)
                        }
                        Button { player.togglePause() } label: {
                            Image(systemName: player.status == .playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 26))
                        }
                        .buttonStyle(.borderless)
                        .help(player.status == .playing ? "Pause" : "Play")
                    }
                    Button { player.toggle(station) } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 26))
                    }
                    .buttonStyle(.borderless)
                    .help("Stop")
                }
            }
            if let progress = player.progress, progress.duration > 0 {
                progressBar(elapsed: progress.progress, duration: progress.duration)
            } else if player.queue != nil {
                // Keeps the header's height steady while the next track loads.
                progressBar(elapsed: 0, duration: 0)
            }
            // AirPlay receivers ignore `AVPlayer.volume`. iOS would use `MPVolumeView` to drive the route's
            // volume, but macOS has no public equivalent, so the slider is disabled and the speaker sets the level.
            HStack(spacing: 6) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $player.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            .disabled(player.isAirPlaying)
            .opacity(player.isAirPlaying ? 0.4 : 1)
            .help(player.isAirPlaying ? "Set the volume on the AirPlay speaker" : "")
            .font(.caption)
        }
        .padding(14)
    }

    private var subtitle: String {
        guard let station = player.current else { return "Pick a station, or paste a link (⌘V)" }
        if let queue = player.queue {
            let item = queue.items[queue.currentIndex]
            let track = "\(queue.currentIndex + 1)/\(queue.items.count) \(item.title)"
            return item.artist.map { "\($0) · \(track)" } ?? track
        }
        if player.status == .buffering && player.nowPlaying == nil { return station.isLive ? "Connecting…" : "Loading…" }
        return player.nowPlaying ?? (station.isLive ? "Live" : "On demand")
    }

    private func progressBar(elapsed: TimeInterval, duration: TimeInterval) -> some View {
        HStack(spacing: 6) {
            Text(Self.format(scrub ?? elapsed))
            Slider(value: Binding(get: { scrub ?? elapsed }, set: { scrub = $0 }), in: 0...max(duration, 1)) { editing in
                if !editing, let value = scrub {
                    player.seek(to: value)
                    scrub = nil
                }
            }
            Text(Self.format(duration))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .disabled(duration <= 0)
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (hours, minutes, secs) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    // MARK: - Grid

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(store.stations) { station in
                    StationTile(station: station, status: status(of: station)) { player.toggle(station) }
                        .contextMenu {
                            Button("Edit…") { mode = .edit(station) }
                            Button("Remove", role: .destructive) {
                                if player.current?.id == station.id { player.stop() }
                                store.remove(station)
                            }
                        }
                }
                addTile
            }
            .padding(14)
        }
        .frame(height: gridHeight)
    }

    private func status(of station: Station) -> RadioPlayer.Status? {
        player.isActive(station) ? player.status : nil
    }

    private var addTile: some View {
        Button { mode = .add } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                    .frame(width: 88, height: 88)
                    .overlay { Image(systemName: "plus").font(.title2).foregroundStyle(.secondary) }
                Text("Add station").font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    /// Fit up to three rows, then scroll.
    private var gridHeight: CGFloat {
        let rows = (store.stations.count + 1 + 2) / 3
        return CGFloat(min(rows, 3)) * 122 + 14
    }

    // MARK: - Paste

    /// ⌘V while browsing plays a pasted SoundCloud, Mixcloud, Bandcamp or NTS link without saving it.
    /// Absent in the editor, where ⌘V must paste into the text fields.
    private var pasteShortcut: some View {
        Button("Paste link", action: pasteLink)
            .keyboardShortcut("v", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    private func pasteLink() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme?.lowercased().hasPrefix("http") == true
        else { return }
        player.playLink(url)
    }

    /// The recognition card is shown once there is an outcome to report.
    private var showsRecognition: Bool {
        switch recognizer.state {
        case .matched, .noMatch, .failed: true
        case .idle, .listening: false
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            ShazamButton()
            SpeakerMenu()
            Spacer()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
