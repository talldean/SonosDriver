import XCTest
@testable import SonosDriver

/// Reading the speaker's error code out of a failed reply (TODO: "reading speaker error codes
/// (802, 714, ...) from failed replies"). A Sonos speaker answers a refused command with
/// HTTP 500 and a SOAP fault like the one in `fault(_:)`; the code inside decides what the
/// app says and which fallback it tries next.
final class SpeakerErrorCodeTests: XCTestCase {
    /// A fault the way a speaker sends it: one line, the UPnPError in its own namespace.
    private func fault(_ code: String, description: String? = nil) -> String {
        let text = description.map { "<errorDescription>\($0)</errorDescription>" } ?? ""
        return #"<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" "#
            + #"s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><s:Fault>"#
            + "<faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>"
            + #"<UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>"# + code + "</errorCode>" + text
            + "</UPnPError></detail></s:Fault></s:Body></s:Envelope>"
    }

    private func refused(_ code: String, description: String? = nil) -> SonosError {
        .badResponse(500, fault(code, description: description))
    }

    func testTheCodeIsReadFromASpeakersFault() {
        // The ones the app has met: 402 sign-in, 701 can't do that now, 714 bad link,
        // 800 service refused, 802 can't play this kind of thing, 803 and 804 from queues.
        for code in ["402", "701", "714", "800", "802", "803", "804"] {
            XCTAssertEqual(refused(code).upnpCode, code)
        }
    }

    func testTheFaultsOwnWordsDoNotHideTheCode() {
        let error = refused("714", description: "Illegal MIME-Type")
        XCTAssertEqual(error.upnpCode, "714")
        XCTAssertEqual(error.errorDescription, "Sonos returned error 714 (HTTP 500).")
    }

    func testAPrefixedCodeElementIsReadToo() {
        let body = #"<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" xmlns:e="urn:schemas-upnp-org:control-1-0">"#
            + "<s:Body><s:Fault><detail><e:UPnPError><e:errorCode>802</e:errorCode></e:UPnPError></detail></s:Fault></s:Body></s:Envelope>"
        XCTAssertEqual(SonosError.badResponse(500, body).upnpCode, "802")
    }

    func testAFailureWithNoFaultHasNoCode() {
        let empty = SonosError.badResponse(500, "")
        XCTAssertNil(empty.upnpCode)
        XCTAssertEqual(empty.errorDescription, "Sonos returned HTTP 500.")
        XCTAssertNil(SonosError.badResponse(404, "<html><body><h1>404 Not Found</h1></body></html>").upnpCode, "a web page, not a fault")
        XCTAssertNil(SonosError.badResponse(500, "Error 714").upnpCode, "plain words, not a fault")
    }

    func testOtherFailuresHaveNoCode() {
        XCTAssertNil(SonosError.noSpeakers.upnpCode)
        XCTAssertNil(SonosError.nothingPlayed.upnpCode)
    }

    func testEachKnownCodeGetsItsOwnWords() {
        let other = Messages.text(.errorOther)
        XCTAssertEqual(SonosProblems.plainEnglish(refused("701")), Messages.text(.error701))
        XCTAssertEqual(SonosProblems.plainEnglish(refused("714")), Messages.text(.error714))
        XCTAssertEqual(SonosProblems.plainEnglish(refused("800")), Messages.text(.error800))
        XCTAssertEqual(SonosProblems.plainEnglish(refused("802")), Messages.text(.error802))
        XCTAssertEqual(SonosProblems.plainEnglish(refused("402")), Messages.text(.errorSignIn), "402 means sign in again")
        XCTAssertEqual(SonosProblems.plainEnglish(refused("803")), other, "a code with no words of its own")
        XCTAssertEqual(SonosProblems.plainEnglish(SonosError.badResponse(500, "")), other, "no code at all")
    }

    func testDiagnosticsKeepsTheRawCode() {
        XCTAssertEqual(SonosProblems.detail(refused("802")), "UPnP 802: Sonos returned error 802 (HTTP 500).")
        XCTAssertEqual(SonosProblems.detail(SonosError.badResponse(500, "")), "Sonos returned HTTP 500.")
    }
}
