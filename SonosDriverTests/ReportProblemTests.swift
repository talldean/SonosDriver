#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Report a Problem (build 471): the address comes from a build setting, not the repo. A build
/// without that setting opens the email with an empty To line and doesn't crash.
/// These pass either way: with the setting (Dean's Mac) or without it.
final class ReportProblemTests: XCTestCase {
    func testTheAddressIsEmptyOrAnAddressNeverTheRawSetting() {
        let to = ProblemReport.destination
        XCTAssertFalse(to.contains("$("), "an unfilled build setting is never used as the address")
        XCTAssertFalse(to.contains(" "))
        if !to.isEmpty {
            XCTAssertEqual(to.filter { $0 == "@" }.count, 1, "one address")
            XCTAssertFalse(to.hasPrefix("@") || to.hasSuffix("@"))
        }
    }

    func testTheEmailIsAddressedToTheBuildsAddress() throws {
        let url = try XCTUnwrap(ProblemReport.mailtoURL(details: "Build: 471"))
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "mailto")
        XCTAssertEqual(parts.path, ProblemReport.destination, "the To line is exactly the build's address, or empty")
    }

    func testTheEmailStillOpensWithAnEmptyToLine() throws {
        // Whether or not this build has the setting, a link with no address must still be a
        // working mail link with the subject and body (what a build without it opens).
        let url = try XCTUnwrap(ProblemReport.mailtoURL(details: "Rooms: Kitchen + Den"))
        let text = url.absoluteString
        let to = ProblemReport.destination
        let blank = try XCTUnwrap(URL(string: text.replacingOccurrences(of: "mailto:\(to)?", with: "mailto:?")),
                                  "a link with an empty To line is still a valid URL")
        let parts = try XCTUnwrap(URLComponents(url: blank, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.path, "")
        XCTAssertEqual(Set(parts.queryItems?.map(\.name) ?? []), ["subject", "body"])
    }

    func testTheAddressNeverShowsInTheBody() throws {
        let to = ProblemReport.destination
        try XCTSkipIf(to.isEmpty, "this build has no address")
        let url = try XCTUnwrap(ProblemReport.mailtoURL(details: "Build: 471"))
        let body = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value ?? ""
        XCTAssertFalse(body.contains(to), "the address is only in the To line")
    }
}
#endif
