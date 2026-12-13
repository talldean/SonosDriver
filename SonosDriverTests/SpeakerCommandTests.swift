import XCTest
@testable import SonosDriver

/// What the app actually tells the speakers. Each test runs a command against the pretend Sonos
/// system (PretendSonos) and checks the request that arrived: which speaker, which action, and
/// the exact values. Nothing goes on the network.
final class SpeakerCommandTests: PretendSonosTestCase {

    // MARK: Transport

    func testPlayAndPauseGoToTheGroupsLeadingSpeaker() async throws {
        try await SonosController.play(kitchenAndDen)
        try await SonosController.pause(kitchenAndDen)
        XCTAssertEqual(PretendSonos.actions, ["Play", "Pause"])
        XCTAssertEqual(PretendSonos.requests.map(\.host), [kitchen.host, kitchen.host], "never to Den, which only follows")
        XCTAssertEqual(PretendSonos.requests("Play").first?.path, "/MediaRenderer/AVTransport/Control")
        XCTAssertEqual(PretendSonos.requests("Play").first?.arg("Speed"), "1")
        XCTAssertEqual(PretendSonos.requests("Play").first?.arg("InstanceID"), "0")
    }

    func testSkipsAndShuffleRepeatGoToTheLeadingSpeaker() async throws {
        try await SonosController.next(kitchenAndDen)
        try await SonosController.previous(kitchenAndDen)
        try await SonosController.setPlayMode(kitchenAndDen, "SHUFFLE")
        XCTAssertEqual(PretendSonos.actions, ["Next", "Previous", "SetPlayMode"])
        XCTAssertTrue(PretendSonos.requests.allSatisfy { $0.host == kitchen.host })
        XCTAssertEqual(PretendSonos.requests("SetPlayMode").first?.arg("NewPlayMode"), "SHUFFLE")
    }

    // MARK: Volume and Max volume

    func testGroupVolumeIsHeldToMaxVolumeForThisApp() async throws {
        GroupPresets.defaults.set(40, forKey: GroupPresets.maxVolumeKey)
        try await SonosController.setGroupVolume(kitchenAndDen, 80)
        let set = try XCTUnwrap(PretendSonos.requests("SetGroupVolume").first)
        XCTAssertEqual(set.arg("DesiredVolume"), "40", "never louder than Max volume for this app")
        XCTAssertEqual(set.host, kitchen.host)
        XCTAssertEqual(set.path, "/MediaRenderer/GroupRenderingControl/Control")
        XCTAssertEqual(PretendSonos.actions.first, "SnapshotGroupVolume",
                       "the snapshot comes first, so the rooms keep their balance")
    }

    func testAVolumeUnderTheMaxIsSentAsAsked() async throws {
        GroupPresets.defaults.set(40, forKey: GroupPresets.maxVolumeKey)
        try await SonosController.setGroupVolume(kitchenAndDen, 25)
        XCTAssertEqual(PretendSonos.requests("SetGroupVolume").first?.arg("DesiredVolume"), "25")
    }

    func testWithNoMaxVolumesStayBetweenZeroAndAHundred() async throws {
        try await SonosController.setGroupVolume(kitchenAndDen, 73)
        try await SonosController.setGroupVolume(kitchenAndDen, 140)
        try await SonosController.setGroupVolume(kitchenAndDen, -5)
        XCTAssertEqual(PretendSonos.requests("SetGroupVolume").compactMap { $0.arg("DesiredVolume") }, ["73", "100", "0"])
    }

    func testOneSpeakersVolumeGoesToThatSpeakerAndIsHeldToTheMax() async throws {
        GroupPresets.defaults.set(50, forKey: GroupPresets.maxVolumeKey)
        try await SonosController.setPlayerVolume(den, 90)
        let set = try XCTUnwrap(PretendSonos.requests("SetVolume").first)
        XCTAssertEqual(set.host, den.host, "a single speaker's volume is set on that speaker")
        XCTAssertEqual(set.path, "/MediaRenderer/RenderingControl/Control")
        XCTAssertEqual(set.arg("Channel"), "Master")
        XCTAssertEqual(set.arg("DesiredVolume"), "50")
    }

