import Foundation

struct Station: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var streamURL: URL
    var artworkURL: URL?
    /// Regex applied to the raw ICY/ID3 title. Group 1 is the text shown as now playing;
    /// titles that don't match are ignored, which filters out rotating station promos
    /// (PBS alternates "NOW: <show>" with a "Join today!" promo).
    var titlePattern: String?

    init(id: UUID = UUID(), name: String, streamURL: URL, artworkURL: URL? = nil, titlePattern: String? = nil) {
        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.artworkURL = artworkURL
        self.titlePattern = titlePattern
    }
}

// MARK: - Now playing

extension Station {
    /// Text to show as now playing for a raw stream title, or nil to keep the previous text.
    func nowPlaying(fromStreamTitle raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        guard let titlePattern else { return title }
        guard let regex = try? NSRegularExpression(pattern: titlePattern),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: title)
        else { return nil }
        return String(title[range])
    }
}

// MARK: - Bundled defaults

extension Station {
    static let defaultsResource = "DefaultStations"

    /// Stations shipped in `DefaultStations.json`. A missing or malformed file is a build error, not a runtime state.
    static func bundledDefaults(in bundle: Bundle = .main) -> [Station] {
        guard let url = bundle.url(forResource: defaultsResource, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let stations = try? JSONDecoder().decode([Station].self, from: data)
        else { fatalError("\(defaultsResource).json is missing or invalid in \(bundle.bundlePath)") }
        return stations
    }
}
