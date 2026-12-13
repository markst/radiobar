import Combine
import Foundation
import StreamPlayer

/// Resolves an album's tracks for the playback queue and remembers when each stream expires. Use from the main thread.
final class AlbumTrackResolver {
    private let resolver: ResolverClient
    /// When each resolved track's signed stream stops working, keyed by `QueueItem.id`.
    private var expiry: [String: Date] = [:]

    init(resolver: ResolverClient) { self.resolver = resolver }

    /// `QueueItem.id` is the track's permalink.
    func resolve(_ item: QueueItem) -> AnyPublisher<ResolvedQueueItem, Error> {
        guard let url = URL(string: item.id) else {
            return Fail(error: ResolverClient.Failure(message: "Invalid track link")).eraseToAnyPublisher()
        }
        return resolver.resolve(url)
            .receive(on: DispatchQueue.main)
            .handleEvents(receiveOutput: { [weak self] media in self?.expiry[item.id] = media.expiresAt })
            .map { ResolvedQueueItem(url: $0.streamURL, title: $0.title, artist: $0.artist, artworkURL: $0.artworkURL) }
            .eraseToAnyPublisher()
    }

    /// True once if the item's stream has expired; the expiry is forgotten so a failing re-resolve can't retry forever.
    func takeExpired(_ item: QueueItem) -> Bool {
        guard let date = expiry[item.id], date < Date() else { return false }
        expiry[item.id] = nil
        return true
    }

    func forgetExpiries() { expiry.removeAll() }
}
