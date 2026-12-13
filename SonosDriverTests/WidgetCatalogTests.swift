import XCTest
@testable import SonosDriver

/// Similar Listens in the wide Extra Large widget (2.46): finding the Channel that's playing,
/// and picking ones like it.
final class WidgetCatalogTests: XCTestCase {
    private func channel(_ id: String, _ title: String, _ service: String, _ genre: String) -> WidgetChannel {
        WidgetChannel(uri: id, title: title, service: service, genre: genre, art: nil)
    }

    private let kexp = "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"
    private var catalog: [WidgetChannel] {
        [channel(kexp, "KEXP", "TuneIn", "Rock"),
         channel("yt:1", "Soul Jazz", "YouTube Music", "Jazz"),
         channel("yt:2", "Classic Rock", "YouTube Music", "Rock"),
         channel("x-sonosapi-stream:s1111?sid=254&flags=8224&sn=0", "WBGO", "TuneIn", "Jazz"),
         channel("yt:3", "Indie Rock", "YouTube Music", "Rock"),
         channel("sc:1", "Late Night Set", "SoundCloud", "Electronic"),
         channel("x-sonosapi-stream:s2222?sid=254&flags=8224&sn=0", "BBC World", "TuneIn", "News & Talk")]
    }

    func testSameGenreComesFirstThenSameServiceThenTheRest() {
        let picks = WidgetCatalog.similar(to: catalog[0], in: catalog, count: 4)
        XCTAssertEqual(picks.map(\.title), ["Classic Rock", "Indie Rock", "WBGO", "BBC World"])
        XCTAssertEqual(WidgetCatalog.similar(to: catalog[5], in: catalog, count: 4).map(\.title),
                       ["KEXP", "Soul Jazz", "Classic Rock", "WBGO"], "nothing alike: the most played")
    }

    func testNeverTheOnePlayingOrOneShownElsewhere() {
        let picks = WidgetCatalog.similar(to: catalog[0], in: catalog, excluding: ["yt:2", "yt:1"], count: 4)
        XCTAssertEqual(picks.map(\.title), ["Indie Rock", "WBGO", "BBC World", "Late Night Set"])
        XCTAssertFalse(picks.contains { $0.uri == kexp })
    }

    func testAStationIsFoundEvenWhenTheSpeakerRewritesItsLink() {
        XCTAssertEqual(WidgetCatalog.playing(in: catalog, sourceURI: kexp, channelName: "", started: nil)?.title, "KEXP")
        let rewritten = "x-sonosapi-stream:s24861?sid=303&flags=8224&sn=4"
        XCTAssertEqual(WidgetCatalog.playing(in: catalog, sourceURI: rewritten, channelName: "", started: nil)?.title, "KEXP")
        XCTAssertNil(WidgetCatalog.playing(in: catalog, sourceURI: "x-sonosapi-stream:s9?sid=254", channelName: "", started: nil))
    }

    func testAPlaylistIsFoundByTheChannelNameUnderItsTrack() {
        let queue = "x-rincon-queue:RINCON_000000000000001400#0"
        XCTAssertEqual(WidgetCatalog.playing(in: catalog, sourceURI: queue, channelName: "Soul Jazz", started: "yt:1")?.uri, "yt:1")
        XCTAssertEqual(WidgetCatalog.playing(in: catalog, sourceURI: queue, channelName: "soul jazz", started: nil)?.uri, "yt:1")
        XCTAssertNil(WidgetCatalog.playing(in: catalog, sourceURI: queue, channelName: "YouTube Music", started: "yt:1"),
                     "the service under the track means the Channel isn't known")
        XCTAssertNil(WidgetCatalog.playing(in: catalog, sourceURI: queue, channelName: "", started: "yt:1"))
    }

    func testTheCatalogIsSavedOnlyWhenItChanges() {
        let suite = "WidgetCatalogTests"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(WidgetCatalog.save(catalog, to: defaults))
        XCTAssertFalse(WidgetCatalog.save(catalog, to: defaults))
        XCTAssertEqual(WidgetCatalog.load(from: defaults), catalog)
    }
}
