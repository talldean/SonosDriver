import XCTest
@testable import SonosDriver

final class AddedServicesTests: SandboxedTestCase {
    func testServiceTypesBecomeServiceIDs() {
        XCTAssertEqual(AddedServices.serviceIDs(fromTypeList: "72711,65031, 77575"), [254, 284, 303])
        XCTAssertEqual(AddedServices.serviceIDs(fromTypeList: ""), [])
        XCTAssertEqual(AddedServices.serviceIDs(fromTypeList: "85255,x"), [333])
    }

    func testTuneInIsUnknownUntilTheSpeakersSay() {
        UserDefaults.standard.removeObject(forKey: Household.key("serviceTypeList"))
        XCTAssertNil(AddedServices.hasTuneIn)
        UserDefaults.standard.set("72711,77575", forKey: Household.key("serviceTypeList"))
        XCTAssertEqual(AddedServices.hasTuneIn, false)
        UserDefaults.standard.set("72711,85255", forKey: Household.key("serviceTypeList"))
        XCTAssertEqual(AddedServices.hasTuneIn, true)
        UserDefaults.standard.removeObject(forKey: Household.key("serviceTypeList"))
    }
}
