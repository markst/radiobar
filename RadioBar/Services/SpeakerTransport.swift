import Foundation

// MARK: - Model

enum SpeakerPlaybackState: Equatable {
    case playing, paused, transitioning, stopped
}

struct SpeakerTrack: Equatable {
    let title: String
    let artist: String?
    let album: String?
    let artworkURL: URL?
    let elapsed: TimeInterval
    /// 0 when the speaker doesn't report one.
    let duration: TimeInterval
}

/// What a speaker reported in one round of queries.
struct SpeakerSnapshot: Equatable {
    let state: SpeakerPlaybackState
    let track: SpeakerTrack?
    /// The transport actions the speaker currently allows, e.g. `Pause`, `Next`.
    let actions: Set<String>
    /// 0–100, or nil when the speaker has no volume control.
    let volume: Int?
}

enum SpeakerTransportError: Error {
    case missingTransportService
    case httpStatus(Int)
    case unresolvedAddress
}

// MARK: - Transport

/// Talks to one speaker's UPnP AVTransport (playback) and RenderingControl (volume) services over SOAP.
struct SpeakerTransport: Sendable {
    let controlURL: URL
    /// Nil when the speaker has no RenderingControl service.
    let renderingURL: URL?

    static let serviceType = "urn:schemas-upnp-org:service:AVTransport:1"
    static let renderingServiceType = "urn:schemas-upnp-org:service:RenderingControl:1"

    /// Fetches `<base>/description.xml` and finds the services' control URLs.
    static func connect(base: URL) async throws -> SpeakerTransport {
        var request = URLRequest(url: base.appendingPathComponent("description.xml"))
        request.timeoutInterval = 3
        let data = try await load(request)
        guard let controlURL = SpeakerResponseParser.controlURL(of: serviceType, description: data, base: base) else {
            throw SpeakerTransportError.missingTransportService
        }
        let renderingURL = SpeakerResponseParser.controlURL(of: renderingServiceType, description: data, base: base)
        return SpeakerTransport(controlURL: controlURL, renderingURL: renderingURL)
    }

    func snapshot() async throws -> SpeakerSnapshot {
        async let transport = call("GetTransportInfo")
        async let position = call("GetPositionInfo")
        async let actions = call("GetCurrentTransportActions")
        async let volume = volume()
        return try await SpeakerSnapshot(
            state: SpeakerResponseParser.playbackState(transport["CurrentTransportState"]),
            track: SpeakerResponseParser.track(positionInfo: position),
            actions: SpeakerResponseParser.actions(actions["Actions"]),
            volume: volume
        )
    }

    func play() async throws { _ = try await call("Play", arguments: [("Speed", "1")]) }
    func pause() async throws { _ = try await call("Pause") }
    func next() async throws { _ = try await call("Next") }
    func previous() async throws { _ = try await call("Previous") }

    /// Sets the master volume, 0–100.
    func setVolume(_ volume: Int) async throws {
        guard let renderingURL else { return }
        let level = String(min(max(volume, 0), 100))
        _ = try await Self.call("SetVolume", service: Self.renderingServiceType, url: renderingURL,
                                arguments: [("Channel", "Master"), ("DesiredVolume", level)])
    }

    /// The master volume; nil when unsupported or the query fails, so playback still shows.
    private func volume() async -> Int? {
        guard let renderingURL,
              let fields = try? await Self.call("GetVolume", service: Self.renderingServiceType, url: renderingURL,
                                                arguments: [("Channel", "Master")])
        else { return nil }
        return fields["CurrentVolume"].flatMap(Int.init)
    }

    private func call(_ action: String, arguments: [(String, String)] = []) async throws -> [String: String] {
        try await Self.call(action, service: Self.serviceType, url: controlURL, arguments: arguments)
    }

    private static func call(_ action: String, service: String, url: URL,
                             arguments: [(String, String)]) async throws -> [String: String] {
        let args = arguments.map { "<\($0.0)>\($0.1)</\($0.0)>" }.joined()
        let body = """
            <?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
            <u:\(action) xmlns:u="\(service)"><InstanceID>0</InstanceID>\(args)</u:\(action)>\
            </s:Body></s:Envelope>
            """
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        request.httpBody = Data(body.utf8)
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        return SpeakerResponseParser.responseFields(try await load(request))
    }

    private static func load(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw SpeakerTransportError.httpStatus(status)
        }
        return data
    }
}

