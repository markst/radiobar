import AppKit
import AVFoundation
import Combine
import Observation
import StreamPlayer

@Observable
@MainActor
final class RadioPlayer {

    // MARK: - Types

    enum Status { case stopped, buffering, playing, paused }

    private struct LinkRequest {
        let station: Station
        let position: TimeInterval?
    }

    private typealias LinkResult = Result<(request: LinkRequest, media: ResolvedMedia), Error>

    // MARK: - State

    private(set) var current: Station?
    private(set) var status: Status = .stopped
    /// Show or track text: the stream's in-band metadata for live stations (after the title pattern),
    /// or the artist for a resolved link.
    private(set) var nowPlaying: String?
    private(set) var errorMessage: String?
    /// Position and length of an on-demand item; nil for live stations.
    private(set) var progress: StreamPlayer.Progress?
    /// The playing album's tracks and position; nil for single items and live stations.
    private(set) var queue: QueueState?
    /// The player's audio is going to an AirPlay receiver, which sets its own volume.
    private(set) var isAirPlaying = false

    var volume: Float {
        didSet {
            controller.avPlayer.volume = volume
            volumeStorage.volume = volume
        }
    }

    // MARK: - Dependencies

    @ObservationIgnored private let controller: MediaPlayController
    @ObservationIgnored private let resolver: ResolverClient
    @ObservationIgnored private let volumeStorage: VolumeStorage

    // MARK: - Internals

    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    /// Link-resolution requests; `nil` cancels whatever is in flight.
    @ObservationIgnored private let linkRequests = PassthroughSubject<LinkRequest?, Never>()
    /// When the current link's signed stream URL stops working.
    @ObservationIgnored private var expiresAt: Date?
    @ObservationIgnored private let tracks: AlbumTrackResolver
    @ObservationIgnored private var albumRequest: AnyCancellable?
    /// The current track failed; pressing play resolves it again.
    @ObservationIgnored private var trackFailed = false

    // MARK: - Init

    init(
        resolver: ResolverClient = ResolverClient(),
        controller: MediaPlayController = MediaPlayController(),
        volumeStorage: VolumeStorage = UserDefaultsVolumeStorage()
    ) {
        self.resolver = resolver
        self.controller = controller
        self.volumeStorage = volumeStorage
        tracks = AlbumTrackResolver(resolver: resolver)
        volume = volumeStorage.volume
        controller.avPlayer.volume = volume

        bindLinkRequests()
        bindController()
    }

    /// Each request replaces the one in flight (switchToLatest); nil cancels it.
    private func bindLinkRequests() {
        linkRequests
            .map { [resolver] request -> AnyPublisher<LinkResult, Never> in
                guard let request else { return Empty().eraseToAnyPublisher() }
                return resolver.resolve(request.station.streamURL)
                    .map { LinkResult.success((request, $0)) }
                    .catch { Just(LinkResult.failure($0)) }
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                switch result {
                case .success(let resolved):
                    // A result already queued when the request was cancelled must not start playback.
                    guard self?.current?.id == resolved.request.station.id else { return }
                    self?.start(resolved.media, for: resolved.request.station, resumeAt: resolved.request.position)
                case .failure(let error):
                    self?.fail(error)
                }
            }
            .store(in: &cancellables)
    }

    private func bindController() {
        controller.state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.handle(state) }
            .store(in: &cancellables)

