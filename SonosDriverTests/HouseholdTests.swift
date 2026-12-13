import XCTest
@testable import SonosDriver

/// Separate Sonos systems (2.02): the first system keeps the original files and settings, any
/// other system gets its own, and nothing crosses between them.
final class HouseholdTests: SandboxedTestCase {
    private let home = "Sonos_TestHomeAAAA"
    private let cabin = "Sonos_TestCabinBBBB"
    private var savedIDs: [String: Any] = [:]

    private var cabinKeys: [String] {
        ["groupPresets", "maxVolume", "maxJoinVolume", "startedChannels"].map { "\($0)@\(cabin)" }
    }
    private var cabinStandardKeys: [String] {
        ["disabledSources", "disabledGenres", "removedAudibleBooks", "tuneInProSN", "relookedTuneInNames", "relookedTalkGenres"].map { "\($0)@\(cabin)" }
    }
    private var cabinLibrary: URL { URL.documentsDirectory.appendingPathComponent("library-\(cabin).json") }

    override func setUp() {
        super.setUp()
        for key in [Household.currentKey, Household.primaryKey, Household.knownKey] {
            if let value = Household.defaults.object(forKey: key) { savedIDs[key] = value }
            Household.defaults.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in [Household.currentKey, Household.primaryKey, Household.knownKey] {
            if let value = savedIDs[key] { Household.defaults.set(value, forKey: key) } else { Household.defaults.removeObject(forKey: key) }
        }
        for key in cabinKeys { AppGroup.defaults.removeObject(forKey: key) }
        for key in cabinStandardKeys { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: cabinLibrary)
        super.tearDown()
    }

    func testBeforeAnySystemEverythingUsesTheOriginalNames() {
        XCTAssertEqual(Household.current, "")
        XCTAssertTrue(Household.isPrimary)
        XCTAssertEqual(Household.key("groupPresets"), "groupPresets")
        XCTAssertEqual(Household.fileName("library"), "library.json")
    }

    func testTheFirstSystemTakesOverTheExistingData() {
        XCTAssertFalse(Household.adopt(home), "nothing to reload: the data on the phone is this system's")
        XCTAssertEqual(Household.current, home)
        XCTAssertEqual(Household.primary, home)
        XCTAssertTrue(Household.isPrimary)
        XCTAssertEqual(Household.key("maxVolume"), "maxVolume")
        XCTAssertEqual(Household.fileName("library"), "library.json")
        XCTAssertFalse(Household.adopt(home), "the same system again changes nothing")
        XCTAssertFalse(Household.adopt("  "), "no ID, no change")
        XCTAssertEqual(Household.current, home)
    }

    func testASecondSystemGetsItsOwnNamesAndGoingHomeGetsTheOldOnesBack() {
        Household.adopt(home)
        XCTAssertTrue(Household.adopt(cabin), "a different system: reload")
        XCTAssertFalse(Household.isPrimary)
        XCTAssertEqual(Household.key("maxVolume"), "maxVolume@\(cabin)")
        XCTAssertEqual(Household.fileName("library"), "library-\(cabin).json")
        XCTAssertEqual(GroupPresets.key, "groupPresets@\(cabin)")
        XCTAssertEqual(Household.known, [home, cabin])
        XCTAssertTrue(Household.adopt(home))
        XCTAssertEqual(Household.key("maxVolume"), "maxVolume")
        XCTAssertEqual(Household.known, [home, cabin], "met once, listed once")
    }

    func testPresetsVolumeCapsAndSourceSwitchesStaySeparate() {
        Household.adopt(home)
        GroupPresets.save(name: "Downstairs", rooms: ["Kitchen", "Den"])
        GroupPresets.defaults.set(60, forKey: GroupPresets.maxVolumeKey)
        LibraryStore.disabledSources = ["SoundCloud"]

        Household.adopt(cabin)
        XCTAssertTrue(GroupPresets.all.isEmpty, "the cabin starts with no presets")
        XCTAssertEqual(GroupPresets.maxVolume, GroupPresets.defaultMaxVolume)
        XCTAssertTrue(LibraryStore.disabledSources.isEmpty)
        GroupPresets.save(name: "Porch", rooms: ["Porch"])
        LibraryStore.disabledSources = ["TuneIn"]

        Household.adopt(home)
        XCTAssertEqual(GroupPresets.all.map(\.name), ["Downstairs"])
        XCTAssertEqual(GroupPresets.maxVolume, 60)
        XCTAssertEqual(LibraryStore.disabledSources, ["SoundCloud"])

        Household.adopt(cabin)
        XCTAssertEqual(GroupPresets.all.map(\.name), ["Porch"])
        XCTAssertEqual(LibraryStore.disabledSources, ["TuneIn"])
    }

    func testEachSystemHasItsOwnChannels() {
        Household.adopt(home)
        var homeLibrary = LibraryStore()
        homeLibrary.upsert(Fixture.station("s24861", "KEXP", favorite: true))

        Household.adopt(cabin)
        var cabinLibrary = LibraryStore()
        XCTAssertTrue(cabinLibrary.listens.isEmpty, "the cabin starts empty")
        cabinLibrary.upsert(Fixture.station("s11111", "Cabin Radio", favorite: true))

        Household.adopt(home)
        XCTAssertEqual(LibraryStore().listens.map(\.title), ["KEXP"])
        Household.adopt(cabin)
        XCTAssertEqual(LibraryStore().listens.map(\.title), ["Cabin Radio"])
    }

    func testLogFilesAlwaysCarryTheSystemsID() {
        XCTAssertEqual(Household.idFileName("playlog"), "playlog.json", "no system met yet")
        Household.adopt(home)
        XCTAssertEqual(Household.idFileName("playlog"), "playlog-\(home).json", "the first system too")
        Household.adopt(cabin)
        XCTAssertEqual(Household.idFileName("weatherlog"), "weatherlog-\(cabin).json")
    }

    func testOldLogFileBecomesTheFirstSystemsAndNoOneElses() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("household-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("playlog.json")
        try Data("[]".utf8).write(to: old)

        XCTAssertEqual(Household.idFile("playlog", in: folder), old, "before a system is known, the old file is used as is")
        Household.adopt(home)
        Household.adopt(cabin)
        let cabinFile = Household.idFile("playlog", in: folder)
        XCTAssertEqual(cabinFile.lastPathComponent, "playlog-\(cabin).json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "another system doesn't take the old lines")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cabinFile.path))

        Household.adopt(home)
        let homeFile = Household.idFile("playlog", in: folder)
        XCTAssertEqual(homeFile.lastPathComponent, "playlog-\(home).json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: homeFile.path), "renamed to the first system's file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testABackupNamesItsSystemAndIsNotRestoredOnAnother() throws {
        Household.adopt(home)
        let backup = Backup.current(LibraryStore())
        XCTAssertEqual(backup.household, home)
        XCTAssertTrue(backup.fileName.hasSuffix(" \(home)"), backup.fileName)
        XCTAssertFalse(backup.isFromAnotherSystem)
        let again = try Backup.decode(backup.encoded())
        XCTAssertEqual(again.household, home)
        Household.adopt(cabin)
        XCTAssertTrue(again.isFromAnotherSystem)
        var old = again
        old.household = nil
        XCTAssertFalse(old.isFromAnotherSystem, "backups from before 2.03 restore anywhere")
    }

    func testUsingAnotherSystemIsTemporary() {
        Household.adopt(home)
        Household.adopt(cabin)
        Household.adopt(home)
        let key = Household.using(cabin) { Household.key("maxVolume") }
        XCTAssertEqual(key, "maxVolume@\(cabin)")
        XCTAssertEqual(Household.current, home, "back where it was")
    }

    func testClearingHistoryReachesAnotherSystemsLibrary() {
        Household.adopt(home)
        Household.adopt(cabin)
        var cabinLibrary = LibraryStore()
        let station = Fixture.station("s11111", "Cabin Radio", favorite: true)
        cabinLibrary.upsert(station)
        cabinLibrary.recordPlay(station)
        XCTAssertFalse(LibraryStore().listens[0].plays.isEmpty)

        Household.adopt(home)
        Household.using(cabin) {
            var other = LibraryStore()
            other.clearPlayHistory()
        }
        Household.adopt(cabin)
        let after = LibraryStore().listens
        XCTAssertEqual(after.map(\.title), ["Cabin Radio"], "the favorite is kept")
        XCTAssertTrue(after[0].plays.isEmpty, "its history is gone")
    }

    func testAllLogFilesAreFoundForClearing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("household-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["playlog.json", "playlog-\(home).json", "playlog-\(cabin).json", "weatherlog-\(home).json", "library.json", "playlogs.txt"] {
            try Data("[]".utf8).write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(Household.allFiles("playlog", in: folder).map(\.lastPathComponent),
                       ["playlog-\(cabin).json", "playlog-\(home).json", "playlog.json"])
        XCTAssertEqual(Household.allFiles("weatherlog", in: folder).map(\.lastPathComponent), ["weatherlog-\(home).json"])
    }

    func testFileNamesAreSafe() {
        XCTAssertEqual(Household.safe("Sonos_abc.DEF-123"), "Sonos_abc.DEF-123")
        XCTAssertEqual(Household.safe("a/b c:d"), "a_b_c_d")
    }

    func testHouseholdIDFromASpeakersStatusPage() {
        let page = "<ZPSupportInfo><ZPInfo><ZoneName>Office</ZoneName><HouseholdControlID>Sonos_abcDEF123.xyz-45</HouseholdControlID></ZPInfo></ZPSupportInfo>"
        XCTAssertEqual(SonosController.householdID(inStatusPage: page), "Sonos_abcDEF123.xyz-45")
        XCTAssertNil(SonosController.householdID(inStatusPage: "<ZPInfo></ZPInfo>"))
        XCTAssertNil(SonosController.householdID(inStatusPage: "<HouseholdControlID> </HouseholdControlID>"))
    }
}
