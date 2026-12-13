import XCTest
@testable import SonosDriver

/// The library file is written once per action, and not at all when nothing changed (2.75).
final class LibrarySaveTests: SandboxedTestCase {
    private func writes(_ body: () -> Void) -> Int {
        let before = LibraryStore.writeCount
        body()
        return LibraryStore.writeCount - before
    }

    func testAPlayIsOneWrite() {
        var store = LibraryStore()
        let mix = Fixture.playlist("save1", "Soul Jazz")
        XCTAssertEqual(writes { store.recordPlay(mix) }, 1)
        XCTAssertEqual(LibraryStore().listen(mix.uri)?.plays.count, 1, "and the play is in the file")
    }

    func testStartingAChannelIsOneWrite() {
        var store = LibraryStore()
        let mix = Fixture.playlist("save2", "Morning Folk")
        XCTAssertEqual(writes { store.markStarted(mix) }, 1)
        XCTAssertNotNil(LibraryStore().listen(mix.uri)?.lastStarted)
    }

    func testSettingAGenreIsOneWrite() {
        var store = LibraryStore()
        let mix = Fixture.playlist("save3", "Road Trip")
        XCTAssertEqual(writes { store.setGenre(.rock, for: mix) }, 1)
        XCTAssertEqual(LibraryStore().listen(mix.uri)?.genre, .rock)
    }

    func testImportingFiftyFavoritesIsOneWrite() {
        var store = LibraryStore()
        let favorites = (0..<50).map { Fixture.playlist("fifty\($0)", "Imported \($0)") }
        XCTAssertEqual(writes { _ = store.importFavorites(favorites) }, 1)
        XCTAssertEqual(LibraryStore().listens.count, 50, "and all of them are in the file")
    }

    func testReloadingFavoritesIsOneWrite() {
        var store = LibraryStore()
        store.upsert(Fixture.playlist("old", "Old Favorite", favorite: true))
        let fresh = (0..<20).map { Fixture.playlist("fresh\($0)", "Fresh \($0)") }
        XCTAssertEqual(writes { store.replaceFavorites(with: fresh) }, 1)
        XCTAssertEqual(LibraryStore().listens.filter(\.isFavorite).count, 20)
    }

    func testAChangeThatChangesNothingWritesNothing() {
        var store = LibraryStore()
        let mix = Fixture.playlist("same", "Same Again", favorite: true)
        store.upsert(mix)
        let ledger = SyncLedger.load()
        XCTAssertEqual(writes { store.upsert(mix) }, 0)
        XCTAssertEqual(SyncLedger.load(), ledger, "and nothing is noted as changed")
    }

    func testSeveralStationsLookedUpTogetherAreOneWrite() {
        var store = LibraryStore()
        let stations = (0..<10).map { Fixture.station("s77\(100 + $0)", "Station \($0)", favorite: true) }
        for station in stations { store.upsert(station) }
        let details = stations.map { LibraryStore.StationDetails(uri: $0.uri, genre: .jazz, genreName: "Jazz", logo: nil) }
        XCTAssertEqual(writes { store.setTuneInDetails(details) }, 1)
        XCTAssertEqual(LibraryStore().listens.filter { $0.tuneInGenre == .jazz }.count, 10)
    }

    func testTheChangeRecordStillNotesAddsChangesAndRemovals() throws {
        var store = LibraryStore()
        let mix = Fixture.playlist("ledger", "Ledger Mix", favorite: true)
        let other = Fixture.playlist("ledger2", "Left Alone", favorite: true)
        let start = Date()
        store.upsert(other)
        store.upsert(mix)
        let id = try XCTUnwrap(store.listen(mix.uri)?.id)
        let otherID = try XCTUnwrap(store.listen(other.uri)?.id)
        let added = try XCTUnwrap(SyncLedger.load().modified[id], "an added Channel is dated")
        XCTAssertGreaterThanOrEqual(added, start)
        let otherDate = SyncLedger.load().modified[otherID]
        XCTAssertNotNil(otherDate)

        store.setGenre(.jazz, for: mix)
        let changed = try XCTUnwrap(SyncLedger.load().modified[id])
        XCTAssertGreaterThanOrEqual(changed, added, "a changed Channel is dated again")
        XCTAssertEqual(SyncLedger.load().modified[otherID], otherDate, "a Channel that didn't change keeps its date")

        store.remove(mix)
        let ledger = SyncLedger.load()
        XCTAssertNotNil(ledger.removed[id], "a removed Channel is remembered as removed")
        XCTAssertNil(ledger.modified[id])
        XCTAssertNil(ledger.removed[otherID])
    }

    func testFixUpsAtLaunchAreStillNotedAsChanges() throws {
        // Two copies of one Channel in the file, as older builds could leave: the next launch merges them.
        var store = LibraryStore()
        store.upsert(Fixture.playlist("dupe", "Twice", favorite: true))
        let file = URL.documentsDirectory.appendingPathComponent(Household.fileName("library"))
        let one = try XCTUnwrap(store.listens.first)
        var two = one
        two.uri = one.uri.replacingOccurrences(of: "sn=32", with: "sn=21")   // the same playlist under another account link
        XCTAssertNotEqual(two.id, one.id)
        try JSONEncoder().encode([one, two]).write(to: file)
        var count = 0
        count = writes { XCTAssertEqual(LibraryStore().listens.count, 1, "the copies are merged at launch") }
        XCTAssertEqual(count, 1, "and the merged list is written once")
        XCTAssertNotNil(SyncLedger.load().removed[two.id], "the dropped copy is noted as removed")
    }

    func testAFilteredCopyNeverWrites() {
        var store = LibraryStore()
        store.upsert(Fixture.station("s55501", "Jazz Station", genre: .jazz, favorite: true))
        store.upsert(Fixture.playlist("whole", "Rock Mix", genre: .rock, favorite: true))
        var view = store.filtered(by: Genre.jazz)
        XCTAssertEqual(view.listens.count, 1)
        let stray = Fixture.playlist("stray", "Stray")
        XCTAssertEqual(writes { view.upsert(stray) }, 0)
        let onDisk = LibraryStore()
        XCTAssertEqual(onDisk.listens.count, 2, "the whole library is still in the file")
        XCTAssertNil(onDisk.listen(stray.uri))
    }
}
