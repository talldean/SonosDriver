import XCTest
@testable import SonosDriver

/// Reset App (2.37): the two pieces that do the erasing. The reset itself closes the app, so it
/// can't run inside a test.
final class AppResetTests: XCTestCase {
    func testEmptyRemovesFilesAndFoldersButKeepsTheFolder() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("AppResetTests-\(UUID().uuidString)")
        try manager.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("library.json"))
        try Data("b".utf8).write(to: folder.appendingPathComponent("inner/playlog.json"))
        defer { try? manager.removeItem(at: folder) }

        XCTAssertEqual(AppReset.empty(folder), 2)
        XCTAssertTrue(manager.fileExists(atPath: folder.path))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), [])
    }

    func testEmptyOnAMissingFolderDoesNothing() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("AppResetTests-missing-\(UUID().uuidString)")
        XCTAssertEqual(AppReset.empty(missing), 0)
    }

    func testClearRemovesEverySavedValue() {
        let suite = "AppResetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set(40, forKey: "maxVolume")
        defaults.set(["Kitchen"], forKey: "groupPresets")
        defaults.set(true, forKey: "lockScreenWake.on")

        AppReset.clear(defaults, domain: suite)

        XCTAssertNil(defaults.object(forKey: "maxVolume"))
        XCTAssertNil(defaults.object(forKey: "groupPresets"))
        XCTAssertFalse(defaults.bool(forKey: "lockScreenWake.on"))
    }
}
