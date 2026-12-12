import XCTest
@testable import SonosDriver

/// The "Sonos Favorites import notes" in Settings › Diagnostics (TODO: tests for them).
/// They come from two steps: reading the speaker's list (a count line, plus a note for each
/// favorite that can't be used as it is), then adding to the library (a note per favorite
/// saying what happened to it).

// MARK: Reading the speaker's list

final class FavoritesReadNotesTests: XCTestCase {
    private static let open = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" "#
        + #"xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" "#
        + #"xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">"#

    /// One Sonos Favorite the way the speaker lists it. No `uri` means no <res> link at all.
    private func favorite(_ title: String, uri: String? = nil, service: String = "") -> String {
        let res = uri.map { "<res protocolInfo=\"x:*:*:*\">\($0.xmlEscaped)</res>" } ?? ""
        return "<item id=\"FV:2/\(abs(title.hashValue) % 1000)\" parentID=\"FV:2\" restricted=\"false\"><dc:title>\(title)</dc:title>"
            + "<upnp:class>object.itemobject.item.sonos-favorite</upnp:class>"
            + "<r:description>\(service)</r:description>\(res)</item>"
    }

    private func read(_ items: [String], total: String? = nil) -> (listens: [Listen], notes: [String]) {
        var reply = ["Result": Self.open + items.joined() + "</DIDL-Lite>", "NumberReturned": String(items.count)]
        reply["TotalMatches"] = total ?? String(items.count)
        return SonosController.readFavorites(from: reply, host: "192.168.1.20")
    }

    private let kexp = "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"
    private let mix = "x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32"

    func testTheFirstNoteCountsWhatWasRead() {
        let result = read([favorite("KEXP", uri: kexp, service: "TuneIn"), favorite("Mix", uri: mix, service: "YouTube Music")])
        XCTAssertEqual(result.listens.map(\.title), ["KEXP", "Mix"])
        XCTAssertEqual(result.notes, ["Read 2 of 2 Sonos Favorites (2 with a link)"], "usable favorites get no note of their own here")
    }

    func testTheCountShowsWhenTheSpeakerHeldSomeBack() {
        let result = read([favorite("KEXP", uri: kexp, service: "TuneIn")], total: "40")
        XCTAssertEqual(result.notes.first, "Read 1 of 40 Sonos Favorites (1 with a link)")
    }

    func testAReplyWithNothingInItStillGetsACountLine() {
        let result = SonosController.readFavorites(from: [:], host: "192.168.1.20")
        XCTAssertTrue(result.listens.isEmpty)
        XCTAssertEqual(result.notes, ["Read ? of ? Sonos Favorites (0 with a link)"])
    }

    func testAFavoriteWithNoLinkIsLeftOutAndNoted() {
        let result = read([favorite("KEXP", uri: kexp, service: "TuneIn"), favorite("Cafe Music BGM channel", service: "YouTube Music")])
        XCTAssertEqual(result.listens.map(\.title), ["KEXP"])
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertEqual(result.notes.first, "Read 2 of 2 Sonos Favorites (1 with a link)")
        let note = result.notes[1]
        XCTAssertTrue(note.hasPrefix("Cafe Music BGM channel — no link to play"), note)
        XCTAssertTrue(note.contains("uri: none"), note)
        XCTAssertTrue(note.contains("class: object.itemobject.item.sonos-favorite"), "the details needed to work out why: " + note)
        XCTAssertTrue(note.contains("desc: YouTube Music"), note)
    }

    func testALinkOfAnUnknownKindIsNoted() {
        let result = read([favorite("Garage Recording", uri: "http://example.com/garage.mp3")])
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertTrue(result.notes[1].hasPrefix("Garage Recording — unknown kind of link"), result.notes[1])
        XCTAssertTrue(result.notes[1].contains("uri: http://example.com/garage.mp3"), result.notes[1])
    }

    func testAChannelFromAServiceThatShutDownIsNoted() {
        let result = read([favorite("Old Mix", uri: "x-rincon-cpcontainer:0006006cxyz?sid=151&flags=108&sn=3", service: "Google Play Music")])
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertTrue(result.notes[1].hasPrefix("Old Mix — service discontinued"), result.notes[1])
    }
}

// MARK: Adding to the library

final class FavoritesImportNotesTests: SandboxedTestCase {
    private func library(_ listens: [Listen] = []) -> LibraryStore {
        var store = LibraryStore()
        for listen in listens { store.upsert(listen) }
        return store
    }

