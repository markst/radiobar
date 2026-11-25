import SwiftUI

struct StationTile: View {
    let station: Station
    let status: RadioPlayer.Status?
    let action: () -> Void

    @State private var isHovering = false

    // MARK: - Body

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                artwork
                    .frame(width: 88, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) { badge }
                    .overlay(alignment: .bottomLeading) { linkMarker }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(status == nil ? Color.primary.opacity(isHovering ? 0.25 : 0.1) : Color.accentColor,
                                          lineWidth: status == nil ? 1 : 3)
                    }
                Text(station.name)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 88)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(station.name)
    }

    // MARK: - Subviews

    @ViewBuilder
    private var artwork: some View {
        if let url = station.artworkURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill().background(.white)
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(hue: station.hue, saturation: 0.45, brightness: 0.55)
            Text(station.initials)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    /// Marks on-demand items (mixes and episodes) so they read differently from live stations.
    @ViewBuilder
    private var linkMarker: some View {
        if !station.isLive {
            Image(systemName: "headphones")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.black.opacity(0.6), in: Circle())
                .padding(5)
        }
    }

    @ViewBuilder
    private var badge: some View {
        switch status {
        case .playing:
            Image(systemName: "waveform")
                .symbolEffect(.variableColor.iterative)
                .badgeStyle()
        case .buffering:
            ProgressView().controlSize(.small).badgeStyle()
        case .paused:
            Image(systemName: "pause.fill").badgeStyle()
        case .stopped, nil:
            EmptyView()
        }
    }
}

// MARK: - Styling

private extension View {
    func badgeStyle() -> some View {
        self
            .font(.caption.bold())
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Color.accentColor, in: Circle())
            .padding(5)
    }
}

private extension Station {
    var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }

    /// Stable per-station tint so fallback tiles are distinguishable.
    var hue: Double {
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }
        return Double(sum) / 360
    }
}
