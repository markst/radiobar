import XCTest
@testable import RadioBar

// MARK: - Bundled defaults

final class BundledDefaultsTests: XCTestCase {
    func testShipsBundledStations() {
        let names = Station.bundledDefaults().map(\.name)
        XCTAssertEqual(names, ["PBS 106.7FM", "Triple R 102.7FM", "Skylab Radio", "NTS 1", "NTS 2"])
    }
}

// MARK: - Now playing

final class StationTests: XCTestCase {
    private var pbs: Station { Station.bundledDefaults()[0] }

    func testPBSExtractsShowAndIgnoresPromo() {
        XCTAssertEqual(pbs.nowPlaying(fromStreamTitle: "PBS 106.7FM - NOW: Black Wax | pbsfm.org.au"), "Black Wax")
        XCTAssertNil(pbs.nowPlaying(fromStreamTitle: "PBS 106.7FM - Join today! | pbsfm.org.au"))
    }

    func testStationWithoutPatternShowsTrimmedTitle() {
        let station = Station(name: "X", streamURL: URL(string: "https://example.com/s")!)
        XCTAssertEqual(station.nowPlaying(fromStreamTitle: "  Artist - Track \n"), "Artist - Track")
        XCTAssertNil(station.nowPlaying(fromStreamTitle: "   "))
    }

    func testInvalidPatternYieldsNothingInsteadOfCrashing() {
        let station = Station(name: "X", streamURL: URL(string: "https://example.com/s")!, titlePattern: "(")
        XCTAssertNil(station.nowPlaying(fromStreamTitle: "anything"))
    }
}

// MARK: - Persistence

final class StationStoreTests: XCTestCase {
    private var directory: URL!
    private var defaults: [Station]!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = Station.bundledDefaults()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> StationStore {
        StationStore(directory: directory, defaults: defaults)
    }

    func testFirstLaunchSeedsDefaults() {
        XCTAssertEqual(makeStore().stations, defaults)
    }

    func testAddedStationSurvivesRelaunch() {
        let custom = Station(name: "Mine", streamURL: URL(string: "https://example.com/live.aac")!)
        makeStore().add(custom)
        XCTAssertEqual(makeStore().stations.last, custom)
    }

    func testRemovedDefaultIsNotReseeded() {
        makeStore().remove(defaults[0])
        XCTAssertEqual(makeStore().stations, Array(defaults.dropFirst()))
    }

    func testUpdateReplacesInPlace() {
        var edited = defaults[1]
        edited.name = "RRR"
        makeStore().update(edited)
        XCTAssertEqual(makeStore().stations.map(\.name), ["PBS 106.7FM", "RRR", "Skylab Radio", "NTS 1", "NTS 2"])
    }
}

// MARK: - Links

final class MediaLinkTests: XCTestCase {
    func testSupportsKnownHostsIncludingSubdomains() {
        for link in ["https://www.nts.live/shows/a/episodes/b", "https://soundcloud.com/a/b", "https://on.soundcloud.com/xyz",
                     "https://www.mixcloud.com/a/b/", "https://m.mixcloud.com/a/b/",
                     "https://kuntibum.bandcamp.com/track/shopn", "https://kuntibum.bandcamp.com/album/raw-loops-for-the-heads"] {
            XCTAssertTrue(MediaLink.isSupported(URL(string: link)!), link)
        }
    }

    func testRejectsOtherHostsAndLookAlikes() {
        for link in ["https://example.com/a.mp3", "https://nts.live.evil.com/shows/a/episodes/b", "https://notsoundcloud.com/a/b",
                     "https://ice1.somafm.com/groovesalad-128-aac", "https://notbandcamp.com/track/x"] {
            XCTAssertFalse(MediaLink.isSupported(URL(string: link)!), link)
        }
    }

    func testRecognisesBandcampAlbums() {
        XCTAssertTrue(MediaLink.isBandcampAlbum(URL(string: "https://kuntibum.bandcamp.com/album/raw-loops-for-the-heads")!))
        XCTAssertFalse(MediaLink.isBandcampAlbum(URL(string: "https://kuntibum.bandcamp.com/track/shopn")!))
        XCTAssertFalse(MediaLink.isBandcampAlbum(URL(string: "https://soundcloud.com/album/x")!))
    }
}

final class StationCodingTests: XCTestCase {
    func testStationsSavedBeforeKindExistedDecodeAsLive() throws {
        let json = #"{"id":"5C1D6B3E-0A55-4C41-9D1F-7A6E1B3D0001","name":"X","streamURL":"https://example.com/s"}"#
        let station = try JSONDecoder().decode(Station.self, from: Data(json.utf8))
        XCTAssertEqual(station.kind, .live)
        XCTAssertTrue(station.isLive)
    }

