import Combine
import Foundation

/// Playable media returned by the stream-resolver service.
struct ResolvedMedia: Decodable, Equatable {
    let streamURL: URL
    let title: String?
    let artist: String?
    let artworkURL: URL?
    let duration: TimeInterval?
    /// When the signed stream URL stops working, if the source says.
    let expiresAt: Date?

    private enum CodingKeys: String, CodingKey {
        case streamURL = "stream_url", title, artist, artworkURL = "artwork_url", duration, expiresAt = "expires_at"
    }

    init(streamURL: URL, title: String? = nil, artist: String? = nil, artworkURL: URL? = nil,
         duration: TimeInterval? = nil, expiresAt: Date? = nil) {
        self.streamURL = streamURL
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.duration = duration
        self.expiresAt = expiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        streamURL = try container.decode(URL.self, forKey: .streamURL)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        artist = try container.decodeIfPresent(String.self, forKey: .artist)
        artworkURL = try container.decodeIfPresent(URL.self, forKey: .artworkURL)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        expiresAt = try container.decodeIfPresent(TimeInterval.self, forKey: .expiresAt).map(Date.init(timeIntervalSince1970:))
    }
}

/// An album from the stream-resolver: its tracks' own links, each resolved when it's reached.
struct ResolvedCollection: Decodable, Equatable {
    struct Item: Decodable, Equatable {
        let url: URL
        let title: String?
    }

    let title: String?
    let artist: String?
    let artworkURL: URL?
    let items: [Item]

    private enum CodingKeys: String, CodingKey { case title, artist, artworkURL = "artwork_url", items }
}

/// Talks to the stream-resolver service, which turns NTS, SoundCloud, Mixcloud and Bandcamp links into direct streams.
struct ResolverClient {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let defaultEndpoint = URL(string: "https://nts-stream-resolver.vercel.app/api/resolve")!

    var endpoint: URL = Self.defaultEndpoint
    var session: URLSession = .shared

    func request(for link: URL) -> URLRequest {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        // `&` and `+` are legal in a query, so URLComponents leaves them alone; escape them or a link's own query is cut off.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#")
        let value = link.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? link.absoluteString
        components.percentEncodedQuery = "url=\(value)"
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 40
        return request
    }

    func resolve(_ link: URL) -> AnyPublisher<ResolvedMedia, Error> {
        fetch(link)
    }

    func resolveCollection(_ link: URL) -> AnyPublisher<ResolvedCollection, Error> {
        fetch(link)
    }

    private func fetch<Value: Decodable>(_ link: URL) -> AnyPublisher<Value, Error> {
        session.dataTaskPublisher(for: request(for: link))
            .tryMap { data, response in
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
                    throw Failure(message: message ?? "The resolver could not play this link")
                }
                return data
            }
            .decode(type: Value.self, decoder: JSONDecoder())
            .eraseToAnyPublisher()
    }
}

// MARK: - Supported links

enum MediaLink {
    private static let hosts = ["nts.live", "soundcloud.com", "mixcloud.com", "bandcamp.com"]

    /// Whether the resolver handles this host. It checks the rest of the link (track, not profile).
    static func isSupported(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// A Bandcamp album link. Albums play as a queue of their tracks and can't be saved.
    static func isBandcampAlbum(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host == "bandcamp.com" || host.hasSuffix(".bandcamp.com") else { return false }
        return url.pathComponents.dropFirst().first == "album"
    }
}
