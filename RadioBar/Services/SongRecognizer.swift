import AVFoundation
import Combine
import Foundation
import Observation
import os
import ShazamKit

struct RecognizedSong: Equatable {
    let title: String
    let artist: String?
    let artworkURL: URL?
    /// Apple Music if Shazam has it, otherwise the Shazam page.
    let musicURL: URL?
    let mediaItem: SHMediaItem
    var isSaved = false
    var saveError: String?
}

private let recognitionLog = Logger(subsystem: "dev.markturnip.radiobar", category: "recognition")

/// What the capture delivered during one listening session, for diagnosing silent failures.
private struct CaptureStats {
    var buffers = 0
    var peak: Float = 0
}

/// Listens to RadioBar's own output and asks Shazam what is playing.
@Observable
@MainActor
final class SongRecognizer {

    // MARK: - Types

    enum State: Equatable {
        case idle
        case listening
        case matched(RecognizedSong)
        case noMatch
        case failed(String)
    }

    // MARK: - State

    private(set) var state: State = .idle

    // MARK: - Dependencies

    @ObservationIgnored private let makeSource: () -> RecognitionAudioSource
    @ObservationIgnored private let timeout: DispatchQueue.SchedulerTimeType.Stride
    @ObservationIgnored private let library: SHMediaLibrary
    /// Whether audio is playing on a remote speaker, which this listener can't hear.
    @ObservationIgnored private let isExternalPlayback: @MainActor () -> Bool

    // MARK: - Internals

    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    /// `true` starts a listening session, `false` cancels the one in flight.
    @ObservationIgnored private let requests = PassthroughSubject<Bool, Never>()

    // MARK: - Init

    init(
        makeSource: @escaping () -> RecognitionAudioSource = { ProcessTapAudioSource() },
        timeout: DispatchQueue.SchedulerTimeType.Stride = .seconds(15),
        library: SHMediaLibrary = .default,
        isExternalPlayback: @escaping @MainActor () -> Bool = { false }
    ) {
        self.makeSource = makeSource
        self.timeout = timeout
        self.library = library
        self.isExternalPlayback = isExternalPlayback

        // Each session replaces the one in flight (switchToLatest); `false` cancels it.
        requests
            .map { [weak self] start -> AnyPublisher<State, Never> in
                guard start, let self else { return Empty().eraseToAnyPublisher() }
                return self.listen()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.state = state }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    /// Starts listening, or stops if already listening.
    func toggle() {
        if state == .listening {
            requests.send(false)
            state = .idle
        } else {
            state = .listening
            requests.send(true)
        }
    }

    func dismiss() {
        requests.send(false)
        state = .idle
    }

    func addToShazamLibrary() {
        guard case .matched(let song) = state, !song.isSaved else { return }
        library.add([song.mediaItem]) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, case .matched(var current) = self.state, current.mediaItem == song.mediaItem else { return }
                current.isSaved = error == nil
                current.saveError = error?.localizedDescription
                self.state = .matched(current)
            }
        }
    }

    // MARK: - Listening

    /// One session: capture, match, and stop capturing as soon as it has an outcome, times out or is cancelled.
    private func listen() -> AnyPublisher<State, Never> {
        Deferred { [makeSource, timeout, isExternalPlayback] () -> AnyPublisher<State, Never> in
            let events = SessionEvents()
            let session = SHSession()
            session.delegate = events
            let source = makeSource()
            let stats = OSAllocatedUnfairLock(initialState: CaptureStats())

            do {
                try source.start { buffer in
                    let peak = Self.peak(of: buffer)
                    stats.withLock {
                        $0.buffers += 1
                        $0.peak = max($0.peak, peak)
                    }
                    session.matchStreamingBuffer(buffer, at: nil)
                }
            } catch {
                return Just(.failed(error.localizedDescription)).eraseToAnyPublisher()
            }

            let timedOut = Just(())
                .delay(for: timeout, scheduler: DispatchQueue.main)
                .map { [isExternalPlayback] () -> State in
                    let captured = stats.withLock { $0 }
                    recognitionLog.notice("timed out: buffers=\(captured.buffers) peak=\(captured.peak)")
                    if captured.peak > Self.noiseFloor { return .noMatch }
                    return .failed(MainActor.assumeIsolated { isExternalPlayback() }
                        ? "Identifying doesn't work while AirPlaying."
                        : "Couldn't capture RadioBar's audio. Check System Audio Recording in System Settings → Privacy & Security.")
                }

            return events.outcomes
                .merge(with: timedOut)
                .first()
                .handleEvents(
                    receiveCompletion: { _ in source.stop() },
                    receiveCancel: { source.stop() }
                )
                .map { state in
                    // The session and its delegate must outlive the capture callbacks.
                    withExtendedLifetime((session, events)) { state }
                }
                .eraseToAnyPublisher()
        }
        .eraseToAnyPublisher()
    }

    /// Quieter than this counts as silence.
    nonisolated private static let noiseFloor: Float = 0.0001

    nonisolated private static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        return (0..<Int(buffer.frameLength)).reduce(0) { max($0, abs(samples[$1])) }
    }
}

// MARK: - Session events

/// Turns ShazamKit's delegate callbacks into a stream of outcomes.
private final class SessionEvents: NSObject, SHSessionDelegate {
    let outcomes = PassthroughSubject<SongRecognizer.State, Never>()

    func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first, let title = item.title else { return }
        outcomes.send(.matched(RecognizedSong(
            title: title,
            artist: item.artist,
            artworkURL: item.artworkURL,
            musicURL: item.appleMusicURL ?? item.webURL,
            mediaItem: item
        )))
    }

    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        // While streaming, ShazamKit reports every attempt that finds nothing; only real errors end the session.
        recognitionLog.notice("no match: \(String(describing: error), privacy: .public)")
        guard let error, (error as NSError).code != SHError.Code.matchAttemptFailed.rawValue else { return }
        outcomes.send(.failed(error.localizedDescription))
    }
}
