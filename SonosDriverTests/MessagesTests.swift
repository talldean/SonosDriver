import XCTest
@testable import SonosDriver

/// Messages.txt: every message the app asks for is in the file, and the file reads as expected.
final class MessagesTests: XCTestCase {
    func testEveryMessageIsInTheFile() {
        XCTAssertFalse(Messages.all.isEmpty, "Messages.txt isn't in the app bundle")
        for key in Messages.Key.allCases {
            let text = Messages.all[key.rawValue]
            XCTAssertNotNil(text, "Messages.txt is missing [\(key.rawValue)]")
            XCTAssertFalse(text?.isEmpty ?? true, "[\(key.rawValue)] is empty")
        }
    }

    func testNoUnknownNamesInTheFile() {
        let known = Set(Messages.Key.allCases.map(\.rawValue))
        for name in Messages.all.keys {
            XCTAssertTrue(known.contains(name), "[\(name)] in Messages.txt isn't used by the app (typo?)")
        }
    }

    func testPlaceholdersAreFilledIn() {
        let text = Messages.text(.noteRegrouped, room: "Upstairs", group: "Living Room + 2")
        XCTAssertTrue(text.contains("Upstairs") && text.contains("Living Room + 2"))
        XCTAssertFalse(text.contains("{"))
    }

    func testSyncStatusPlaceholdersAreFilledIn() {
        let synced = Messages.text(.syncLastSynced, time: "9:14 AM", device: "Dean's iPad")
        XCTAssertTrue(synced.contains("9:14 AM") && synced.contains("Dean's iPad"))
        XCTAssertFalse(synced.contains("{"))
        let failed = Messages.text(.syncFailed, error: "The disk is full.")
        XCTAssertTrue(failed.contains("The disk is full."))
        XCTAssertFalse(failed.contains("{"))
    }

    func testReadingTheFileFormat() {
        let parsed = Messages.parse("""
        # a note
        [one]
        First line.

        Second paragraph.

        # another note
        [two]
        Just {room}.
        """)
        XCTAssertEqual(parsed["one"], "First line.\n\nSecond paragraph.")
        XCTAssertEqual(parsed["two"], "Just {room}.")
        XCTAssertEqual(parsed.count, 2)
    }
}
