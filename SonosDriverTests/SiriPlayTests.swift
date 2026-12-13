import XCTest
@testable import SonosDriver

/// Siri and Shortcuts (2.99): "play a genre or a favorite Channel on a speaker or a preset,
/// with an optional volume". Checked end to end against a pretend home whose speakers group
/// and ungroup the way real ones do. Nothing goes on the network.
final class SiriPlayTests: PretendSonosTestCase {
    private var home: PretendHome!
    private let kexp = Fixture.station("s24861", "KEXP", genre: .rock, favorite: true)
    private let jazzA = Fixture.playlist("jza", "Jazz Mornings", genre: .jazz, favorite: true)
    private let jazzB = Fixture.playlist("jzb", "Late Jazz", genre: .jazz, favorite: true)
    private let jazzNotFavorite = Fixture.playlist("jzc", "Jazz I Tried Once", genre: .jazz)

    override func setUp() {
        super.setUp()
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id, den.id], [office.id]])
        let home = self.home!
        PretendSonos.answer { home.answer($0) }
    }

    @MainActor
    private func model() async throws -> AppModel {
        let model = AppModel()
        for listen in [kexp, jazzA, jazzB, jazzNotFavorite] { model.library.upsert(listen) }
        model.groups = try await SonosController.fetchGroups(via: kitchen.host)
        model.connection = .connected
        model.presets = GroupPresets.all
        return model
    }

    private func speaker(_ p: SonosPlayer, savedAs name: String? = nil) -> String { "speaker:\(p.id)|\(name ?? p.name)" }
    private func channel(_ l: Listen) -> String { "channel:" + l.uri }

    /// What reached one speaker that would start music, change it or stop it.
    private func musicCommands(to host: String) -> [PretendSonos.Request] {
        PretendSonos.requests.filter { r in
            r.host == host && (["Play", "Pause", "Stop", "AddURIToQueue", "RemoveAllTracksFromQueue", "Seek"].contains(r.action)
                || (r.action == "SetAVTransportURI" && !(r.arg("CurrentURI") ?? "").hasPrefix("x-rincon:")))
        }
    }

    // MARK: What Siri says when it can't

    @MainActor
    func testNoSpeakersFound() async {
        home.empty = true
        let model = AppModel()
        model.library.upsert(kexp)
        let said = await model.playFromSiri(music: channel(kexp), place: speaker(office), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        XCTAssertTrue(PretendSonos.requests.allSatisfy { !["Play", "SetAVTransportURI", "AddURIToQueue"].contains($0.action) })
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testASpeakerThatIsGone() async throws {
        let model = try await model()
        let garage = SonosPlayer(id: "RINCON_GARAGE01400", name: "Garage", host: "10.0.0.99")
        let said = await model.playFromSiri(music: channel(kexp), place: speaker(garage), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriSpeakerGone, room: "Garage"))
        XCTAssertTrue(PretendSonos.requests("Play").isEmpty, "nothing plays anywhere else instead")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testAPresetThatIsGone() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: channel(kexp), place: "preset:\(UUID().uuidString)|Upstairs", volume: nil)
        XCTAssertEqual(said, Messages.text(.siriSpeakerGone, room: "Upstairs"))
        XCTAssertTrue(PretendSonos.requests("Play").isEmpty)
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testAPlayTheSpeakerRefuses() async throws {
        home.refusePlay = "714"
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: speaker(office), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriCouldNotPlay, room: "Office", channel: "Jazz Mornings"))
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testAPlayThatWorksSaysSo() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: speaker(office), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Office", channel: "Jazz Mornings"))
        XCTAssertEqual(PretendSonos.requests("AddURIToQueue").last?.arg("EnqueuedURI"), jazzA.uri)
        XCTAssertEqual(PretendSonos.requests("Play").last?.host, office.host)
        model.nowPlaying = NowPlaying()
    }

    // MARK: Volume

    @MainActor
    func testTheVolumeIsSetBeforeTheMusicStarts() async throws {
        let model = try await model()
        _ = await model.playFromSiri(music: channel(jazzA), place: speaker(office), volume: 25)
        let toOffice = PretendSonos.requests.filter { $0.host == office.host }
        let volumeAt = toOffice.firstIndex { $0.action == "SetGroupVolume" || $0.action == "SetVolume" }
        let musicAt = toOffice.firstIndex { ["AddURIToQueue", "Play"].contains($0.action) }
        XCTAssertNotNil(volumeAt, "the volume was set")
        XCTAssertNotNil(musicAt, "the music was started")
        if let volumeAt, let musicAt { XCTAssertLessThan(volumeAt, musicAt, "so the morning doesn't start at last night's volume") }
        XCTAssertEqual(toOffice.first { $0.action == "SetGroupVolume" || $0.action == "SetVolume" }?.arg("DesiredVolume"), "25")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testTheVolumeNeverGoesAboveMaxVolume() async throws {
        GroupPresets.defaults.set(30, forKey: GroupPresets.maxVolumeKey)
        let model = try await model()
        _ = await model.playFromSiri(music: channel(kexp), place: speaker(office), volume: 90)
        let volumes = PretendSonos.requests.filter { $0.action == "SetGroupVolume" || $0.action == "SetVolume" }
            .compactMap { $0.arg("DesiredVolume").flatMap(Int.init) }
        XCTAssertFalse(volumes.isEmpty)
        XCTAssertTrue(volumes.allSatisfy { $0 <= 30 }, "sent \(volumes) with Max volume at 30")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNoVolumeLeavesTheVolumeAlone() async throws {
        let model = try await model()
        _ = await model.playFromSiri(music: channel(kexp), place: speaker(office), volume: nil)
        XCTAssertTrue(PretendSonos.requests("SetGroupVolume").isEmpty)
        XCTAssertTrue(PretendSonos.requests("SetVolume").isEmpty)
        model.nowPlaying = NowPlaying()
    }

    // MARK: One speaker out of a group

    @MainActor
    func testASpeakerInAGroupPlaysAloneAndTheLeaderKeepsPlaying() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: speaker(den), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Den", channel: "Jazz Mornings"))
        XCTAssertFalse(home.together(kitchen.id, den.id), "Den left the Kitchen's group")
        XCTAssertEqual(musicCommands(to: kitchen.host).map(\.action), [], "the Kitchen was left playing what it played")
        XCTAssertEqual(musicCommands(to: den.host).last?.action, "Play")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testTheGroupsLeaderPlaysAloneAndTheOthersKeepPlaying() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: speaker(kitchen), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: "Jazz Mornings"))
        XCTAssertFalse(home.together(kitchen.id, den.id), "the Kitchen left its group")
        XCTAssertEqual(musicCommands(to: den.host).map(\.action), [], "the Den was left playing what it played")
        XCTAssertEqual(musicCommands(to: kitchen.host).last?.action, "Play")
        XCTAssertTrue(PretendSonos.requests("BecomeCoordinatorOfStandaloneGroup").isEmpty
                      || !PretendSonos.requests("DelegateGroupCoordinationTo").isEmpty,
                      "a leader hands its group on rather than breaking it up")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testASpeakerAlreadyOnItsOwnIsNotRegrouped() async throws {
        let model = try await model()
        _ = await model.playFromSiri(music: channel(kexp), place: speaker(office), volume: nil)
        XCTAssertTrue(PretendSonos.requests("BecomeCoordinatorOfStandaloneGroup").isEmpty)
        XCTAssertTrue(PretendSonos.requests("DelegateGroupCoordinationTo").isEmpty)
        XCTAssertTrue(home.together(kitchen.id, den.id), "the Kitchen and Den weren't touched")
        model.nowPlaying = NowPlaying()
    }

    // MARK: A preset

    @MainActor
    func testAPresetGroupsItsSpeakersAndPlaysOnThem() async throws {
        let downstairs = try XCTUnwrap(GroupPresets.save(name: "Downstairs", rooms: ["Office", "Den"]))
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: "preset:\(downstairs.id.uuidString)|Downstairs", volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Downstairs", channel: "Jazz Mornings"))
        XCTAssertTrue(home.together(office.id, den.id))
        let leader = try XCTUnwrap(PretendSonos.requests("Play").last?.host)
        XCTAssertTrue([office.host, den.host].contains(leader), "played on the preset's group")
        model.nowPlaying = NowPlaying()
    }

    // MARK: A genre

    @MainActor
    func testAGenrePlaysOneOfItsFavorites() async throws {
        let model = try await model()
        for _ in 0..<6 {
            PretendSonos.reset()
            let home = self.home!
            PretendSonos.answer { home.answer($0) }
            _ = await model.playFromSiri(music: "genre:Jazz", place: speaker(office), volume: nil)
            let queued = PretendSonos.requests("AddURIToQueue").last?.arg("EnqueuedURI")
            XCTAssertTrue([jazzA.uri, jazzB.uri].contains(queued ?? ""), "played \(queued ?? "nothing")")
        }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testAGenreYouHaveNoChannelsInSaysItCouldNotFindIt() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: "genre:Classical", place: speaker(office), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriNotFound))
        XCTAssertTrue(PretendSonos.requests("Play").isEmpty)
        model.nowPlaying = NowPlaying()
    }

    // MARK: Renaming doesn't break a saved Shortcut

    @MainActor
    func testARenamedSpeakerStillWorks() async throws {
        home.rename(den.id, to: "Study")
        let model = try await model()
        let said = await model.playFromSiri(music: channel(jazzA), place: speaker(den, savedAs: "Den"), volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Study", channel: "Jazz Mornings"))
        XCTAssertEqual(musicCommands(to: den.host).last?.action, "Play", "the same speaker, under its new name")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testARenamedPresetStillWorks() async throws {
        let preset = try XCTUnwrap(GroupPresets.save(name: "Downstairs", rooms: ["Kitchen", "Den"]))
        GroupPresets.rename(preset.id, to: "Main Floor")
        let model = try await model()
        let said = await model.playFromSiri(music: channel(kexp), place: "preset:\(preset.id.uuidString)|Downstairs", volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Main Floor", channel: "KEXP"))
        model.nowPlaying = NowPlaying()
    }

    func testASavedShortcutKeepsItsPlaceWithoutAskingTheSpeakers() async throws {
        let saved = speaker(den)
        let found = try await SpeakerChoiceQuery().entities(for: [saved])
        XCTAssertEqual(found.map(\.name), ["Den"])
        XCTAssertTrue(PretendSonos.requests.isEmpty, "works away from home too")
    }
}

/// A pretend home: speakers that group, ungroup and hand groups on the way real ones do, and
/// say they're playing once asked to play.
final class PretendHome: @unchecked Sendable {
    private let lock = NSLock()
    private var players: [String: SonosPlayer]          // by ID
    private var byHost: [String: String] = [:]          // host → ID
    private var groups: [[String]]                       // each group: leader first
    var empty = false
    /// A UPnP error code the speakers answer to any request to start music.
    var refusePlay: String?
    /// False: the rooms have nothing loaded (an empty queue, stopped).
    var playing = true
    /// A radio stream the rooms are playing instead of a queue (no next song to skip to).
    var station: String?
    /// A UPnP error code the speakers answer to Next (skip a song).
    var refuseNext: String?
    /// Only the rooms led by these hosts are playing (nil: every room follows `playing`).
    var playingHosts: Set<String>?
    /// The rooms play a single track (one song in the queue).
    var singleTrack = false
    /// No speaker answers at all.
    var unreachable = false
    /// A UPnP error code the speakers answer to Pause.
    var refusePause: String?
    /// A UPnP error code the speakers answer to Stop.
    var refuseStop: String?
    /// Speakers (by host) that refuse both Pause and Stop.
    var refuseStoppingHosts: Set<String> = []
    /// Pause and Stop get no answer at all (everything else still answers).
    var stoppingUnanswered = false

    init(players: [SonosPlayer], groups: [[String]]) {
        self.players = Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0) })
        for p in players { byHost[p.host] = p.id }
        self.groups = groups
    }

    func rename(_ id: String, to name: String) {
        lock.withLock { if let p = players[id] { players[id] = SonosPlayer(id: id, name: name, host: p.host) } }
    }

    func together(_ a: String, _ b: String) -> Bool {
        lock.withLock { groups.contains { $0.contains(a) && $0.contains(b) } }
    }

    private func leave(_ id: String) {
        guard let i = groups.firstIndex(where: { $0.contains(id) }) else { return }
        groups[i].removeAll { $0 == id }
        if groups[i].isEmpty { groups.remove(at: i) }
    }

    func answer(_ r: PretendSonos.Request) -> PretendSonos.Reply {
        lock.withLock {
            if unreachable { return .unreachable }
            let me = byHost[r.host] ?? ""
            let playing = playingHosts.map { $0.contains(r.host) } ?? self.playing
            switch r.action {
            case "GetZoneGroupState":
                return .ok([("ZoneGroupState", empty ? "<ZoneGroupState><ZoneGroups></ZoneGroups></ZoneGroupState>" : topology())])
            case "GetHouseholdID":
                return .ok([("CurrentHouseholdID", "")])
            case "BecomeCoordinatorOfStandaloneGroup":
                leave(me)
                groups.append([me])
                return .ok([])
            case "DelegateGroupCoordinationTo":
                guard let i = groups.firstIndex(where: { $0.first == me }), let next = r.arg("NewCoordinator") else { return .fault("701") }
                var rest = groups[i].filter { $0 != me && $0 != next }
                rest.insert(next, at: 0)
                groups[i] = rest
                if r.arg("RejoinGroup") != "1" { groups.append([me]) } else { groups[i].append(me) }
                return .ok([])
            case "SetAVTransportURI" where (r.arg("CurrentURI") ?? "").hasPrefix("x-rincon:"):
                let leader = String((r.arg("CurrentURI") ?? "").dropFirst("x-rincon:".count))
                leave(me)
                if let i = groups.firstIndex(where: { $0.first == leader }) { groups[i].append(me) } else { groups.append([leader, me]) }
                return .ok([])
            case "Pause" where stoppingUnanswered, "Stop" where stoppingUnanswered:
                return .unreachable
            case "Pause" where refuseStoppingHosts.contains(r.host), "Stop" where refuseStoppingHosts.contains(r.host):
                return .fault("701")
            case "Pause" where refusePause != nil:
                return .fault(refusePause!)
            case "Stop" where refuseStop != nil:
                return .fault(refuseStop!)
            case "Next" where refuseNext != nil:
                return .fault(refuseNext!)
            case "SetAVTransportURI", "AddURIToQueue", "Play":
                if let code = refusePlay { return .fault(code) }
                return .ok(r.action == "AddURIToQueue" ? [("FirstTrackNumberEnqueued", "1"), ("NumTracksAdded", "20"), ("NewQueueLength", "20")] : [])
            case "GetTransportInfo":
                return .ok([("CurrentTransportState", playing ? "PLAYING" : "STOPPED"), ("CurrentTransportStatus", "OK"), ("CurrentSpeed", "1")])
            case "GetPositionInfo":
                guard playing else { return .ok([("Track", "0"), ("TrackDuration", ""), ("TrackMetaData", ""), ("TrackURI", ""), ("RelTime", "")]) }
                return .ok([("Track", "1"), ("TrackDuration", "0:03:00"), ("TrackMetaData", Self.track), ("TrackURI", "x-sonos-http:track1.mp4?sid=284"),
                            ("RelTime", "0:00:05")])
            case "GetMediaInfo":
                guard playing else { return .ok([("NrTracks", "0"), ("CurrentURI", ""), ("CurrentURIMetaData", "")]) }
                if let station { return .ok([("NrTracks", "1"), ("CurrentURI", station), ("CurrentURIMetaData", "")]) }
                return .ok([("NrTracks", singleTrack ? "1" : "20"), ("CurrentURI", "x-rincon-queue:\(me)#0"), ("CurrentURIMetaData", "")])
            case "GetTransportSettings": return .ok([("PlayMode", "NORMAL")])
            case "GetVolume", "GetGroupVolume": return .ok([("CurrentVolume", "20")])
            case "GetMute", "GetGroupMute": return .ok([("CurrentMute", "0")])
            case "GetRemainingSleepTimerDuration": return .ok([("RemainingSleepTimerDuration", "")])
            case "Browse": return .ok([("Result", "<DIDL-Lite></DIDL-Lite>"), ("NumberReturned", "0"), ("TotalMatches", "0")])
            default: return .ok([])
            }
        }
    }

    static let track = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/"><item id="-1" parentID="-1"><dc:title>Song One</dc:title><dc:creator>Some Artist</dc:creator><upnp:album>Some Album</upnp:album><upnp:class>object.item.audioItem.musicTrack</upnp:class></item></DIDL-Lite>"#

    private func topology() -> String {
        func member(_ id: String) -> String {
            guard let p = players[id] else { return "" }
            return #"<ZoneGroupMember UUID="\#(p.id)" Location="http://\#(p.host):1400/xml/device_description.xml" ZoneName="\#(p.name.xmlEscaped)"/>"#
        }
        let body = groups.map { g in
            #"<ZoneGroup Coordinator="\#(g[0])" ID="\#(g[0]):1">"# + g.map(member).joined() + "</ZoneGroup>"
        }.joined()
        return "<ZoneGroupState><ZoneGroups>" + body + "</ZoneGroups></ZoneGroupState>"
    }
}
