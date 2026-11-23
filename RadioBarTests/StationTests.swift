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