    func testANewFavoriteIsAddedAndNoted() {
        var store = library()
        let kexp = Fixture.station("s24861", "KEXP")
        let result = store.importFavorites([kexp])
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.notes.count, 1)
        XCTAssertTrue(result.notes[0].hasPrefix("KEXP — added\n"), result.notes[0])
        XCTAssertTrue(result.notes[0].contains("TuneIn, station"), "the service and kind: " + result.notes[0])
        XCTAssertTrue(result.notes[0].hasSuffix("uri: " + kexp.uri), result.notes[0])
        XCTAssertEqual(store.listen(kexp.uri)?.isFavorite, true)
    }

    func testAFavoriteAlreadyHereIsNotAddedAgain() {
        var store = library([Fixture.station("s24861", "KEXP", favorite: true)])
        let result = store.importFavorites([Fixture.station("s24861", "KEXP")])
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.notes.count, 1)
        XCTAssertTrue(result.notes[0].hasPrefix("KEXP — already a favorite: KEXP (TuneIn, "), result.notes[0])
        XCTAssertEqual(store.listens.count, 1)
    }

    func testAChannelOnlyPlayedBeforeBecomesAFavorite() {
        var store = library([Fixture.station("s24861", "KEXP")])
        XCTAssertEqual(store.listens.first?.isFavorite, false)
        let result = store.importFavorites([Fixture.station("s24861", "KEXP")])
        XCTAssertEqual(result.added, 1, "it counts as added")
        XCTAssertTrue(result.notes[0].hasPrefix("KEXP — promoted: was here from playing it, now a favorite"), result.notes[0])
        XCTAssertEqual(store.listens.count, 1)
        XCTAssertEqual(store.listens.first?.isFavorite, true)
    }

    func testTheSameTitleAndSourceUnderAnotherLinkIsNotAddedAgain() {
        var store = library([Fixture.playlist("abc", "Mix", favorite: true)])
        let result = store.importFavorites([Fixture.playlist("xyz", "Mix")])
        XCTAssertEqual(result.added, 0)
        XCTAssertTrue(result.notes[0].hasPrefix("Mix — already a favorite with the same title and source"), result.notes[0])
        XCTAssertEqual(store.listens.count, 1)
    }

    func testAFavoriteSavedTwiceInSonosIsAddedOnceAndNoted() {
        var store = library()
        let first = Fixture.playlist("abc", "Mix")
        let second = Fixture.playlist("xyz", "Mix")   // same title and source, another link
        let result = store.importFavorites([first, second])
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertTrue(result.notes[0].hasPrefix("Mix — skipped: saved twice in Sonos Favorites"), result.notes[0])
        XCTAssertTrue(result.notes[0].hasSuffix("uri: " + second.uri), "the note names the one that was dropped: " + result.notes[0])
        XCTAssertTrue(result.notes[1].hasPrefix("Mix — added"), result.notes[1])
        XCTAssertEqual(store.listens.map(\.uri), [first.uri], "the first one wins")
    }

    func testAnExactCopySavedTwiceIsNotedToo() {
        var store = library()
        let mix = Fixture.playlist("abc", "Mix")
        let result = store.importFavorites([mix, mix])   // same title, same link
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertTrue(result.notes[0].hasPrefix("Mix — skipped: saved twice in Sonos Favorites"), result.notes[0])
        XCTAssertTrue(result.notes[1].hasPrefix("Mix — added"), result.notes[1])
        XCTAssertEqual(store.listens.count, 1)
    }

    func testPlaylistsThatLearnTheirGenreLaterAreCounted() {
        var store = library()
        let result = store.importFavorites([Fixture.playlist("abc", "Mix"), Fixture.station("s24861", "KEXP")])
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(result.awaitingGenre, 1, "the YouTube Music playlist; TuneIn already knows its genres")
    }

    func testUnusableFavoritesAreSkippedWithoutASecondNote() {
        var store = library()
        let unknown = Listen(title: "Garage Recording", uri: "http://example.com/garage.mp3", metadata: "", artURL: nil)
        let gone = Listen(title: "Old Mix", uri: "x-rincon-cpcontainer:0006006cxyz?sid=151&flags=108&sn=3", metadata: "",
                          artURL: nil, serviceHint: "Google Play Music")
        let result = store.importFavorites([unknown, gone])
        XCTAssertEqual(result.added, 0)
        XCTAssertTrue(result.notes.isEmpty, "they were already noted when the list was read")
        XCTAssertTrue(store.listens.isEmpty)
    }
}
