import SwiftUI

/// Identifies the song that is playing. Pulses while it listens.
struct ShazamButton: View {
    @Environment(SongRecognizer.self) private var recognizer
    @Environment(RadioPlayer.self) private var player

    @State private var ringExpanded = false

    private var isListening: Bool { recognizer.state == .listening }
    private var isEnabled: Bool { isListening || player.status == .playing }

    // MARK: - Body

    var body: some View {
        HStack(spacing: 6) {
            Button(action: recognizer.toggle) {
                Image(systemName: isListening ? "shazam.logo.fill" : "shazam.logo")
                    .font(.system(size: 18))
                    .foregroundStyle(isListening ? Color.accentColor : Color.secondary)
                    .symbolEffect(.pulse, options: .repeating, isActive: isListening)
                    .frame(width: 24, height: 24)
                    .background { ring }
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .help(help)

            if isListening {
                Text("Listening…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Subviews

    /// A ring that grows and fades out from behind the icon while listening.
    @ViewBuilder
    private var ring: some View {
        if isListening {
            Circle()
                .stroke(Color.accentColor, lineWidth: 2)
                .scaleEffect(ringExpanded ? 1.6 : 1)
                .opacity(ringExpanded ? 0 : 0.6)
                .onAppear {
                    ringExpanded = false
                    withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) {
                        ringExpanded = true
                    }
                }
        }
    }

    private var help: String {
        if isListening { return "Stop listening" }
        return isEnabled ? "Identify song" : "Play something to identify it"
    }
}
