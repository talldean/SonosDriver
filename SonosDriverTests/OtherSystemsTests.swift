import XCTest
@testable import SonosDriver

/// TODO 1: "make sure this works on other Sonos systems, not just mine." Homes set up unlike
/// Dean's: stereo pairs, a home theater with a Sub and surrounds, a speaker that's switched off,
/// room names with punctuation and accents, many rooms, and favorites from services Dean
/// doesn't use. Speakers are the pretend ones in PretendSonos; nothing goes on the network.
final class OtherSystemsTests: PretendSonosTestCase {

    private func member(_ uuid: String, _ name: String, _ ip: String, extra: String = "", children: String = "") -> String {
        let open = #"<ZoneGroupMember UUID="\#(uuid)" Location="http://\#(ip):1400/xml/device_description.xml" ZoneName="\#(name)" \#(extra)"#
        return children.isEmpty ? open + "/>" : open + ">" + children + "</ZoneGroupMember>"
    }

    private func satellite(_ uuid: String, _ name: String, _ ip: String) -> String {
        #"<Satellite UUID="\#(uuid)" Location="http://\#(ip):1400/xml/device_description.xml" ZoneName="\#(name)" Invisible="1"/>"#
    }

    private func answerTopology(_ groups: [(coordinator: String, members: String)]) {
        let xml = "<ZoneGroupState><ZoneGroups>"
            + groups.map { #"<ZoneGroup Coordinator="\#($0.coordinator)" ID="\#($0.coordinator):99">"# + $0.members + "</ZoneGroup>" }.joined()
            + #"</ZoneGroups><VanishedDevices><Device UUID="RINCON_GARAGE" ZoneName="Garage" Reason="powered off"/></VanishedDevices></ZoneGroupState>"#
        PretendSonos.answer { $0.action == "GetZoneGroupState" ? .ok([("ZoneGroupState", xml)]) : .ok([]) }
    }

    // MARK: Rooms

    func testAStereoPairIsOneRoom() async throws {
        answerTopology([("RINCON_L", member("RINCON_L", "Living Room", "10.0.1.2")
                                    + member("RINCON_R", "Living Room", "10.0.1.3", extra: #"Invisible="1""#))])
        let groups = try await SonosController.fetchGroups(via: "10.0.1.2")
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].members.map(\.name), ["Living Room"], "the right-hand speaker is part of the room, not a room")
        XCTAssertEqual(groups[0].displayName, "Living Room")
        XCTAssertEqual(groups[0].coordinator.host, "10.0.1.2")
    }

    func testAHomeTheaterWithSubAndSurroundsIsOneRoom() async throws {
        let surrounds = satellite("RINCON_SUB", "TV Room", "10.0.1.21") + satellite("RINCON_LS", "TV Room", "10.0.1.22")
            + satellite("RINCON_RS", "TV Room", "10.0.1.23")
        answerTopology([("RINCON_ARC", member("RINCON_ARC", "TV Room", "10.0.1.20", children: surrounds))])
        let groups = try await SonosController.fetchGroups(via: "10.0.1.20")
        XCTAssertEqual(groups.map(\.displayName), ["TV Room"])
        XCTAssertEqual(groups[0].members.count, 1, "the Sub and surrounds aren't rooms of their own")
    }

    func testASpeakerThatIsSwitchedOffIsNotARoom() async throws {
        answerTopology([("RINCON_K", member("RINCON_K", "Kitchen", "10.0.1.30"))])
        let groups = try await SonosController.fetchGroups(via: "10.0.1.30")
        XCTAssertEqual(groups.map(\.coordinator.name), ["Kitchen"], "Garage is listed only as vanished")
    }

    func testAGroupOfOnlyHiddenSpeakersIsLeftOut() async throws {
        answerTopology([("RINCON_K", member("RINCON_K", "Kitchen", "10.0.1.30")),
                        ("RINCON_SUBX", member("RINCON_SUBX", "Sub", "10.0.1.31", extra: #"Invisible="1""#))])
        let groups = try await SonosController.fetchGroups(via: "10.0.1.30")
        XCTAssertEqual(groups.map(\.coordinator.name), ["Kitchen"])
    }

    func testRoomNamesWithPunctuationAndAccentsComeThroughIntact() async throws {
        let names = ["Dean’s Office", "Kids & Toys", "Küche", "\"Studio\"", "Patio <Back>", "Mom's Room"]
        let escaped = names.map(\.xmlEscaped)
        answerTopology(escaped.enumerated().map { i, name in
            ("RINCON_\(i)", member("RINCON_\(i)", name, "10.0.2.\(i + 1)"))
        })
        let groups = try await SonosController.fetchGroups(via: "10.0.2.1")
        XCTAssertEqual(Set(groups.map(\.coordinator.name)), Set(names))
    }

    func testABigHomeListsEveryRoomInAlphabeticalOrder() async throws {
        let names = (1...32).map { "Room \(String(format: "%02d", $0))" }.shuffled()
        answerTopology(names.enumerated().map { i, name in ("RINCON_\(i)", member("RINCON_\(i)", name, "10.0.3.\(i + 1)")) })
        let groups = try await SonosController.fetchGroups(via: "10.0.3.1")
        XCTAssertEqual(groups.map(\.coordinator.name), names.sorted())
    }

    func testAGroupLedByAStereoPairCountsRoomsNotSpeakers() async throws {
        answerTopology([("RINCON_L", member("RINCON_L", "Living Room", "10.0.1.2")
                                    + member("RINCON_R", "Living Room", "10.0.1.3", extra: #"Invisible="1""#)
                                    + member("RINCON_K", "Kitchen", "10.0.1.30")
                                    + member("RINCON_D", "Dining", "10.0.1.31"))])
        let groups = try await SonosController.fetchGroups(via: "10.0.1.2")
        XCTAssertEqual(groups.first?.displayName, "Living Room + 2")
    }

    // MARK: Favorites from services Dean doesn't use

    /// A Channel's title must not decide its service. An Apple Music playlist called
    /// "Pandora's Box" is still Apple Music, not Pandora.
    func testATitleThatNamesAnotherServiceDoesNotChangeTheService() {
        let cases: [(title: String, sid: String, description: String)] = [
            ("Pandora's Box: 70s Rock", "204", "Apple Music"),
            ("Best of YouTube 2024", "204", "Apple Music"),
            ("Soma Chill", "2", "Deezer"),
            ("TuneIn Tonight", "174", "TIDAL"),
            ("Spotify Wrapped Throwbacks", "204", "Apple Music"),
            ("Sonos Radio Hits Covered", "31", "Qobuz"),
        ]
        for c in cases {
            let uri = "x-rincon-cpcontainer:1006206cplaylist%3apl.\(abs(c.title.hashValue))?sid=\(c.sid)&flags=8300&sn=3"
            let metadata = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/"><item id="1006206c"><dc:title>\#(c.title.xmlEscaped)</dc:title></item></DIDL-Lite>"#
            let listen = Listen(title: c.title, uri: uri, metadata: metadata, artURL: nil, serviceHint: c.description)
            XCTAssertEqual(listen.service, c.description, "“\(c.title)” on \(c.description)")
        }
    }

    func testFavoritesFromUnfamiliarServicesStillImportAsChannels() {
        let favorites: [(uri: String, description: String)] = [
            ("x-rincon-cpcontainer:1006206cplaylist%3apl.abc?sid=204&flags=8300&sn=3", "Apple Music"),
            ("x-rincon-cpcontainer:1006206cplaylist%3a123?sid=2&flags=8300&sn=4", "Deezer"),
            ("x-sonosapi-radio:radio%3a987?sid=6&flags=8300&sn=5", "iHeartRadio"),
            ("x-rincon-cpcontainer:1006206calbum%3a55?sid=174&flags=8300&sn=6", "TIDAL"),
        ]
        let items = favorites.enumerated().map { i, f in
            """
            <item id="FV:2/\(i)" parentID="FV:2"><dc:title>Favorite \(i)</dc:title>\
            <upnp:class>object.itemobject.item.sonos-favorite</upnp:class>\
            <res protocolInfo="x">\(f.uri.xmlEscaped)</res><r:description>\(f.description)</r:description></item>
            """
        }.joined()
        let didl = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">"# + items + "</DIDL-Lite>"
        let read = SonosController.readFavorites(from: ["Result": didl, "NumberReturned": "4", "TotalMatches": "4"], host: "10.0.0.1")
        XCTAssertEqual(read.listens.count, 4)
        XCTAssertEqual(read.listens.map(\.service), favorites.map(\.description), "each keeps the service Sonos named")
        XCTAssertTrue(read.listens.allSatisfy { $0.kind != .other }, "all of them can be played")
        let known = Set(SonosServices.byID.values)
        XCTAssertTrue(read.listens.allSatisfy { !known.contains($0.service) }, "none is passed off as a service the app knows")
    }

    func testTheTVAndLineInAreNotChannels() {
        XCTAssertEqual(Listen.kind(for: "x-sonos-htastream:RINCON_ARC01400:spdif"), .other)
        XCTAssertEqual(Listen.kind(for: "x-rincon-stream:RINCON_PORT01400"), .other)
    }
}