    func testMuteAndUnmute() async throws {
        try await SonosController.setGroupMute(kitchenAndDen, true)
        try await SonosController.setGroupMute(kitchenAndDen, false)
        try await SonosController.setPlayerMute(den, true)
        XCTAssertEqual(PretendSonos.requests("SetGroupMute").compactMap { $0.arg("DesiredMute") }, ["1", "0"])
        XCTAssertEqual(PretendSonos.requests("SetGroupMute").first?.host, kitchen.host)
        XCTAssertEqual(PretendSonos.requests("SetMute").first?.host, den.host)
        XCTAssertEqual(PretendSonos.requests("SetMute").first?.arg("DesiredMute"), "1")
    }

    // MARK: Playing a Channel

    func testAPlaylistReplacesTheQueueAndPlaysFromTheTop() async throws {
        var mix = Fixture.playlist("abc", "Rock & Roll <Live>")
        mix.metadata = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/"><item id="1006004cabc"><dc:title>Rock &amp; Roll &lt;Live&gt;</dc:title></item></DIDL-Lite>"#
        try await SonosController.play(mix, on: kitchenAndDen)

        let order = PretendSonos.actions.filter { $0 != "Seek" }
        XCTAssertEqual(order, ["RemoveAllTracksFromQueue", "AddURIToQueue", "SetAVTransportURI", "Play"])
        XCTAssertTrue(PretendSonos.requests.allSatisfy { $0.host == kitchen.host }, "everything goes to the leading speaker")
        let add = try XCTUnwrap(PretendSonos.requests("AddURIToQueue").first)
        XCTAssertEqual(add.arg("EnqueuedURI"), mix.uri)
        XCTAssertEqual(add.arg("EnqueuedURIMetaData"), mix.metadata, "the playlist's details arrive exactly as saved")
        XCTAssertEqual(PretendSonos.requests("SetAVTransportURI").first?.arg("CurrentURI"),
                       "x-rincon-queue:\(kitchen.id)#0", "the room then plays its own queue")
    }

    func testAStationPlaysDirectlyAndLeavesTheQueueAlone() async throws {
        let station = Listen(title: "Sonos Presents", uri: "x-sonosapi-radio:sonos%3a123?sid=303&flags=8296&sn=13",
                             metadata: "<DIDL-Lite></DIDL-Lite>", artURL: nil)
        try await SonosController.play(station, on: officeAlone)
        XCTAssertEqual(PretendSonos.actions, ["SetAVTransportURI", "Play"])
        XCTAssertEqual(PretendSonos.requests("SetAVTransportURI").first?.arg("CurrentURI"), station.uri)
        XCTAssertEqual(PretendSonos.requests("SetAVTransportURI").first?.arg("CurrentURIMetaData"), station.metadata)
        XCTAssertTrue(PretendSonos.requests.allSatisfy { $0.host == office.host })
    }

    func testAnAudibleBookIsHandedToTheSpeakerNotTheQueue() async throws {
        let book = Listen(title: "Project Hail Mary", uri: "x-rincon-cpcontainer:101340c8reftitle%3aB08G9PRS1K?sid=239&flags=8300&sn=13",
                          metadata: "", artURL: nil)
        XCTAssertEqual(book.service, "Audible")
        try await SonosController.play(book, on: officeAlone)
        XCTAssertEqual(PretendSonos.actions, ["SetAVTransportURI", "Play"], "so Audible can pick up where you left off")
        XCTAssertEqual(PretendSonos.requests("SetAVTransportURI").first?.arg("CurrentURI"), book.uri)
    }

    /// Someone else's Sonos (TODO 1): a household that never had a TuneIn Pro account should
    /// play free TuneIn straight away, and never be asked to reauthorize an account it doesn't have.
    func testWithoutATuneInProAccountAStationPlaysFreeTuneInStraightAway() async throws {
        let kexp = Fixture.station("s32500", "KEXP")
        PretendSonos.answer { $0.arg("CurrentURI")?.contains("sid=333") == true ? .fault("402") : .ok([]) }
        try await SonosController.play(kexp, on: officeAlone)
        let links = PretendSonos.requests("SetAVTransportURI").compactMap { $0.arg("CurrentURI") }
        XCTAssertEqual(links, [kexp.uri], "only the free TuneIn link, with no try at an account this home never had")
        XCTAssertFalse(SonosController.tuneInProRefused, "no reauthorize alert for an account this home doesn't have")
    }

