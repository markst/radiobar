import XCTest
@testable import RadioBar

final class SpeakerTransportTests: XCTestCase {

    // MARK: - Fixtures

    /// `GetPositionInfo` from a WiiM Mini playing Spotify Connect, with the title and artist lines replaceable.
    private func positionInfo(
        title: String = "&lt;dc:title&gt;Adapt 2&lt;/dc:title&gt;",
        artist: String = "&lt;upnp:artist&gt;Edmondson&lt;/upnp:artist&gt;"
    ) -> Data {
        Data("""
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>
            <u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
            <Track>0</Track>
            <TrackDuration>00:06:34</TrackDuration>
            <TrackMetaData>&lt;?xml version=&quot;1.0&quot; encoding=&quot;UTF-8&quot;?&gt;
            &lt;DIDL-Lite xmlns:dc=&quot;http://purl.org/dc/elements/1.1/&quot; xmlns:upnp=&quot;urn:schemas-upnp-org:metadata-1-0/upnp/&quot; xmlns:song=&quot;www.wiimu.com/song/&quot; xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/&quot;&gt;
            &lt;upnp:class&gt;object.item.audioItem.musicTrack&lt;/upnp:class&gt;
            &lt;item id=&quot;0&quot;&gt;
            &lt;song:subid&gt;Damn Frogs Radio&lt;/song:subid&gt;
            &lt;song:id&gt;6UCTPHQaSqeiVFoiNzzDmW&lt;/song:id&gt;
            &lt;res protocolInfo=&quot;http-get:*:audio/mpeg:DLNA.ORG_PN=MP3;DLNA.ORG_OP=01;&quot; duration=&quot;00:06:34.000&quot;&gt;spotify:track:6UCTPHQaSqeiVFoiNzzDmW&lt;/res&gt;
            \(title)
            \(artist)
            &lt;upnp:album&gt;Hemisphere&lt;/upnp:album&gt;
            &lt;upnp:albumArtURI&gt;https://i.scdn.co/image/ab67616d0000b273e2312bebd26a7452e5d93828&lt;/upnp:albumArtURI&gt;
            &lt;/item&gt;
            &lt;/DIDL-Lite&gt;
            </TrackMetaData>
            <TrackURI>spotify:track:6UCTPHQaSqeiVFoiNzzDmW</TrackURI>
            <RelTime>00:03:19</RelTime>
            <AbsTime>NOT_IMPLEMENTED</AbsTime>
            </u:GetPositionInfoResponse>
            </s:Body> </s:Envelope>
            """.utf8)
    }

    private func description(serviceType: String) -> Data {
        Data("""
            <?xml version="1.0"?>
            <root xmlns="urn:schemas-upnp-org:device-1-0">
            <device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>WiiM Mini-063C</friendlyName>
            <serviceList>
            <service>
            <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
            <controlURL>/upnp/control/rendercontrol1</controlURL>
            </service>
            <service>
            <serviceType>\(serviceType)</serviceType>
            <controlURL>/upnp/control/rendertransport1</controlURL>
            </service>
            </serviceList>
            </device>
            </root>
            """.utf8)
    }

    private func track(_ data: Data) -> SpeakerTrack? {
        SpeakerResponseParser.track(positionInfo: SpeakerResponseParser.responseFields(data))
    }

    // MARK: - Track

    func testPositionInfoGivesTheTrack() {
        XCTAssertEqual(track(positionInfo()), SpeakerTrack(
            title: "Adapt 2",
            artist: "Edmondson",
            album: "Hemisphere",
            artworkURL: URL(string: "https://i.scdn.co/image/ab67616d0000b273e2312bebd26a7452e5d93828"),
            elapsed: 199,
            duration: 394
        ))
    }

    func testPlaceholderTitleMeansNoTrack() {
        XCTAssertNil(track(positionInfo(title: "&lt;dc:title&gt;unknow&lt;/dc:title&gt;")))
    }

    func testMissingMetadataMeansNoTrack() {
        XCTAssertNil(SpeakerResponseParser.track(positionInfo: ["TrackMetaData": "NOT_IMPLEMENTED", "RelTime": "00:00:10"]))
    }

    func testCreatorStandsInForMissingArtist() {
        let data = positionInfo(artist: "&lt;dc:creator&gt;Kosh&lt;/dc:creator&gt;")
        XCTAssertEqual(track(data)?.artist, "Kosh")
    }

    // MARK: - Fields

    func testSeconds() {
        XCTAssertEqual(SpeakerResponseParser.seconds("00:03:19"), 199)
        XCTAssertEqual(SpeakerResponseParser.seconds("1:02:03.500"), 3723.5)
        XCTAssertNil(SpeakerResponseParser.seconds("NOT_IMPLEMENTED"))
    }

    func testPlaybackState() {
        XCTAssertEqual(SpeakerResponseParser.playbackState("PLAYING"), .playing)
        XCTAssertEqual(SpeakerResponseParser.playbackState("PAUSED_PLAYBACK"), .paused)
        XCTAssertEqual(SpeakerResponseParser.playbackState("NO_MEDIA_PRESENT"), .stopped)
    }

    func testActionsDuringSpotifyConnectHaveNoSkip() {
        let actions = SpeakerResponseParser.actions("Stop,Seek,X_DLNA_SeekTime,Pause")
        XCTAssertTrue(actions.contains("Pause"))
        XCTAssertFalse(actions.contains("Next"))
    }

    // MARK: - Description

    func testDescriptionGivesEachServicesControlURL() throws {
        let base = try XCTUnwrap(URL(string: "http://192.168.1.50:59152"))
        let data = description(serviceType: SpeakerTransport.serviceType)
        XCTAssertEqual(SpeakerResponseParser.controlURL(of: SpeakerTransport.serviceType, description: data, base: base)?
            .absoluteString, "http://192.168.1.50:59152/upnp/control/rendertransport1")
        XCTAssertEqual(SpeakerResponseParser.controlURL(of: SpeakerTransport.renderingServiceType, description: data, base: base)?
            .absoluteString, "http://192.168.1.50:59152/upnp/control/rendercontrol1")
    }

    func testDescriptionWithoutTransportGivesNothing() throws {
        let base = try XCTUnwrap(URL(string: "http://192.168.1.50:59152"))
        let data = description(serviceType: "urn:schemas-upnp-org:service:ConnectionManager:1")
        XCTAssertNil(SpeakerResponseParser.controlURL(of: SpeakerTransport.serviceType, description: data, base: base))
    }
}
