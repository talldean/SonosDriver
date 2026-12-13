import Combine
import XCTest
@testable import SonosDriver

/// Settings got laggy because screens redrew when nothing had changed, and each redraw did a
/// lot of work (Dean, Dec 13). These tests fail if either creeps back in: a poll that finds
/// nothing new must not redraw anything, and the figures every screen asks for must stay quick
/// on a big library.
final class RedrawTests: PretendSonosTestCase {

    // MARK: A track playing on

    private func position(_ time: String) -> [String: String] {
        ["Track": "3", "TrackURI": "x-sonos-http:ytm%3atrack1.mp4?sid=284&flags=8&sn=32",
         "RelTime": time, "TrackDuration": "0:04:00", "TrackMetaData": ""]
    }

    private let media = ["CurrentURI": "x-rincon-queue:RINCON_KITCHEN01400#0", "NrTracks": "25", "CurrentURIMetaData": ""]

    func testATrackPlayingOnIsNotAChangeOnScreen() {
        let a = SonosController.describe(transport: ["CurrentTransportState": "PLAYING"], position: position("0:01:00"),
                                         media: media, playMode: "NORMAL", host: kitchen.host)
        let b = SonosController.describe(transport: ["CurrentTransportState": "PLAYING"], position: position("0:01:02"),
                                         media: media, playMode: "NORMAL", host: kitchen.host)
        XCTAssertEqual(a, b, "two seconds further into the same track: nothing on screen changes")
    }

    func testRealChangesAreChanges() {
        let base = SonosController.describe(transport: ["CurrentTransportState": "PLAYING"], position: position("0:01:00"),
                                            media: media, playMode: "NORMAL", host: kitchen.host)
        let paused = SonosController.describe(transport: ["CurrentTransportState": "PAUSED_PLAYBACK"], position: position("0:01:00"),
                                              media: media, playMode: "NORMAL", host: kitchen.host)
        let shuffled = SonosController.describe(transport: ["CurrentTransportState": "PLAYING"], position: position("0:01:00"),
                                                media: media, playMode: "SHUFFLE", host: kitchen.host)
        var louder = base
        louder.volume += 5
        XCTAssertNotEqual(base, paused)
        XCTAssertNotEqual(base, shuffled)
        XCTAssertNotEqual(base, louder)
    }

    // MARK: Polls that find nothing new

    private func topology(denJoined: Bool) -> String {
        func member(_ p: SonosPlayer) -> String {
            #"<ZoneGroupMember UUID="\#(p.id)" Location="http://\#(p.host):1400/xml/device_description.xml" ZoneName="\#(p.name)"/>"#
        }
        let kitchenGroup = #"<ZoneGroup Coordinator="\#(kitchen.id)" ID="\#(kitchen.id):1">"# + member(kitchen)
            + (denJoined ? member(den) : "") + "</ZoneGroup>"
        let denGroup = denJoined ? "" : #"<ZoneGroup Coordinator="\#(den.id)" ID="\#(den.id):2">"# + member(den) + "</ZoneGroup>"
        return "<ZoneGroupState><ZoneGroups>" + kitchenGroup + denGroup + "</ZoneGroups></ZoneGroupState>"
    }

    /// A clock for the pretend speaker, so the track position moves on with every poll.
    private final class Ticker: @unchecked Sendable {
        private let lock = NSLock()
        private var seconds = 60
        func next() -> String { lock.withLock { seconds += 2; return String(format: "0:%02d:%02d", seconds / 60, seconds % 60) } }
    }

    private func answerLikeAPlayingKitchen(denJoined: Bool = true) {
        let ticker = Ticker()
        let xml = topology(denJoined: denJoined)
        PretendSonos.answer { request in
            switch request.action {
            case "GetZoneGroupState": return .ok([("ZoneGroupState", xml)])
            case "GetTransportInfo": return .ok([("CurrentTransportState", "PLAYING")])
            case "GetPositionInfo":
                return .ok([("Track", "3"), ("TrackURI", "x-sonos-http:ytm%3atrack1.mp4?sid=284&flags=8&sn=32"),
                            ("RelTime", ticker.next()), ("TrackDuration", "0:04:00"), ("TrackMetaData", "")])
            case "GetMediaInfo": return .ok([("NrTracks", "25"), ("CurrentURI", "x-rincon-queue:RINCON_KITCHEN01400#0"),
                                              ("CurrentURIMetaData", "")])
            case "GetTransportSettings": return .ok([("PlayMode", "NORMAL")])
            case "GetGroupVolume": return .ok([("CurrentVolume", "22")])
            case "GetGroupMute", "GetMute": return .ok([("CurrentMute", "0")])
            case "GetVolume": return .ok([("CurrentVolume", "22")])
            case "GetRemainingSleepTimerDuration": return .ok([("RemainingSleepTimerDuration", ""), ("CurrentSleepTimerGeneration", "0")])
            default: return .ok([])
            }
        }
    }

