import AppKit
import AVFoundation
import Combine
import Observation
import StreamPlayer

@Observable
@MainActor
final class RadioPlayer {
    enum Status { case stopped, buffering, playing }

    private(set) var current: Station?
    private(set) var status: Status = .stopped
    /// Show or track text from the stream's in-band metadata, after the station's title pattern.
    private(set) var nowPlaying: String?
    private(set) var errorMessage: String?
    var volume: Float {
        didSet {
            controller.avPlayer.volume = volume
            userDefaults.set(volume, forKey: Self.volumeKey)
        }
    }

    @ObservationIgnored private let controller: MediaPlayController
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    private static let volumeKey = "volume"

    // MARK: - Init

    init(
        controller: MediaPlayController = MediaPlayController(),
        userDefaults: UserDefaults = .standard
    ) {
        self.controller = controller
        self.userDefaults = userDefaults
        volume = userDefaults.object(forKey: Self.volumeKey) as? Float ?? 1
        controller.avPlayer.volume = volume

        controller.state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                switch state {
                case .playing: status = .playing
                case .buffering: status = .buffering
                case .paused, .stopped: status = .stopped
                @unknown default: status = .stopped
                }
            }
            .store(in: &cancellables)

        controller.timedMetadata
            .receive(on: DispatchQueue.main)
            .sink { [weak self] metadata in self?.handle(metadata) }
            .store(in: &cancellables)

        controller.errorPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] error in
                guard let self, current != nil else { return }
                errorMessage = error.localizedDescription
                current = nil
                nowPlaying = nil
                controller.stop()
            }
            .store(in: &cancellables)
    }

    // MARK: - Queries

    /// The underlying player, for binding the AirPlay route picker.
    var avPlayer: AVPlayer { controller.avPlayer }

    func isActive(_ station: Station) -> Bool {
        current?.id == station.id && status != .stopped
    }

    func toggle(_ station: Station) {
        if current?.id == station.id, status != .stopped {
            stop()
        } else {
            play(station)
        }
    }

    // MARK: - Playback

    func play(_ station: Station) {
        current = station
        nowPlaying = nil
        errorMessage = nil
        controller.play(url: station.streamURL, title: station.name, artist: nil, artworkURL: station.artworkURL, isLive: true)
    }

    func stop() {
        controller.stop()
        current = nil
        nowPlaying = nil
    }

    // MARK: - Metadata

    private func handle(_ metadata: TimedMetadata) {
        guard let station = current else { return }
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
