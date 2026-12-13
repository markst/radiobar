import Foundation
import Network
import Observation
import os

/// A speaker found over Bonjour.
struct Speaker: Identifiable, Hashable {
    /// The TXT record's `uuid` if present, else the service name; survives renaming and address changes.
    let id: String
    /// The Bonjour service name, e.g. "WiiM Mini-063C".
    let name: String
    let endpoint: NWEndpoint
}

private let speakerLog = Logger(subsystem: "dev.markturnip.radiobar", category: "speaker")

/// Finds speakers on the local network and follows what the selected one is playing.
@Observable
@MainActor
final class SpeakerMonitor {

    // MARK: - Types

    enum State: Equatable {
        /// No speaker selected.
        case none
        /// Selected, but not discovered or not answering yet.
        case connecting
        /// Answering, with nothing playing.
        case idle
        /// Playing, paused or loading a track.
        case active(SpeakerSnapshot)
        /// Several queries in a row failed.
        case unreachable
    }

    // MARK: - State

    /// Sorted by name.
    private(set) var speakers: [Speaker] = []
    private(set) var selectedID: String?
    private(set) var selectedName: String?
    private(set) var state: State = .none

    // MARK: - Internals

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var transport: SpeakerTransport?

    private static let idKey = "speakerID"
    private static let nameKey = "speakerName"
    private static let bonjourType = "_linkplay._tcp"
    private static let pollInterval: Duration = .seconds(2)
    private static let unreachableInterval: Duration = .seconds(10)
    private static let failuresBeforeUnreachable = 3

    // MARK: - Init

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selectedID = defaults.string(forKey: Self.idKey)
        selectedName = defaults.string(forKey: Self.nameKey)
        if selectedID != nil { state = .connecting }
    }

    // MARK: - Discovery

    /// Starts looking for speakers. Calling it again does nothing.
    func startBrowsing() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.bonjourType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                speakerLog.error("browser failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        speakers = results.compactMap { result -> Speaker? in
            guard case .service(let name, _, _, _) = result.endpoint else { return nil }
            var id = name
            if case .bonjour(let txt) = result.metadata, let uuid = txt["uuid"], !uuid.isEmpty { id = uuid }
            return Speaker(id: id, name: name, endpoint: result.endpoint)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        // A remembered speaker starts being followed once it shows up.
        if pollTask == nil, let selectedID, let speaker = speakers.first(where: { $0.id == selectedID }) {
            startPolling(speaker)
        }
    }

    // MARK: - Selection

    /// Follows `speaker`, or stops following any speaker when nil.
    func select(_ speaker: Speaker?) {
        pollTask?.cancel()
        pollTask = nil
        transport = nil
        selectedID = speaker?.id
        selectedName = speaker?.name
        if let speaker {
            defaults.set(speaker.id, forKey: Self.idKey)
            defaults.set(speaker.name, forKey: Self.nameKey)
            state = .connecting
            if speakers.contains(where: { $0.id == speaker.id }) { startPolling(speaker) }
        } else {
            defaults.removeObject(forKey: Self.idKey)
            defaults.removeObject(forKey: Self.nameKey)
            state = .none
        }
    }

    // MARK: - Commands

    func togglePlayPause() {
        let isPlaying: Bool
        if case .active(let snapshot) = state { isPlaying = snapshot.state == .playing } else { isPlaying = false }
        send { isPlaying ? try await $0.pause() : try await $0.play() }
    }

    func next() { send { try await $0.next() } }
    func previous() { send { try await $0.previous() } }

    /// Sets the speaker's volume (0–100), showing it at once rather than after the round trip.
    func setVolume(_ volume: Int) {
        if case .active(let snapshot) = state {
            state = .active(SpeakerSnapshot(state: snapshot.state, track: snapshot.track,
                                            actions: snapshot.actions, volume: volume))
        }
        send { try await $0.setVolume(volume) }
    }

    /// Runs a command, then refreshes straight away so the header doesn't wait for the next poll.
    private func send(_ command: @escaping (SpeakerTransport) async throws -> Void) {
        guard let transport, let id = selectedID else { return }
        Task {
            do {
                try await command(transport)
            } catch {
                speakerLog.error("command failed: \(error.localizedDescription, privacy: .public)")
            }
            guard let snapshot = try? await transport.snapshot(), selectedID == id else { return }
            apply(snapshot)
        }
    }

    // MARK: - Polling

    private func startPolling(_ speaker: Speaker) {
        pollTask = Task { [weak self] in await self?.poll(speaker) }
    }

    private func poll(_ speaker: Speaker) async {
        var failures = 0
        while !Task.isCancelled, selectedID == speaker.id {
            do {
                let transport = try await connectedTransport(for: speaker)
                let snapshot = try await transport.snapshot()
                guard !Task.isCancelled, selectedID == speaker.id else { return }
                failures = 0
                apply(snapshot)
            } catch {
                guard !Task.isCancelled, selectedID == speaker.id else { return }
                failures += 1
                // The address may have changed; resolve it again next time.
                transport = nil
                speakerLog.notice("\(speaker.name, privacy: .public) failed (\(failures)): \(error.localizedDescription, privacy: .public)")
                if failures >= Self.failuresBeforeUnreachable { state = .unreachable }
            }
            let interval = failures >= Self.failuresBeforeUnreachable ? Self.unreachableInterval : Self.pollInterval
            try? await Task.sleep(for: interval)
        }
    }

    private func connectedTransport(for speaker: Speaker) async throws -> SpeakerTransport {
        if let transport { return transport }
        let base = try await Self.resolveBaseURL(speaker.endpoint)
        let transport = try await SpeakerTransport.connect(base: base)
        if selectedID == speaker.id { self.transport = transport }
        return transport
    }

    private func apply(_ snapshot: SpeakerSnapshot) {
        state = snapshot.track != nil && snapshot.state != .stopped ? .active(snapshot) : .idle
    }

    // MARK: - Resolving

    /// Connects to the Bonjour service to learn its IPv4 address and port, e.g. `http://192.168.1.50:59152`.
    nonisolated private static func resolveBaseURL(_ endpoint: NWEndpoint) async throws -> URL {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = DispatchQueue(label: "dev.markturnip.radiobar.speaker-resolve")

        return try await withCheckedThrowingContinuation { continuation in
            // The state handler and the timeout race; the continuation must resume exactly once.
            let finished = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ result: Result<URL, Error>) {
                let first = finished.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard first else { return }
                connection.cancel()
                continuation.resume(with: result)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(.ipv4(let address), let port) = connection.currentPath?.remoteEndpoint,
                       let url = URL(string: "http://\(address.rawValue.map(String.init).joined(separator: ".")):\(port.rawValue)") {
                        finish(.success(url))
                    } else {
                        finish(.failure(SpeakerTransportError.unresolvedAddress))
                    }
                case .waiting, .failed:
                    finish(.failure(SpeakerTransportError.unresolvedAddress))
                default:
                    break
                }
            }
            queue.asyncAfter(deadline: .now() + 5) { finish(.failure(SpeakerTransportError.unresolvedAddress)) }
            connection.start(queue: queue)
        }
    }
}