        controller.playProgress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                guard let self, current?.isLive == false else { return }
                self.progress = progress
            }
            .store(in: &cancellables)

        controller.timedMetadata
            .receive(on: DispatchQueue.main)
            .sink { [weak self] metadata in self?.handle(metadata) }
            .store(in: &cancellables)

        controller.errorPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] error in self?.handle(error) }
            .store(in: &cancellables)

        controller.queue
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.handle(state) }
            .store(in: &cancellables)

        controller.queueItemFailure
            .receive(on: DispatchQueue.main)
            .sink { [weak self] failure in self?.handle(failure) }
            .store(in: &cancellables)

        controller.queueDidFinish
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.stop() }
            .store(in: &cancellables)

        controller.avPlayer.publisher(for: \.isExternalPlaybackActive)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in self?.isAirPlaying = active }
            .store(in: &cancellables)
    }

    // MARK: - Queries

    /// The underlying player, for binding the AirPlay route picker.
    var avPlayer: AVPlayer { controller.avPlayer }

    func isActive(_ station: Station) -> Bool {
        current?.id == station.id && status != .stopped
    }

    // MARK: - Playback

    func toggle(_ station: Station) {
        if isActive(station) {
            stop()
        } else {
            play(station)
        }
    }

    func play(_ station: Station) {
        linkRequests.send(nil)
        resetAlbum()
        expiresAt = nil
        current = station
        nowPlaying = nil
        errorMessage = nil
        progress = nil

        switch station.kind {
        case .live:
            controller.play(url: station.streamURL, title: station.name, artist: nil, artworkURL: station.artworkURL, isLive: true)
        case .link:
            if MediaLink.isBandcampAlbum(station.streamURL) {
                playAlbum(station)
            } else {
                playLink(station, resumeAt: nil)
            }
        }
    }

    /// Plays a pasted link without saving it as a station.
    func playLink(_ url: URL) {
        guard MediaLink.isSupported(url) else {
            errorMessage = "Only SoundCloud, Mixcloud, Bandcamp and NTS episode links can be pasted"
            return
        }
        play(Station(name: "", streamURL: url, kind: .link))
    }

    func stop() {
        linkRequests.send(nil)
        resetAlbum()
        expiresAt = nil
        controller.stop()
        current = nil
        nowPlaying = nil
        progress = nil
        status = .stopped
    }

    /// Pause or resume an on-demand item. Live stations stop instead.
    func togglePause() {
        if trackFailed {
            trackFailed = false
            errorMessage = nil
            status = .buffering
            controller.retryCurrentItem(at: nil)
        } else {
            controller.togglePlaying()
        }
    }

    func nextTrack() {
        errorMessage = nil
        controller.nextItem()
    }

    func previousTrack() {
        errorMessage = nil
        controller.previousItem()
    }

    func seek(to seconds: TimeInterval) {
        controller.seek(position: seconds)
    }

    func skip(by seconds: TimeInterval) {
        seek(to: min(max(0, (progress?.progress ?? 0) + seconds), progress?.duration ?? 0))
    }

    // MARK: - Links

    /// Resolves the link to a fresh signed stream; the result arrives through `linkRequests`.
    private func playLink(_ station: Station, resumeAt position: TimeInterval?) {
        controller.stop()
        status = .buffering
        linkRequests.send(LinkRequest(station: station, position: position))
    }

    private func start(_ media: ResolvedMedia, for station: Station, resumeAt position: TimeInterval?) {
        expiresAt = media.expiresAt
        nowPlaying = media.artist
        // A pasted link starts without a name; it takes its name and artwork from the resolver.
        if var named = current, named.name.isEmpty {
            named.name = media.title ?? named.displayName
            named.artworkURL = named.artworkURL ?? media.artworkURL
            current = named
        }
        let name = current?.displayName ?? station.displayName
        let artworkURL = current?.artworkURL ?? media.artworkURL
        let info = artworkURL.map { NowPlayingInfo(title: name, artist: media.artist, artworkURL: $0) }
            ?? NowPlayingInfo(title: name, artist: media.artist)
        info.isLive = false
        controller.play(url: media.streamURL, at: position.map { NSNumber(value: $0) }, info: info)
    }

    /// Resolves the album's track list; the tracks themselves resolve one by one as the queue reaches them.
    private func playAlbum(_ station: Station) {
        controller.stop()
        status = .buffering
        albumRequest = resolver.resolveCollection(station.streamURL)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                if case .failure(let error) = completion, self?.current?.id == station.id { self?.fail(error) }
            } receiveValue: { [weak self] album in
                guard let self, current?.id == station.id else { return }
                start(album)
            }
    }

    private func start(_ album: ResolvedCollection) {
        guard !album.items.isEmpty else { return fail(ResolverClient.Failure(message: "This album has no playable tracks")) }
        if var named = current, named.name.isEmpty {
            named.name = album.title ?? named.displayName
            named.artworkURL = named.artworkURL ?? album.artworkURL
            current = named
        }
        let items = album.items.enumerated().map { index, item in
            QueueItem(id: item.url.absoluteString, title: item.title ?? "Track \(index + 1)",
                      artist: album.artist, artworkURL: album.artworkURL, duration: nil)
        }
        // Explicit `resolve:` label selects the Combine overload over the ObjC completion one.
        controller.playQueue(items, startAt: 0, resolve: { [tracks] item in tracks.resolve(item) })
    }

    private func resetAlbum() {
        albumRequest = nil
        queue = nil
        trackFailed = false
        tracks.forgetExpiries()
    }

    private func fail(_ error: Error) {
        stop()
        errorMessage = error.localizedDescription
    }

    // MARK: - Events

    private func handle(_ state: StreamPlayerState) {
        // While a link resolves there is no item, and the player reports paused.
        if current != nil, controller.avPlayer.currentItem == nil, state == .paused || state == .stopped { return }
        switch state {
        case .playing: status = .playing
        case .buffering: status = .buffering
        case .paused: status = current?.isLive == false ? .paused : .stopped
        case .stopped: status = .stopped
        @unknown default: status = .stopped
        }
    }

    private func handle(_ error: Error) {
        // The package reports album errors through `queueItemFailure`.
        guard queue == nil, let station = current else { return }
        // A signed link past its expiry gets a fresh stream. A fresh one can't already be expired, so this can't loop.
        if station.kind == .link, let expiresAt, expiresAt < Date() {
            playLink(station, resumeAt: progress?.progress)
        } else {
            fail(error)
        }
    }

    private func handle(_ state: QueueState?) {
        let moved = state != nil && state?.currentIndex != queue?.currentIndex
        queue = state
        if moved {
            errorMessage = nil
            progress = nil
            trackFailed = false
            if controller.avPlayer.currentItem == nil { status = .buffering }
        }
    }

    private func handle(_ failure: QueueItemFailure) {
        guard queue != nil else { return }
        if tracks.takeExpired(failure.item) {
            controller.retryCurrentItem(at: progress.map { NSNumber(value: $0.progress) })
        } else {
            errorMessage = failure.error.localizedDescription
            trackFailed = true
            status = .paused
        }
    }

    private func handle(_ metadata: TimedMetadata) {
        guard let station = current, station.isLive else { return }
        let raw = [metadata.artist, metadata.title].compactMap { $0 }.joined(separator: " – ")
        if raw.isEmpty {
            nowPlaying = nil
        } else if let text = station.nowPlaying(fromStreamTitle: raw) {
            nowPlaying = text
        } else {
            return
        }
        controller.updateNowPlaying(subtitle: nowPlaying)
    }
}
