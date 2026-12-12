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

    func testPresetsAndCapsAreReadFromTheSharedStore() {
        XCTAssertTrue(GroupPresets.defaults === AppGroup.defaults)
    }

    func testTestsNeverSeeTheRealSharedStore() {
        XCTAssertFalse(AppGroup.defaults === UserDefaults(suiteName: AppGroup.id))
        XCTAssertEqual(GroupPresets.maxVolume, GroupPresets.defaultMaxVolume, "no real Max volume leaks in")
    }
}
