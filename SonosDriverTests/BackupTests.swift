import XCTest
@testable import SonosDriver

/// Backup and restore: a backup file brings back channels, history, presets and settings,
/// and restoring never deletes or duplicates anything.
final class BackupTests: SandboxedTestCase {
    private func store(_ listens: [Listen]) -> LibraryStore {
        var store = LibraryStore()
        for listen in listens { store.upsert(listen) }
        return store
    }

    func testABackupSurvivesAReinstall() throws {
        let played = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true, plays: [Fixture.date(2026, 12, 1, 9)])
        var original = LibraryStore()
        original.merge([played, Fixture.station("s24861", "KEXP", favorite: true)])
        GroupPresets.save(name: "Downstairs", rooms: ["Kitchen", "Den"])
        UserDefaults.standard.set(60, forKey: GroupPresets.maxVolumeKey)
        let data = try Backup.current(original).encoded()

        // "Reinstall": empty library, no presets, default settings.
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)
        UserDefaults.standard.removeObject(forKey: GroupPresets.key)
        UserDefaults.standard.removeObject(forKey: GroupPresets.maxVolumeKey)
        var fresh = LibraryStore()
        XCTAssertTrue(fresh.listens.isEmpty)

        let added = try Backup.decode(data).restore(into: &fresh)
        XCTAssertEqual(added, 2)
        let jazz = fresh.listens.first { $0.title == "Jazz Mix" }
        XCTAssertEqual(jazz?.isFavorite, true)
        XCTAssertEqual(jazz?.effectiveGenre, .jazz, "your genre comes back")
        XCTAssertEqual(jazz?.plays.count, 1, "play history comes back")
        XCTAssertEqual(GroupPresets.all.map(\.name), ["Downstairs"])
        XCTAssertEqual(GroupPresets.maxVolume, 60)
        XCTAssertEqual(LibraryStore().listens.count, 2, "and it's saved to disk")
    }

    func testRestoringMergesAndNeverDuplicates() throws {
        var library = store([Fixture.station("s24861", "KEXP")])
        let backup = Backup(listens: [Fixture.station("s24861", "KEXP", favorite: true),
                                      Fixture.playlist("jm", "Jazz Mix", favorite: true)],
                            presets: [], settings: [:], disabledSources: [], disabledGenres: [], removedAudibleBooks: [])
        XCTAssertEqual(backup.restore(into: &library), 1)
        XCTAssertEqual(backup.restore(into: &library), 0, "restoring twice adds nothing")
        XCTAssertEqual(library.listens.count, 2)
        XCTAssertEqual(library.listens.first { $0.title == "KEXP" }?.isFavorite, true, "favorite if either copy is")
    }

    func testPlayHistoryIsJoinedWithoutRepeats() {
        let day = Fixture.date(2026, 12, 1, 9)
        let later = Fixture.date(2026, 12, 2, 9)
        var library = store([Fixture.playlist("jm", "Jazz Mix", plays: [day])])
        library.merge([Fixture.playlist("jm", "Jazz Mix", plays: [day, later])])
        XCTAssertEqual(library.listens.first?.plays, [day, later])
    }

    func testNotABackup() {
        XCTAssertThrowsError(try Backup.decode(Data("{\"hello\": 1}".utf8)))
    }
}
