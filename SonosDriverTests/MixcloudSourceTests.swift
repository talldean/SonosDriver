#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Mixcloud (build 475): a Channel whose Sonos favorite or link names Mixcloud is a Mixcloud
/// Channel, and Mixcloud shows in the Source row once there is one. Sources list
/// alphabetically by default.
final class MixcloudSourceTests: SandboxedTestCase {
    private var savedSourceOrder: [SourceFilter] = []

    override func setUp() {
        super.setUp()
        savedSourceOrder = LibraryStore.sourceOrder
    }

    override func tearDown() {
        LibraryStore.sourceOrder = savedSourceOrder
        super.tearDown()
    }

    /// A service number no known service uses, so only the name can decide.
    private let unknownSID = "99991"

    private func mixcloudByLink() -> Listen {
        var listen = Listen(title: "Deep House Sundays",
                            uri: "x-rincon-cpcontainer:mixcloud%3a%2fdj%2fdeep-house?sid=\(unknownSID)&flags=8300&sn=7",
                            metadata: "", artURL: nil)
        listen.isFavorite = true
        listen.genre = .electronic
        return listen
    }

    private func mixcloudByFavorite() -> Listen {
        var listen = Listen(title: "Late Night Jazz Mix", uri: "x-rincon-cpcontainer:abc123?sid=\(unknownSID)&flags=8300&sn=7",
                            metadata: "", artURL: nil, serviceHint: "Mixcloud")
        listen.isFavorite = true
        listen.genre = .jazz
        return listen
    }

    // MARK: Recognizing Mixcloud

    func testAFavoriteThatSonosSaysIsMixcloudIsMixcloud() {
        XCTAssertEqual(mixcloudByFavorite().service, "Mixcloud")
    }

    func testALinkThatNamesMixcloudIsMixcloud() {
        XCTAssertEqual(mixcloudByLink().service, "Mixcloud")
    }

    func testDetailsThatNameMixcloudCount() {
        let metadata = "<DIDL-Lite><item><dc:title>Sunday Session</dc:title><r:description>Mixcloud</r:description></item></DIDL-Lite>"
        let listen = Listen(title: "Sunday Session", uri: "x-rincon-cpcontainer:xyz?sid=\(unknownSID)&flags=8300&sn=7",
                            metadata: metadata, artURL: nil)
        XCTAssertEqual(listen.service, "Mixcloud")
    }

    func testATitleThatSaysMixcloudDoesntMakeItMixcloud() {
        // The Channel's title never decides the service.
        let titled = Listen(title: "Best of Mixcloud", uri: "x-rincon-cpcontainer:1006004cmc1?sid=284&flags=76&sn=32",
                            metadata: "<DIDL-Lite><item><dc:title>Best of Mixcloud</dc:title></item></DIDL-Lite>", artURL: nil)
        XCTAssertEqual(titled.service, "YouTube Music")
        let station = TuneIn.station(guideID: "s5555", title: "Mixcloud Radio", subtitle: "", artURL: nil)
        XCTAssertEqual(station.service, "TuneIn")
    }

    func testMixcloudIsASource() {
        XCTAssertEqual(SourceFilter(rawValue: "Mixcloud"), .mixcloud)
    }

    // MARK: The Source row

    private func store(_ listens: [Listen]) -> LibraryStore {
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)
        var store = LibraryStore()
        store.merge(listens)
        return store
    }

    private func sources(_ library: LibraryStore) -> [SourceFilter] {
        HomeSections.build(library: library, sources: [], kinds: [], genres: [], shuffleSeed: nil,
                           now: Fixture.date(2026, 12, 14, 9), disabledSources: [], disabledGenres: []).sources
    }

    func testMixcloudShowsInTheSourceRowOnceThereIsOne() {
        LibraryStore.sourceOrder = SourceFilter.ranked(by: [:])
        let without = store([Fixture.station("s1", "Jazz Radio", favorite: true), Fixture.playlist("p1", "Rock Mix", favorite: true)])
        XCTAssertFalse(sources(without).contains(.mixcloud))
        let with = store([Fixture.station("s1", "Jazz Radio", favorite: true), Fixture.playlist("p1", "Rock Mix", favorite: true),
                          mixcloudByFavorite()])
        XCTAssertTrue(sources(with).contains(.mixcloud))
    }

    func testPickingMixcloudShowsOnlyMixcloudChannels() {
        let library = store([Fixture.station("s1", "Jazz Radio", favorite: true), mixcloudByFavorite(), mixcloudByLink()])
        let shown = HomeSections.build(library: library, sources: [.mixcloud], kinds: [], genres: [], shuffleSeed: nil,
                                       now: Fixture.date(2026, 12, 14, 9), disabledSources: [], disabledGenres: [])
        XCTAssertEqual(Set(shown.favorites.flatMap(\.items).map(\.title)), ["Late Night Jazz Mix", "Deep House Sundays"])
    }

    // MARK: Alphabetical by default

    func testSourcesListAlphabeticallyByDefault() {
        let order = SourceFilter.ranked(by: [:]).map(\.rawValue)
        XCTAssertEqual(order, order.sorted { $0.lowercased() < $1.lowercased() })
        XCTAssertEqual(Array(order.prefix(4)), ["Amazon Music", "Audible", "Mixcloud", "Pandora"])
        XCTAssertFalse(order.contains("All"), "All isn't a source")
    }

    func testTheSourceRowFollowsThatOrder() {
        LibraryStore.sourceOrder = SourceFilter.ranked(by: [:])
        let library = store([Fixture.playlist("p1", "Rock Mix", favorite: true), Fixture.station("s1", "Jazz Radio", favorite: true),
                             mixcloudByFavorite()])
        XCTAssertEqual(sources(library), [.all, .mixcloud, .tuneIn, .youTubeMusic])
    }
}
#endif
