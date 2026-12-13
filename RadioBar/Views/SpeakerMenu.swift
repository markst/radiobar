import SwiftUI

/// Picks the network speaker whose playback the header shows.
struct SpeakerMenu: View {
    @Environment(SpeakerMonitor.self) private var monitor

    // MARK: - Body

    var body: some View {
        Menu {
            if monitor.speakers.isEmpty {
                Text("No speakers found")
            }
            ForEach(monitor.speakers) { speaker in
                Button { monitor.select(speaker) } label: {
                    if speaker.id == monitor.selectedID {
                        Label(speaker.name, systemImage: "checkmark")
                    } else {
                        Text(speaker.name)
                    }
                }
            }
            Divider()
            Button("None") { monitor.select(nil) }
                .disabled(monitor.selectedID == nil)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "hifispeaker")
                if let name = monitor.selectedName {
                    Text(name)
                        .lineLimit(1)
                        .frame(maxWidth: 120, alignment: .leading)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.caption)
        .foregroundStyle(isUnreachable ? Color.red : Color.secondary)
        .help(help)
        .onAppear { monitor.startBrowsing() }
    }

    // MARK: - Helpers

    private var isUnreachable: Bool { monitor.state == .unreachable }

    private var help: String {
        guard let name = monitor.selectedName else { return "Show what a speaker is playing" }
        return isUnreachable ? "Can't reach \(name)" : name
    }
}
