import SwiftUI

struct StationEditor: View {
    /// nil when adding a new station.
    let station: Station?
    let onSave: (Station) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var streamURL: String
    @State private var artworkURL: String

    init(station: Station?, onSave: @escaping (Station) -> Void, onCancel: @escaping () -> Void) {
        self.station = station
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: station?.name ?? "")
        _streamURL = State(initialValue: station?.streamURL.absoluteString ?? "")
        _artworkURL = State(initialValue: station?.artworkURL?.absoluteString ?? "")
    }

    private var parsedStream: URL? { Self.webURL(streamURL) }
    private var parsedArtwork: URL? { Self.webURL(artworkURL) }
    private var artworkIsValid: Bool { artworkURL.trimmingCharacters(in: .whitespaces).isEmpty || parsedArtwork != nil }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && parsedStream != nil && artworkIsValid
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(station == nil ? "Add station" : "Edit station")
                .font(.headline)

            field("Name", text: $name, prompt: "My Station")
            field("Stream URL", text: $streamURL, prompt: "https://example.com/stream.aac", invalid: !streamURL.isEmpty && parsedStream == nil)
            field("Artwork URL (optional)", text: $artworkURL, prompt: "https://example.com/logo.png", invalid: !artworkIsValid)

            Spacer(minLength: 0)

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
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
        var result = station ?? Station(name: "", streamURL: stream)
        result.name = name.trimmingCharacters(in: .whitespaces)
        result.streamURL = stream
        result.artworkURL = parsedArtwork
        onSave(result)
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