// MARK: - Parsing

/// Parses UPnP AVTransport SOAP responses, DIDL-Lite track metadata and device descriptions.
enum SpeakerResponseParser {

    /// Flat map of element local name (prefix after ":" dropped) → trimmed text, for SOAP response bodies.
    static func responseFields(_ data: Data) -> [String: String] {
        ElementTextCollector.collect(data, stripPrefixes: true)
    }

    /// The control URL of the service of type `serviceType` in a device description, resolved against `base`.
    static func controlURL(of serviceType: String, description: Data, base: URL) -> URL? {
        let collector = ServiceCollector()
        let parser = XMLParser(data: description)
        parser.delegate = collector
        parser.parse()
        guard let path = collector.services.first(where: { $0.type == serviceType })?.controlURL
        else { return nil }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }

    static func track(positionInfo fields: [String: String]) -> SpeakerTrack? {
        guard let metadata = meaningful(fields["TrackMetaData"]) else { return nil }
        let didl = ElementTextCollector.collect(Data(metadata.utf8), stripPrefixes: false)
        guard let title = meaningful(didl["dc:title"]) else { return nil }
        let artwork = meaningful(didl["upnp:albumArtURI"]).flatMap(URL.init(string:))
        return SpeakerTrack(
            title: title,
            artist: meaningful(didl["upnp:artist"]) ?? meaningful(didl["dc:creator"]),
            album: meaningful(didl["upnp:album"]),
            artworkURL: ["http", "https"].contains(artwork?.scheme?.lowercased()) ? artwork : nil,
            elapsed: seconds(fields["RelTime"]) ?? 0,
            duration: seconds(fields["TrackDuration"]) ?? 0
        )
    }

    static func playbackState(_ value: String?) -> SpeakerPlaybackState {
        switch value {
        case "PLAYING": .playing
        case "PAUSED_PLAYBACK": .paused
        case "TRANSITIONING": .transitioning
        default: .stopped
        }
    }

    static func actions(_ value: String?) -> Set<String> {
        Set((value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// "H:MM:SS" or "HH:MM:SS(.fff)" → seconds; nil for anything else (e.g. "NOT_IMPLEMENTED").
    static func seconds(_ value: String?) -> TimeInterval? {
        guard let parts = value?.split(separator: ":"), parts.count == 3,
              let hours = Int(parts[0]), let minutes = Int(parts[1]), let secs = Double(parts[2])
        else { return nil }
        return TimeInterval(hours * 3600 + minutes * 60) + secs
    }

    /// Speakers fill fields they don't know with placeholders; those count as missing.
    private static let placeholders: Set<String> = ["unknow", "un_known", "unknown", "not_implemented"]

    private static func meaningful(_ value: String?) -> String? {
        guard let value, !value.isEmpty, !placeholders.contains(value.lowercased()) else { return nil }
        return value
    }
}

// MARK: - XML delegates

/// Collects the trimmed text of every element by name; the first occurrence of a name wins.
private final class ElementTextCollector: NSObject, XMLParserDelegate {
    private let stripPrefixes: Bool
    private var stack: [String] = []
    private(set) var fields: [String: String] = [:]

    private init(stripPrefixes: Bool) {
        self.stripPrefixes = stripPrefixes
    }

    static func collect(_ data: Data, stripPrefixes: Bool) -> [String: String] {
        let collector = ElementTextCollector(stripPrefixes: stripPrefixes)
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.parse()
        return collector.fields
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        stack.append("")
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1] += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard !stack.isEmpty, let string = String(bytes: CDATABlock, encoding: .utf8) else { return }
        stack[stack.count - 1] += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        guard let text = stack.popLast() else { return }
        let name = stripPrefixes ? elementName.split(separator: ":").last.map(String.init) ?? elementName : elementName
        if fields[name] == nil {
            fields[name] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Collects `serviceType` and `controlURL` for each `<service>` of a device description.
private final class ServiceCollector: NSObject, XMLParserDelegate {
    struct Service {
        var type = ""
        var controlURL = ""
    }

    private(set) var services: [Service] = []
    private var current: Service?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if elementName == "service" { current = Service() }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "serviceType": current?.type = value
        case "controlURL": current?.controlURL = value
        case "service":
            if let current { services.append(current) }
            current = nil
        default: break
        }
    }
}
