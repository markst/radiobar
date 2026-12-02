import Combine
import SwiftUI

struct StationEditor: View {
    /// nil when adding a new station.
    let station: Station?
    /// Looks up a SoundCloud, Mixcloud, Bandcamp or NTS link; used to validate it and fill in its name and artwork.
    let resolve: (URL) -> AnyPublisher<ResolvedMedia, Error>
    let onSave: (Station) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var streamURL: String
    @State private var artworkURL: String
    @State private var isResolving = false
    @State private var errorMessage: String?
    @State private var resolution: AnyCancellable?

    init(
        station: Station?,
        resolve: @escaping (URL) -> AnyPublisher<ResolvedMedia, Error>,
        onSave: @escaping (Station) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.station = station
        self.resolve = resolve
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: station?.name ?? "")
        _streamURL = State(initialValue: station?.streamURL.absoluteString ?? "")
        _artworkURL = State(initialValue: station?.artworkURL?.absoluteString ?? "")
    }

    private var parsedStream: URL? { Self.webURL(streamURL) }
    private var parsedArtwork: URL? { Self.webURL(artworkURL) }
    private var isLink: Bool { parsedStream.map(MediaLink.isSupported) ?? false }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var artworkIsValid: Bool { artworkURL.trimmingCharacters(in: .whitespaces).isEmpty || parsedArtwork != nil }
    /// Links fill in their own name, so only live streams need one.
    private var canSave: Bool {
        parsedStream != nil && artworkIsValid && (isLink || !trimmedName.isEmpty) && !isResolving
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(station == nil ? "Add station" : "Edit station")
                .font(.headline)

            field(isLink ? "Name (optional)" : "Name", text: $name, prompt: isLink ? "From the link" : "My Station")
            field("Stream or link URL", text: $streamURL, prompt: "https://example.com/stream.aac", invalid: !streamURL.isEmpty && parsedStream == nil)
            Text("Paste a SoundCloud, Mixcloud, Bandcamp track or NTS episode link.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            field("Artwork URL (optional)", text: $artworkURL, prompt: "https://example.com/logo.png", invalid: !artworkIsValid)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)

            HStack {
                Button("Cancel") {
                    resolution = nil
                    onCancel()
                }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isResolving { ProgressView().controlSize(.small) }
                Button(station == nil ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(14)
    }

    // MARK: - Subviews

    private func field(_ title: String, text: Binding<String>, prompt: String, invalid: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(invalid ? Color.red : Color.secondary)
            TextField(title, text: text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
        }
    }

    // MARK: - Actions

    private func save() {
        guard let stream = parsedStream else { return }
        if MediaLink.isBandcampAlbum(stream) {
            errorMessage = "Bandcamp albums can't be saved. Paste the link with ⌘V to play it."
            return
        }
        var result = station ?? Station(name: "", streamURL: stream)
        result.name = trimmedName
        result.streamURL = stream
        result.artworkURL = parsedArtwork
        result.kind = isLink ? .link : .live

        // A link is checked with the resolver before saving, which also supplies a missing name and artwork.
        guard isLink, station?.streamURL != stream || result.name.isEmpty else {
            onSave(result)
            return
        }
        errorMessage = nil
        isResolving = true
        let draft = result
        resolution = resolve(stream)
            .receive(on: DispatchQueue.main)
            .sink { completion in
                isResolving = false
                if case .failure(let error) = completion { errorMessage = error.localizedDescription }
            } receiveValue: { media in
                var result = draft
                if result.name.isEmpty { result.name = media.title ?? stream.host ?? "Mix" }
                if result.artworkURL == nil { result.artworkURL = media.artworkURL }
                onSave(result)
            }
    }

    private static func webURL(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
