import SwiftUI

struct ContentView: View {
    @Environment(StationStore.self) private var store
    @Environment(RadioPlayer.self) private var player

    private enum Mode: Equatable {
        case browse
        case add
        case edit(Station)
    }

    @State private var mode: Mode = .browse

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
                footer
            case .add:
                StationEditor(station: nil, onSave: { store.add($0); mode = .browse }, onCancel: { mode = .browse })
            case .edit(let station):
                StationEditor(station: station, onSave: { store.update($0); mode = .browse }, onCancel: { mode = .browse })
            }
        }
        .frame(width: 328)
    }

    // MARK: - Header

    private var header: some View {
        @Bindable var player = player
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.name ?? "RadioBar")
                        .font(.headline)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(player.errorMessage == nil ? Color.secondary : Color.red)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                AirPlayButton(player: player.avPlayer)
                    .frame(width: 28, height: 28)
                    .help("AirPlay")
                if let station = player.current {
                    Button { player.toggle(station) } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 26))
                    }
                    .buttonStyle(.borderless)
                    .help("Stop")
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $player.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(14)
    }

    private var subtitle: String {
        if let error = player.errorMessage { return error }
        guard player.current != nil else { return "Pick a station" }
        if player.status == .buffering && player.nowPlaying == nil { return "Connecting…" }
        return player.nowPlaying ?? "Live"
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

    // MARK: - Footer

    private var footer: some View {
        HStack {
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