    func testLinkKindSurvivesEncoding() throws {
        let link = Station(name: "Mix", streamURL: URL(string: "https://soundcloud.com/a/b")!, kind: .link)
        let decoded = try JSONDecoder().decode(Station.self, from: JSONEncoder().encode(link))
        XCTAssertEqual(decoded, link)
        XCTAssertFalse(decoded.isLive)
    }
}

// MARK: - Resolver

final class ResolverClientTests: XCTestCase {
    private func decode(_ json: String) throws -> ResolvedMedia {
        try JSONDecoder().decode(ResolvedMedia.self, from: Data(json.utf8))
    }

    func testDecodesMetadataAndExpiry() throws {
        let media = try decode(#"{"stream_url":"https://a/b.m3u8","title":"T","artist":"A","artwork_url":"https://a/i.jpg","duration":3615.2,"expires_at":1795584667}"#)
        XCTAssertEqual(media.title, "T")
        XCTAssertEqual(media.artist, "A")
        XCTAssertEqual(media.artworkURL, URL(string: "https://a/i.jpg"))
        XCTAssertEqual(media.duration, 3615.2)
        XCTAssertEqual(media.expiresAt, Date(timeIntervalSince1970: 1795584667))
    }

    func testDecodesAnOlderResponseWithOnlyTheStreamURL() throws {
        let media = try decode(#"{"stream_url":"https://a/b.m3u8","source_url":"x","input_url":"y"}"#)
        XCTAssertEqual(media.streamURL, URL(string: "https://a/b.m3u8"))
        XCTAssertNil(media.title)
        XCTAssertNil(media.expiresAt)
    }

    func testDecodesAnAlbumTrackList() throws {
        let json = #"{"source_url":"x","input_url":"x","title":"raw loops for the heads.","artist":"High Priestess","artwork_url":"https://f4.bcbits.com/img/a1731481885_5.jpg","item_count":2,"items":[{"url":"https://kuntibum.bandcamp.com/track/shopn","title":"shopn"},{"url":"https://kuntibum.bandcamp.com/track/casper","title":null}]}"#
        let album = try JSONDecoder().decode(ResolvedCollection.self, from: Data(json.utf8))
        XCTAssertEqual(album.title, "raw loops for the heads.")
        XCTAssertEqual(album.artist, "High Priestess")
        XCTAssertEqual(album.artworkURL, URL(string: "https://f4.bcbits.com/img/a1731481885_5.jpg"))
        XCTAssertEqual(album.items, [
            ResolvedCollection.Item(url: URL(string: "https://kuntibum.bandcamp.com/track/shopn")!, title: "shopn"),
            ResolvedCollection.Item(url: URL(string: "https://kuntibum.bandcamp.com/track/casper")!, title: nil),
        ])
        XCTAssertNil(album.items[1].title)
    }

    func testNullMetadataDecodes() throws {
        let media = try decode(#"{"stream_url":"https://a/b.m3u8","title":null,"artwork_url":null,"duration":null,"expires_at":null}"#)
        XCTAssertNil(media.title)
        XCTAssertNil(media.duration)
    }

    func testLinkQueryIsEscapedSoItIsNotCutOff() throws {
        let link = URL(string: "https://soundcloud.com/a/b?utm_medium=api&utm_source=id_1+2")!
        let request = ResolverClient().request(for: link)
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.value, link.absoluteString)
    }

    func testServiceErrorMessageIsSurfaced() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.response = (422, Data(#"{"error":"Link must be a single track or mix"}"#.utf8))
        let client = ResolverClient(session: URLSession(configuration: configuration))
        do {
            _ = try await client.resolve(URL(string: "https://www.mixcloud.com/NTSRadio/")!).values.first { _ in true }
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Link must be a single track or mix")
        }
    }
}

private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var response: (status: Int, body: Data) = (200, Data())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let http = HTTPURLResponse(url: request.url!, statusCode: Self.response.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Volume

final class VolumeStorageTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "RadioBarTests.volume"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testStartsAtFullVolume() {
        XCTAssertEqual(UserDefaultsVolumeStorage(defaults: defaults).volume, 1)
    }

    func testVolumeSurvivesRelaunch() {
        UserDefaultsVolumeStorage(defaults: defaults).volume = 0.25
        XCTAssertEqual(UserDefaultsVolumeStorage(defaults: defaults).volume, 0.25)
    }

    func testSavedZeroIsNotMistakenForUnset() {
        UserDefaultsVolumeStorage(defaults: defaults).volume = 0
        XCTAssertEqual(UserDefaultsVolumeStorage(defaults: defaults).volume, 0)
    }
}
