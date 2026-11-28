import SwiftUI

/// The outcome of the last identification: a match with actions, or a short message.
struct RecognitionCard: View {
    @Environment(SongRecognizer.self) private var recognizer

    // MARK: - Body

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            switch recognizer.state {
            case .matched(let song):
                match(song)
            case .noMatch:
                message("No match. Try again in a moment.", color: .secondary)
            case .failed(let text):
                message(text, color: .red)
            case .idle, .listening:
                EmptyView()
            }
            dismissButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Subviews

    private func match(_ song: RecognizedSong) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AsyncImage(url: song.artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: song.title)
                    .font(.callout.weight(.semibold))
                MarqueeText(text: song.artist ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if let url = song.musicURL {
                        Button("Apple Music") { NSWorkspace.shared.open(url) }
                    }
                    Button(song.isSaved ? "Added" : "Add to Shazam", action: recognizer.addToShazamLibrary)
                        .disabled(song.isSaved)
                }
                .buttonStyle(.link)
                .font(.caption)
                if let error = song.saveError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
        }
    }

    private func message(_ text: String, color: Color) -> some View {
        MarqueeText(text: text)
            .font(.caption)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dismissButton: some View {
        Button(action: recognizer.dismiss) {
            Image(systemName: "xmark").font(.caption)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("Dismiss")
    }
}