    /// Counts redraws: every objectWillChange makes every screen watching the model draw again.
    @MainActor
    private func redraws(of model: AppModel, during work: () async -> Void) async -> Int {
        var count = 0
        let watching = model.objectWillChange.sink { _ in count += 1 }
        await work()
        watching.cancel()
        return count
    }

    @MainActor
    private func modelInTheKitchen() async -> AppModel {
        let model = AppModel()
        model.groups = [kitchenAndDen]
        model.selectedRoomName = kitchen.name
        try? await Task.sleep(for: .milliseconds(300))   // let anything started at launch settle first
        return model
    }

    @MainActor
    func testTheSameSpeakerGroupsDoNotRedraw() async {
        answerLikeAPlayingKitchen()
        let model = await modelInTheKitchen()
        let count = await redraws(of: model) {
            await model.refreshGroups()
            await model.refreshGroups()
        }
        XCTAssertEqual(count, 0, "the speakers reported the same groups, so nothing on screen changed")
        XCTAssertGreaterThan(PretendSonos.requests("GetZoneGroupState").count, 0, "the groups really were asked for")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testANewGroupingDoesRedraw() async {
        answerLikeAPlayingKitchen(denJoined: false)
        let model = await modelInTheKitchen()
        let count = await redraws(of: model) { await model.refreshGroups() }
        XCTAssertGreaterThan(count, 0, "Den left the Kitchen, so the screen must change")
        XCTAssertEqual(model.groups.count, 2)
        model.nowPlaying = NowPlaying()
    }

    /// The app asks the speaker what's playing every 2 seconds while open. While the same
    /// track plays on, those polls must not redraw anything.
    @MainActor
    func testPollsWhileTheSameTrackPlaysOnDoNotRedraw() async {
        answerLikeAPlayingKitchen()
        let model = await modelInTheKitchen()
        await model.refreshNowPlaying()     // the first look: this one may change the screen
        await model.refreshSleepTimer()
        XCTAssertTrue(model.nowPlaying.isPlaying)
        let count = await redraws(of: model) {
            for _ in 0..<5 {
                await model.refreshNowPlaying()
                await model.refreshSleepTimer()
            }
        }
        XCTAssertEqual(count, 0, "five polls of the same track, only further along: nothing on screen changed")
        model.nowPlaying = NowPlaying()
    }
}

/// The figures the home screen and Settings work out on every redraw, timed on a big library.
/// The limits are loose (several times what a Mac simulator needs) so they only fail when
/// something has become many times slower, as the genre guessing did before 2.71.
final class SpeedTests: SandboxedTestCase {
    private func bigLibrary(_ count: Int) throws -> LibraryStore {
        let moods = ["Morning", "Late Night", "Sunday", "Rainy Day", "Deep", "Classic", "Fresh", "Chill", "Golden", "Summer"]
        let styles = ["Jazz", "Rock", "Hip Hop", "Folk", "Soul", "Lo-Fi Beats", "Country", "Classical", "Indie", "Reggae",
                      "Ambient", "News", "Talk", "Blues", "Latin", "House", "Metal", "Piano", "Christmas", "Mix"]
        let day: TimeInterval = 86_400
        var listens: [Listen] = []
        for n in 0..<count {
            let title = "\(moods[n % moods.count]) \(styles[(n / moods.count) % styles.count]) \(n)"
            let plays = (0..<(n % 7)).map { Date().addingTimeInterval(-Double($0 * 3 + n % 5) * day) }
            if n % 2 == 0 {
                listens.append(Fixture.station("s\(10_000 + n)", title, favorite: n % 3 != 0))
            } else {
                listens.append(Fixture.playlist("pl\(n)", title, favorite: n % 3 != 0, plays: plays, lastStarted: plays.first))
            }
        }
        try JSONEncoder().encode(listens).write(to: SandboxedState.libraryURL, options: .atomic)
        let store = LibraryStore()
        XCTAssertEqual(store.listens.count, count)
        return store
    }

