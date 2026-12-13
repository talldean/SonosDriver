import XCTest
@testable import SonosDriver

/// Moving presets and volume caps into the store the widget shares (1.31).
final class AppGroupTests: XCTestCase {
    private var old: UserDefaults!
    private var group: UserDefaults!

    override func setUp() {
        super.setUp()
        old = UserDefaults(suiteName: "AppGroupTests.old")
        group = UserDefaults(suiteName: "AppGroupTests.group")
        for key in AppGroup.sharedKeys { old.removeObject(forKey: key); group.removeObject(forKey: key) }
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: "AppGroupTests.old")
        UserDefaults().removePersistentDomain(forName: "AppGroupTests.group")
        super.tearDown()
    }

    func testOldSettingsMoveAcross() {
        old.set(30, forKey: "maxVolume")
        old.set(Data([1, 2, 3]), forKey: "groupPresets")
        AppGroup.migrate(from: old, to: group)
        XCTAssertEqual(group.integer(forKey: "maxVolume"), 30)
        XCTAssertEqual(group.data(forKey: "groupPresets"), Data([1, 2, 3]))
        XCTAssertNil(group.object(forKey: "maxJoinVolume"), "nothing to move, nothing made up")
    }

    func testNeverOverwritesWhatTheGroupAlreadyHas() {
        old.set(30, forKey: "maxVolume")
        group.set(70, forKey: "maxVolume")
        AppGroup.migrate(from: old, to: group)
        XCTAssertEqual(group.integer(forKey: "maxVolume"), 70)
    }

    // MARK: The first launch with the App Group entitlement (2.30)

    /// A stand-in for the file iOS kept the app's private copy in.
    private func privateCopy(_ values: [String: Any]) -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AppGroupTests-\(UUID().uuidString).plist")
        XCTAssertTrue(NSDictionary(dictionary: values).write(to: file, atomically: true))
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    private func clearAdoptedKeys() {
        for key in ["household.current", "groupPresets@Sonos_B", "widgetSuggestions", AppGroup.adoptedKey] { group.removeObject(forKey: key) }
    }

    func testPrivateCopyIsCarriedIntoTheEmptySharedStore() {
        clearAdoptedKeys()
        let file = privateCopy(["groupPresets": Data([1, 2, 3]), "maxVolume": 40, "maxJoinVolume": 25,
                                "startedChannels": ["Office": "KEXP"], "household.current": "Sonos_A",
                                "groupPresets@Sonos_B": Data([9])])
        AppGroup.adoptPrivateCopy(into: group, from: file)
        XCTAssertEqual(group.data(forKey: "groupPresets"), Data([1, 2, 3]))
        XCTAssertEqual(group.integer(forKey: "maxVolume"), 40)
        XCTAssertEqual(group.integer(forKey: "maxJoinVolume"), 25)
        XCTAssertEqual(group.dictionary(forKey: "startedChannels") as? [String: String], ["Office": "KEXP"])
        XCTAssertEqual(group.string(forKey: "household.current"), "Sonos_A")
        XCTAssertEqual(group.data(forKey: "groupPresets@Sonos_B"), Data([9]), "a second system's settings come too")
        XCTAssertTrue(group.bool(forKey: AppGroup.adoptedKey))
        clearAdoptedKeys()
    }

    func testPrivateCopyNeverOverwritesAndIsCarriedOnlyOnce() {
        clearAdoptedKeys()
        group.set(70, forKey: "maxVolume")
        let file = privateCopy(["maxVolume": 40, "maxJoinVolume": 25])
        AppGroup.adoptPrivateCopy(into: group, from: file)
        XCTAssertEqual(group.integer(forKey: "maxVolume"), 70, "what the shared store already has stays")
        XCTAssertEqual(group.integer(forKey: "maxJoinVolume"), 25)
        // Later the cap is cleared in the app; the next launch must not bring the old one back.
        group.removeObject(forKey: "maxJoinVolume")
        AppGroup.adoptPrivateCopy(into: group, from: file)
        XCTAssertNil(group.object(forKey: "maxJoinVolume"))
        clearAdoptedKeys()
    }

    func testNoPrivateCopyChangesNothing() {
        clearAdoptedKeys()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("AppGroupTests-missing.plist")
        AppGroup.adoptPrivateCopy(into: group, from: missing)
        AppGroup.adoptPrivateCopy(into: group, from: nil)
        XCTAssertNil(group.object(forKey: "maxVolume"))
        XCTAssertFalse(group.bool(forKey: AppGroup.adoptedKey), "the widget has no such file and must not mark it done for the app")
    }

    func testPrivateCopyWinsOverTheOlderStandardValues() {
        clearAdoptedKeys()
        old.set(30, forKey: "maxVolume")   // left behind by builds up to 1.30
        AppGroup.adoptPrivateCopy(into: group, from: privateCopy(["maxVolume": 55]))
        AppGroup.migrate(from: old, to: group)
        XCTAssertEqual(group.integer(forKey: "maxVolume"), 55)
        clearAdoptedKeys()
    }

    func testPresetsAndCapsAreReadFromTheSharedStore() {
        XCTAssertTrue(GroupPresets.defaults === AppGroup.defaults)
    }

    func testTestsNeverSeeTheRealSharedStore() {
        XCTAssertFalse(AppGroup.defaults === UserDefaults(suiteName: AppGroup.id))
        XCTAssertEqual(GroupPresets.maxVolume, GroupPresets.defaultMaxVolume, "no real Max volume leaks in")
    }
}