    func testWithATuneInProAccountItIsTriedFirst() async throws {
        TuneIn.proAccountSerial = "7"
        let kexp = Fixture.station("s32500", "KEXP")
        try await SonosController.play(kexp, on: officeAlone)
        let links = PretendSonos.requests("SetAVTransportURI").compactMap { $0.arg("CurrentURI") }
        XCTAssertEqual(links.count, 1)
        XCTAssertTrue(links[0].contains("s32500") && links[0].contains("sid=333") && links[0].contains("sn=7"), links[0])
        XCTAssertEqual(PretendSonos.actions.last, "Play")
        XCTAssertFalse(SonosController.tuneInProRefused)
    }

    func testARefusedTuneInProAccountFallsBackToFreeTuneIn() async throws {
        TuneIn.proAccountSerial = "7"
        let kexp = Fixture.station("s32500", "KEXP")
        PretendSonos.answer { $0.arg("CurrentURI")?.contains("sid=333") == true ? .fault("402") : .ok([]) }
        try await SonosController.play(kexp, on: officeAlone)
        let links = PretendSonos.requests("SetAVTransportURI").compactMap { $0.arg("CurrentURI") }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links.last, kexp.uri, "the station still plays, through free TuneIn")
        XCTAssertEqual(PretendSonos.actions.last, "Play")
        XCTAssertTrue(SonosController.tuneInProRefused, "so the app can explain how to reauthorize")
    }

    // MARK: Grouping

    func testJoiningIsAskedOfTheSpeakerThatJoins() async throws {
        try await SonosController.join(den, to: office)
        let join = try XCTUnwrap(PretendSonos.requests("SetAVTransportURI").first)
        XCTAssertEqual(join.host, den.host)
        XCTAssertEqual(join.arg("CurrentURI"), "x-rincon:\(office.id)")
    }

    func testLeavingAGroupAndHandingItOver() async throws {
        try await SonosController.ungroup(den)
        try await SonosController.handOff(from: kitchen, to: den)
        XCTAssertEqual(PretendSonos.actions, ["BecomeCoordinatorOfStandaloneGroup", "DelegateGroupCoordinationTo"])
        XCTAssertEqual(PretendSonos.requests[0].host, den.host)
        let handOff = PretendSonos.requests[1]
        XCTAssertEqual(handOff.host, kitchen.host, "the speaker leading now hands over")
        XCTAssertEqual(handOff.arg("NewCoordinator"), den.id)
        XCTAssertEqual(handOff.arg("RejoinGroup"), "0", "the old leader leaves the group")
    }

    // MARK: Sleep timer

    func testSleepTimerTimesAreSentAsTheSpeakerExpects() async throws {
        try await SonosController.setSleepTimer(kitchenAndDen, seconds: 30 * 60)
        try await SonosController.setSleepTimer(kitchenAndDen, seconds: 90 * 60 + 5)
        try await SonosController.setSleepTimer(kitchenAndDen, seconds: nil)
        XCTAssertEqual(PretendSonos.requests("ConfigureSleepTimer").compactMap { $0.arg("NewSleepTimerDuration") },
                       ["00:30:00", "01:30:05", ""], "an empty time turns the timer off")
        XCTAssertTrue(PretendSonos.requests.allSatisfy { $0.host == kitchen.host })
    }

    func testTheTimeLeftOnTheSpeakersSleepTimer() async throws {
        PretendSonos.answer { _ in .ok([("RemainingSleepTimerDuration", "0:29:58"), ("CurrentSleepTimerGeneration", "3")]) }
        let left = try await SonosController.sleepTimerRemaining(kitchenAndDen)
        XCTAssertEqual(left, 29 * 60 + 58)
        PretendSonos.answer { _ in .ok([("RemainingSleepTimerDuration", ""), ("CurrentSleepTimerGeneration", "0")]) }
        let none = try await SonosController.sleepTimerRemaining(kitchenAndDen)
        XCTAssertNil(none, "no timer set")
    }

    // MARK: What's playing

    private func answerNowPlaying(muted: [String: Bool]) {
        PretendSonos.answer { request in
            switch request.action {
            case "GetTransportInfo": return .ok([("CurrentTransportState", "PLAYING")])
            case "GetPositionInfo": return .ok([("Track", "1"), ("TrackURI", "x-sonos-spotify:abc"), ("RelTime", "0:01:00"),
                                                 ("TrackDuration", "0:03:00"), ("TrackMetaData", "")])
            case "GetMediaInfo": return .ok([("NrTracks", "12"), ("CurrentURI", "x-rincon-queue:\(self.kitchen.id)#0"),
                                              ("CurrentURIMetaData", "")])
            case "GetTransportSettings": return .ok([("PlayMode", "NORMAL")])
            case "GetGroupVolume": return .ok([("CurrentVolume", "31")])
            case "GetGroupMute": return .ok([("CurrentMute", "0")])
            case "GetMute": return .ok([("CurrentMute", muted[request.host] == true ? "1" : "0")])
            default: return .ok([])
            }
        }
    }

    func testAGroupShowsMutedOnlyWhenEverySpeakerInItIsMuted() async throws {
        answerNowPlaying(muted: [kitchen.host: true, den.host: false])
        var np = try await SonosController.nowPlaying(kitchenAndDen)
        XCTAssertFalse(np.isMuted, "Den is still playing out loud")
        XCTAssertEqual(np.volume, 31)
        XCTAssertTrue(np.isPlaying)

        PretendSonos.reset()
        answerNowPlaying(muted: [kitchen.host: true, den.host: true])
        np = try await SonosController.nowPlaying(kitchenAndDen)
        XCTAssertTrue(np.isMuted)
    }

    // MARK: Sonos Favorites

    func testSonosFavoritesAreAskedForAsASonosController() async throws {
        _ = try await SonosController.sonosFavorites(via: office.host)
        let browse = try XCTUnwrap(PretendSonos.requests("Browse").first)
        XCTAssertEqual(browse.arg("ObjectID"), "FV:2")
        XCTAssertEqual(browse.path, "/MediaServer/ContentDirectory/Control")
        XCTAssertEqual(browse.userAgent, SOAPClient.controllerUserAgent, "or the speakers leave Audible books out")
    }

    func testOnlyListReadsSayTheyAreASonosController() async throws {
        try await SonosController.play(officeAlone)
        try await SonosController.setGroupVolume(officeAlone, 10)
        for request in PretendSonos.requests {
            XCTAssertNotEqual(request.userAgent, SOAPClient.controllerUserAgent, request.action)
        }
    }

    /// Someone else's Sonos (TODO 1): speakers hand out a long list in pages. A home with more
    /// Sonos Favorites than fit in one answer should still get every one of them.
    func testEveryFavoriteIsReadEvenWhenTheSpeakerAnswersInPages() async throws {
        let total = 250, pageSize = 100
        PretendSonos.answer { request in
            guard request.action == "Browse" else { return .ok([]) }
            let start = Int(request.arg("StartingIndex") ?? "") ?? 0
            let asked = Int(request.arg("RequestedCount") ?? "") ?? 0
            let count = max(0, min(pageSize, asked, total - start))
            return .ok([("Result", FavoritesPage.didl(from: start, count: count)),
                        ("NumberReturned", String(count)), ("TotalMatches", String(total)), ("UpdateID", "1")])
        }
        let favorites = try await SonosController.sonosFavorites(via: office.host)
        XCTAssertEqual(favorites.count, total, "all \(total) Sonos Favorites, not just the first page")
        XCTAssertEqual(Set(favorites.map(\.title)).count, total)
    }

    // MARK: Speakers that don't answer, or say no

    func testAnUnpluggedSpeakerShowsAsCantReach() async throws {
        PretendSonos.answer { _ in .unreachable }
        do {
            try await SonosController.play(officeAlone)
            XCTFail("an unplugged speaker can't have played")
        } catch {
            XCTAssertTrue(SonosProblems.isUnreachable(error), "\(error)")
            XCTAssertEqual(SonosProblems.plainEnglish(error), Messages.text(.errorUnreachable))
        }
    }

    func testASpeakersRefusalKeepsItsCode() async throws {
        PretendSonos.answer { _ in .fault("804") }
        do {
            try await SonosController.play(Fixture.playlist("abc", "Mix"), on: officeAlone)
            XCTFail("the speaker said no")
        } catch {
            XCTAssertEqual((error as? SonosError)?.upnpCode, "804")
            XCTAssertFalse(SonosProblems.isUnreachable(error), "a speaker that answered was reached")
        }
    }

    // MARK: Which Sonos system

    func testTheSystemsIDIsAskedOfTheSpeaker() async {
        PretendSonos.answer { $0.action == "GetHouseholdID" ? .ok([("CurrentHouseholdID", " Sonos_Home123 ")]) : .ok([]) }
        let id = await SonosController.householdID(via: office.host)
        XCTAssertEqual(id, "Sonos_Home123")
    }

    func testOlderSpeakersGiveTheSystemsIDOnTheirStatusPage() async {
        PretendSonos.answer { request in
            if request.action == "GetHouseholdID" { return .fault("401") }
            if request.path == "/status/zp" {
                return .page("<ZPSupportInfo><ZPInfo><ZoneName>Office</ZoneName><HouseholdControlID>Sonos_Old456</HouseholdControlID></ZPInfo></ZPSupportInfo>")
            }
            return .ok([])
        }
        let id = await SonosController.householdID(via: office.host)
        XCTAssertEqual(id, "Sonos_Old456")
    }

    // MARK: Alarms

    func testANewAlarmIsCreatedAndAChangedOneUpdated() async throws {
        var alarm = SonosAlarm()
        alarm.roomUUID = kitchen.id
        alarm.startTime = "06:45:00"
        try await SonosController.save(alarm, via: kitchen.host)
        alarm.id = "12"
        try await SonosController.save(alarm, via: kitchen.host)
        try await SonosController.delete(alarm, via: kitchen.host)
        XCTAssertEqual(PretendSonos.actions, ["CreateAlarm", "UpdateAlarm", "DestroyAlarm"])
        XCTAssertEqual(PretendSonos.requests[0].path, "/AlarmClock/Control")
        XCTAssertNil(PretendSonos.requests[0].arg("ID"), "a new alarm has no ID yet")
        XCTAssertEqual(PretendSonos.requests[0].arg("StartLocalTime"), "06:45:00")
        XCTAssertEqual(PretendSonos.requests[0].arg("RoomUUID"), kitchen.id)
        XCTAssertEqual(PretendSonos.requests[1].argNames.first, "ID", "the speaker wants the ID first")
        XCTAssertEqual(PretendSonos.requests[1].arg("ID"), "12")
        XCTAssertEqual(PretendSonos.requests[2].args.map(\.0), ["ID"])
        XCTAssertEqual(PretendSonos.requests[2].arg("ID"), "12")
    }
}

/// Pages of made-up Sonos Favorites, the way a speaker sends them.
enum FavoritesPage {
    static func didl(from start: Int, count: Int) -> String {
        let items = (start..<(start + count)).map { n in
            """
            <item id="FV:2/\(n)" parentID="FV:2" restricted="false"><dc:title>Favorite \(n)</dc:title>\
            <upnp:class>object.itemobject.item.sonos-favorite</upnp:class>\
            <res protocolInfo="x-rincon-cpcontainer:*:*:*">x-rincon-cpcontainer:1006004cfav\(n)?sid=284&amp;flags=76&amp;sn=32</res>\
            <r:description>YouTube Music</r:description></item>
            """
        }.joined()
        return #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">"#
            + items + "</DIDL-Lite>"
    }
}