    /// Everything one redraw of the home screen and Settings asks the library for.
    private func oneRedraw(_ store: LibraryStore) {
        let visible = store.enabledOnly()
        _ = visible.allGenres()
        _ = visible.channelsByGenre
        _ = visible.channelsBySource
        _ = visible.allSources()
        _ = store.hiddenCounts
        _ = visible.favoritesByGenre
        _ = visible.genres
        _ = visible.recent
        _ = visible.suggested()
        _ = visible.playsByGenre
        _ = visible.filtered(by: Genre.jazz).favoritesByGenre
    }

    private func seconds(_ work: () -> Void) -> TimeInterval {
        let start = Date()
        work()
        return Date().timeIntervalSince(start)
    }

    func testRedrawingWithFiveHundredChannelsIsQuick() throws {
        let store = try bigLibrary(500)
        oneRedraw(store)   // the first pass may work out and remember genres
        let tenRedraws = seconds { for _ in 0..<10 { oneRedraw(store) } }
        XCTAssertLessThan(tenRedraws, 1.0, "ten redraws of home and Settings with 500 Channels took \(tenRedraws) s")
    }

    func testTheFirstLookAtFiveHundredChannelsIsQuickToo() throws {
        GenreGuessCache.clear()
        let store = try bigLibrary(500)
        let first = seconds { oneRedraw(store) }
        XCTAssertLessThan(first, 2.0, "the first redraw with 500 Channels took \(first) s")
    }

    /// Every poll works out which Channel is playing, often more than once, so finding it has
    /// to stay quick on a big library: by its own link, by the link the speaker rewrites a
    /// station to, and for a queue that isn't any Channel at all.
    func testFindingThePlayingChannelInABigLibraryIsQuick() throws {
        let store = try bigLibrary(500)
        let station = try XCTUnwrap(store.listens.last { $0.kind == .station })
        let id = try XCTUnwrap(TuneIn.guideID(in: station.uri))
        let rewritten = "x-sonosapi-stream:\(id)?sid=303&flags=8300&sn=4"
        let playlist = try XCTUnwrap(store.listens.last { $0.kind == .playlist })
        let queue = "x-rincon-queue:RINCON_KITCHEN01400#0"
        XCTAssertEqual(store.listen(rewritten)?.id, station.id, "the station is found under the speaker's link")
        XCTAssertEqual(store.listen(playlist.uri)?.id, playlist.id)
        XCTAssertNil(store.listen(queue))
        let time = seconds {
            for _ in 0..<300 {
                _ = store.listen(station.uri)
                _ = store.listen(rewritten)
                _ = store.listen(playlist.uri)
                _ = store.listen(queue)
            }
        }
        XCTAssertLessThan(time, 0.5, "1,200 lookups in a 500-Channel library took \(time) s (about 150 polls' worth)")
    }

    /// Importing a lot of Sonos Favorites at once (a new install, or another person's big list)
    /// should save the library a handful of times, not once per Channel.
    func testImportingFiveHundredFavoritesIsQuick() {
        var store = LibraryStore()
        let favorites = (0..<500).map { Fixture.playlist("imp\($0)", "Imported \($0)") }
        let time = seconds { _ = store.importFavorites(favorites) }
        XCTAssertEqual(store.listens.count, 500)
        XCTAssertEqual(LibraryStore().listens.count, 500, "and it's all saved")
        XCTAssertLessThan(time, 1.0, "importing 500 favorites took \(time) s")
    }

    func testWidgetSuggestionsForABigLibraryAreQuick() throws {
        let store = try bigLibrary(500)
        let time = seconds {
            for _ in 0..<5 { _ = store.widgetSuggestions(source: .all, genre: .jazz, count: 16) }
        }
        XCTAssertLessThan(time, 1.0, "five rounds of widget suggestions took \(time) s")
    }
}
