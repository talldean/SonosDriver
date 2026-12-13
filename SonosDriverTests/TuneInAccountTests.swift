import XCTest
@testable import SonosDriver

/// A Sonos system is only played through a TuneIn account it has shown it has (2.76).
final class TuneInAccountTests: SandboxedTestCase {
    private let decided = "tuneInProDecided"
    private var decidedBefore: Any?

    override func setUp() {
        super.setUp()
        decidedBefore = UserDefaults.standard.object(forKey: decided)
        UserDefaults.standard.removeObject(forKey: decided)
    }

    override func tearDown() {
        UserDefaults.standard.set(decidedBefore, forKey: decided)
        super.tearDown()
    }

    func testANewInstallAssumesNoAccount() {
        XCTAssertNil(TuneIn.proAccountSerial)
        XCTAssertNil(TuneIn.proVersion(of: Fixture.station("s24861", "KEXP")))
        TuneIn.keepEarlierProAccount(hadLibrary: false)
        XCTAssertNil(TuneIn.proAccountSerial, "nothing to keep on a new install")
    }

    func testAnInstallFromBeforeKeepsItsAccountOnce() {
        TuneIn.keepEarlierProAccount(hadLibrary: true)
        XCTAssertEqual(TuneIn.proAccountSerial, "26")
        TuneIn.proAccountSerial = nil
        TuneIn.keepEarlierProAccount(hadLibrary: true)
        XCTAssertNil(TuneIn.proAccountSerial, "decided once, not on every launch")
    }

    func testAnAccountAlreadyLearnedIsLeftAlone() {
        TuneIn.proAccountSerial = "7"
        TuneIn.keepEarlierProAccount(hadLibrary: true)
        XCTAssertEqual(TuneIn.proAccountSerial, "7")
    }

    func testImportingATuneInAccountFavoriteLearnsTheAccount() {
        let favorite = Listen(title: "KEXP", uri: "x-sonosapi-stream:s32500?sid=333&flags=8224&sn=41",
                              metadata: "", artURL: nil)
        _ = TuneIn.normalized(favorite)
        XCTAssertEqual(TuneIn.proAccountSerial, "41")
        XCTAssertEqual(TuneIn.proVersion(of: Fixture.station("s32500", "KEXP"))?.uri,
                       "x-sonosapi-stream:s32500?sid=333&flags=8224&sn=41")
    }
}
