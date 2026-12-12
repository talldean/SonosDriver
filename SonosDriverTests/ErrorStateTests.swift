import XCTest
@testable import SonosDriver

/// Error states (1.45): which failures get the banner, the sign-in alert, or plain English.
final class SonosProblemsTests: XCTestCase {
    private func upnp(_ code: String, _ extra: String = "") -> SonosError {
        .badResponse(500, "<s:Envelope><s:Body><s:Fault><detail><UPnPError><errorCode>\(code)</errorCode>\(extra)</UPnPError></detail></s:Fault></s:Body></s:Envelope>")
    }

    func testNoAnswerIsUnreachable() {
        XCTAssertTrue(SonosProblems.isUnreachable(URLError(.timedOut)))
        XCTAssertTrue(SonosProblems.isUnreachable(URLError(.cannotConnectToHost)))
        XCTAssertFalse(SonosProblems.isUnreachable(upnp("714")), "a speaker that answers with an error is reachable")
    }

    func testExpiredSignIn() {
        XCTAssertTrue(SonosProblems.isSignInProblem(upnp("402")))
        XCTAssertTrue(SonosProblems.isSignInProblem(upnp("800", "<errorDescription>AuthTokenExpired</errorDescription>")))
        XCTAssertFalse(SonosProblems.isSignInProblem(upnp("714")))
        XCTAssertFalse(SonosProblems.isSignInProblem(URLError(.timedOut)))
    }

    func testPlainEnglishNeverShowsARawCode() {
        for error: Error in [upnp("701"), upnp("714"), upnp("800"), upnp("802"), upnp("999"), URLError(.timedOut)] {
            let text = SonosProblems.plainEnglish(error)
            XCTAssertFalse(text.contains("UPnP") || text.contains("HTTP") || text.range(of: #"\d{3}"#, options: .regularExpression) != nil, text)
        }
        XCTAssertTrue(SonosProblems.detail(upnp("714")).hasPrefix("UPnP 714"), "the code goes to Diagnostics")
    }
}

/// Your room regrouped outside the app: the app follows it and says why.
final class RegroupNoteTests: XCTestCase {
    private let upstairs = SonosPlayer(id: "U", name: "Upstairs", host: "1")
    private let living = SonosPlayer(id: "L", name: "Living Room", host: "2")
    private let kitchen = SonosPlayer(id: "K", name: "Kitchen", host: "3")

    private func group(_ leader: SonosPlayer, _ others: SonosPlayer...) -> SonosGroup {
        SonosGroup(id: leader.id, coordinator: leader, members: [leader] + others)
    }

    func testJoiningSomeoneElsesGroup() {
        XCTAssertEqual(AppModel.regroupNote(room: "Upstairs", before: group(upstairs), after: group(living, upstairs, kitchen),
                                            newName: "Living Room + 2"),
                       Messages.text(.noteRegrouped, room: "Upstairs", group: "Living Room + 2"))
    }

    func testOthersJoiningYourGroupSaysNothing() {
        XCTAssertNil(AppModel.regroupNote(room: "Upstairs", before: group(upstairs), after: group(upstairs, kitchen), newName: "Upstairs + 1"))
    }

    func testRoomGone() {
        XCTAssertEqual(AppModel.regroupNote(room: "Upstairs", before: group(upstairs), after: group(living), newName: "Living Room"),
                       Messages.text(.noteRoomGone, room: "Upstairs", group: "Living Room"))
    }

    func testNoChangeSaysNothing() {
        XCTAssertNil(AppModel.regroupNote(room: "Upstairs", before: group(living, upstairs), after: group(living, upstairs), newName: "Living Room + 1"))
    }
}
