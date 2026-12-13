import XCTest
@testable import SonosDriver

final class XMLValuesTests: XCTestCase {
    func testReadsSOAPOutputArgumentsWithoutPrefixes() {
        let xml = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>\
        <u:GetTransportInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">\
        <CurrentTransportState>PLAYING</CurrentTransportState><CurrentSpeed>1</CurrentSpeed>\
        </u:GetTransportInfoResponse></s:Body></s:Envelope>
        """
        let values = XMLValues.parse(xml)
        XCTAssertEqual(values["CurrentTransportState"], "PLAYING")
        XCTAssertEqual(values["CurrentSpeed"], "1")
    }

    func testDecodesEscapedDIDLInsideAValue() {
        let xml = "<r><CurrentURIMetaData>&lt;DIDL-Lite&gt;&lt;item id=&quot;1&quot;/&gt;&lt;/DIDL-Lite&gt;</CurrentURIMetaData></r>"
        XCTAssertEqual(XMLValues.parse(xml)["CurrentURIMetaData"], "<DIDL-Lite><item id=\"1\"/></DIDL-Lite>")
    }

    func testFirstValueWinsWhenANameRepeats() {
        XCTAssertEqual(XMLValues.parse("<r><A>first</A><A>second</A></r>")["A"], "first")
    }
}

final class DIDLParserTests: XCTestCase {
    private let favorites = """
    <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" \
    xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">\
    <item id="FV:2/13" parentID="FV:2" restricted="false"><dc:title>KEXP 90.3</dc:title>\
    <upnp:class>object.itemobject.item.sonos-favorite</upnp:class>\
    <upnp:albumArtURI>http://art/first.png</upnp:albumArtURI><upnp:albumArtURI>http://art/second.png</upnp:albumArtURI>\
    <r:description>TuneIn</r:description>\
    <res protocolInfo="x-sonosapi-stream:*:*:*">x-sonosapi-stream:s32500?sid=254&amp;flags=8224&amp;sn=0</res>\
    <r:resMD>&lt;DIDL-Lite&gt;&lt;/DIDL-Lite&gt;</r:resMD></item>\
    <container id="FV:2/14" parentID="FV:2"><dc:title>  Chill Mix  </dc:title></container>\
    </DIDL-Lite>
    """

    func testParsesItemsAndContainers() {
        let items = DIDLParser.parse(favorites)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].id, "FV:2/13")
        XCTAssertEqual(items[0].parentID, "FV:2")
        XCTAssertEqual(items[0].title, "KEXP 90.3")
        XCTAssertEqual(items[0].uri, "x-sonosapi-stream:s32500?sid=254&flags=8224&sn=0")
        XCTAssertEqual(items[0].description, "TuneIn")
        XCTAssertEqual(items[0].resMD, "<DIDL-Lite></DIDL-Lite>")
        XCTAssertEqual(items[0].upnpClass, "object.itemobject.item.sonos-favorite")
    }

    func testKeepsTheFirstAlbumArt() {
        XCTAssertEqual(DIDLParser.parse(favorites).first?.albumArtURI, "http://art/first.png")
    }

    func testTrimsWhitespace() {
        XCTAssertEqual(DIDLParser.parse(favorites).last?.title, "Chill Mix")
    }

    func testReadsTrackMetadata() {
        let xml = """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" \
        xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/"><item id="-1" parentID="-1">\
        <dc:title>Song</dc:title><dc:creator>Artist</dc:creator><upnp:album>Album</upnp:album>\
        <r:streamContent>Artist - Song</r:streamContent></item></DIDL-Lite>
        """
        let item = DIDLParser.parse(xml).first
        XCTAssertEqual(item?.creator, "Artist")
        XCTAssertEqual(item?.album, "Album")
        XCTAssertEqual(item?.streamContent, "Artist - Song")
    }

    func testEmptyInputGivesNoItems() {
        XCTAssertTrue(DIDLParser.parse("").isEmpty)
        XCTAssertTrue(DIDLParser.parse("<DIDL-Lite></DIDL-Lite>").isEmpty)
    }
}

final class ZoneGroupParserTests: XCTestCase {
    func testParsesGroupsMembersAndHosts() {
        let xml = """
        <ZoneGroupState><ZoneGroups>\
        <ZoneGroup Coordinator="RINCON_A" ID="RINCON_A:1">\
        <ZoneGroupMember UUID="RINCON_A" Location="http://192.168.4.54:1400/xml/device_description.xml" ZoneName="Office"/>\
        <ZoneGroupMember UUID="RINCON_B" Location="http://192.168.4.55:1400/xml/device_description.xml" ZoneName="Office" Invisible="1"/>\
        <ZoneGroupMember UUID="RINCON_X" ZoneName="No Location"/>\
        </ZoneGroup>\
        <ZoneGroup Coordinator="RINCON_C" ID="RINCON_C:2">\
        <ZoneGroupMember UUID="RINCON_C" Location="http://192.168.4.60:1400/xml/device_description.xml" ZoneName="Kitchen"/>\
        </ZoneGroup></ZoneGroups></ZoneGroupState>
        """
        let groups = ZoneGroupParser.parse(xml)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].id, "RINCON_A:1")
        XCTAssertEqual(groups[0].coordinator, "RINCON_A")
        XCTAssertEqual(groups[0].members.map(\.uuid), ["RINCON_A", "RINCON_B"], "a member with no Location is skipped")
        XCTAssertEqual(groups[0].members[0].host, "192.168.4.54")
        XCTAssertFalse(groups[0].members[0].invisible)
        XCTAssertTrue(groups[0].members[1].invisible)
        XCTAssertEqual(groups[1].members.first?.name, "Kitchen")
    }

    // MARK: Favorite artists (Cafe Music BGM channel)

    func testArtistFavoriteBecomesAQueueableContainer() {
        let uri = SonosController.artistURI(itemID: "10052064artist:UCabc", desc: "SA_RINCON72711_X_#Svc72711-0-Token",
                                            snBySid: ["284": "32"])
        XCTAssertEqual(uri, "x-rincon-cpcontainer:10052064artist%3AUCabc?sid=284&flags=8300&sn=32")
        XCTAssertEqual(Listen.kind(for: uri!), .playlist)
        XCTAssertEqual(Listen.service(uri: uri!, metadata: "", hint: "Artist"), "YouTube Music")
        XCTAssertNil(SonosController.artistURI(itemID: "x", desc: "Artist", snBySid: [:]), "no account token")
    }

    func testDescIsParsedFromResMD() {
        let xml = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/"><container id="10052064abc" parentID="x"><dc:title>Cafe Music BGM channel</dc:title><upnp:class>object.container.person.musicArtist.#ARTIST</upnp:class><desc id="cdudn">SA_RINCON72711_X_#Svc72711-0-Token</desc></container></DIDL-Lite>"#
        let item = DIDLParser.parse(xml).first
        XCTAssertEqual(item?.desc, "SA_RINCON72711_X_#Svc72711-0-Token")
        XCTAssertEqual(item?.id, "10052064abc")
    }

    func testArtistVariantsCoverPlaylistFlagsAndRadio() {
        var artist = Listen(title: "Cafe Music BGM channel", uri: "x-rincon-cpcontainer:10050044ALkSOiABC?sid=284&flags=8300&sn=32",
                            metadata: "<upnp:class>object.container.person.musicArtist.#ARTIST</upnp:class>", artURL: nil)
        artist.kind = .playlist
        let links = artist.artistVariants.map(\.uri)
        XCTAssertEqual(links.count, 5)
        XCTAssertTrue(links.contains("x-rincon-cpcontainer:10050044ALkSOiABC?sid=284&flags=76&sn=32"))
        XCTAssertTrue(links.contains("x-sonosapi-radio:ALkSOiABC?sid=284&flags=8300&sn=32"))
        XCTAssertEqual(artist.artistVariants.last?.kind, .station, "radio plays like a station")
        XCTAssertTrue(Fixture.playlist("abc", "Mix").artistVariants.isEmpty, "only for artists")
        var radio = artist
        radio.uri = "x-sonosapi-radio:ALkSOiABC?sid=284&flags=8300&sn=32"
        XCTAssertTrue(radio.artistVariants.map(\.uri).contains("x-rincon-cpcontainer:10050044ALkSOiABC?sid=284&flags=8300&sn=32"),
                      "an artist saved as radio by 0.92 gets its container back")
    }
}

final class PlayModeTests: XCTestCase {
    func testRepeatTurnsOnAndOffAndKeepsShuffle() {
        XCTAssertEqual(PlayMode.togglingRepeat("NORMAL"), "REPEAT_ALL")
        XCTAssertEqual(PlayMode.togglingRepeat("REPEAT_ALL"), "NORMAL")
        XCTAssertEqual(PlayMode.togglingRepeat("REPEAT_ONE"), "NORMAL")
        XCTAssertEqual(PlayMode.togglingRepeat("SHUFFLE_NOREPEAT"), "SHUFFLE")
        XCTAssertEqual(PlayMode.togglingRepeat("SHUFFLE"), "SHUFFLE_NOREPEAT")
        XCTAssertEqual(PlayMode.togglingRepeat("SHUFFLE_REPEAT_ONE"), "SHUFFLE_NOREPEAT")
        XCTAssertEqual(PlayMode.togglingRepeat(""), "REPEAT_ALL", "unknown mode counts as off")
        XCTAssertEqual(PlayMode.togglingShuffle("NORMAL"), "SHUFFLE_NOREPEAT")
        XCTAssertEqual(PlayMode.togglingShuffle("SHUFFLE_NOREPEAT"), "NORMAL")
        XCTAssertEqual(PlayMode.togglingShuffle("REPEAT_ALL"), "SHUFFLE", "shuffle on, repeat kept")
        XCTAssertEqual(PlayMode.togglingShuffle("SHUFFLE"), "REPEAT_ALL", "shuffle off, repeat kept")
        XCTAssertEqual(PlayMode.togglingShuffle(""), "SHUFFLE_NOREPEAT", "unknown mode counts as off")
    }

    func testOnlyTheQueueCanRepeat() {
        var np = NowPlaying()
        np.sourceURI = "x-rincon-queue:RINCON_000E58123456789001400#0"
        XCTAssertTrue(np.isQueue)
        np.sourceURI = "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"
        XCTAssertFalse(np.isQueue)
    }
}

final class WidgetRoomChoiceTests: XCTestCase {
    private func g(_ id: String, playing: Bool, members: [String]? = nil) -> WidgetRoomChoice.Group {
        .init(id: id, members: members ?? [id], isPlaying: playing)
    }

    func testStaysOnTheLastGroupWhenItPauses() {
        let groups = [g("Bedroom", playing: false), g("Office", playing: false)]
        XCTAssertEqual(WidgetRoomChoice.choose(groups, pinned: nil, lastShown: "Office", lastPlaying: ["Office"]), 1)
    }

    func testStaysPutWhileAnotherGroupKeepsPlaying() {
        let groups = [g("Bedroom", playing: true), g("Office", playing: false)]
        XCTAssertEqual(WidgetRoomChoice.choose(groups, pinned: nil, lastShown: "Office", lastPlaying: ["Bedroom", "Office"]), 1)
    }

    func testMovesToAGroupThatJustStartedPlaying() {
        let groups = [g("Bedroom", playing: true), g("Office", playing: true)]
        XCTAssertEqual(WidgetRoomChoice.choose(groups, pinned: nil, lastShown: "Bedroom", lastPlaying: ["Bedroom"]), 1)
    }

    func testPinnedRoomWinsAndMatchesAnyMember() {
        let groups = [g("Bedroom", playing: true), g("Kitchen", playing: false, members: ["Kitchen", "Patio"])]
        XCTAssertEqual(WidgetRoomChoice.choose(groups, pinned: "patio", lastShown: "Bedroom", lastPlaying: []), 1)
    }

    func testFirstTimeShowsAPlayingGroup() {
        let groups = [g("Bedroom", playing: false), g("Office", playing: true)]
        XCTAssertEqual(WidgetRoomChoice.choose(groups, pinned: nil, lastShown: nil, lastPlaying: []), 1)
    }
}

final class OptimisticPressTests: SandboxedTestCase {
    func testLockScreenPressesShowTheirResultRightAway() {
        var np = NowPlaying()
        np.title = "KEXP"
        np.state = .playing
        np.volume = 98
        np.playMode = "SHUFFLE_NOREPEAT"
        XCTAssertEqual(AppModel.optimistic(np, after: .playPause)?.isPlaying, false)
        XCTAssertEqual(AppModel.optimistic(np, after: .toggleMute)?.isMuted, true)
        XCTAssertEqual(AppModel.optimistic(np, after: .volumeUp)?.volume, 100, "capped at 100")
        XCTAssertEqual(AppModel.optimistic(np, after: .volumeDown)?.volume, 93)
        XCTAssertEqual(AppModel.optimistic(np, after: .toggleRepeat)?.playMode, "SHUFFLE", "repeat on, shuffle kept")
        XCTAssertNil(AppModel.optimistic(np, after: .nextTrack), "a skip can't be predicted")
    }
}

/// Reading the speakers' lists as a Sonos controller, so Audible books are included (2.25).
final class ControllerUserAgentTests: XCTestCase {
    func testOnlyListReadsSayTheyAreASonosController() {
        let agent = SOAPClient.userAgent(for: .contentDirectory)
        XCTAssertEqual(agent, SOAPClient.controllerUserAgent)
        // The speakers want "Sonos/<major>.<minor>-<build>", 33.0-0 or newer; a bare "Sonos/33" is ignored.
        XCTAssertNotNil(agent?.range(of: #"Sonos/\d+\.\d+-\d+"#, options: .regularExpression))
        XCTAssertNil(SOAPClient.userAgent(for: .avTransport))
        XCTAssertNil(SOAPClient.userAgent(for: .alarmClock))
    }
}
