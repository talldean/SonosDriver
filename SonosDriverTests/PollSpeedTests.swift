import XCTest
@testable import SonosDriver

/// A pretend speaker that answers every request after a delay, on another thread, so requests
/// can overlap (PretendSonos answers on the spot). Used only to time the poll (2.97).
final class SlowSonos: URLProtocol {
    static var delay: TimeInterval = 0.05
    static var unreachableHosts: Set<String> = []
    static var mutedHosts: Set<String> = []
    private static let lock = NSLock()
    private static var recorded: [(host: String, action: String)] = []

    static var requests: [(host: String, action: String)] { lock.withLock { recorded } }

    static func reset() {
        lock.withLock { recorded = [] }
        delay = 0.05
        unreachableHosts = []
        mutedHosts = []
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SlowSonos.self]
        config.timeoutIntervalForRequest = 2
        config.httpMaximumConnectionsPerHost = 20
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 1400 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        let soapAction = request.value(forHTTPHeaderField: "SOAPACTION") ?? ""
        let action = String(soapAction.split(separator: "#").last ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        Self.lock.withLock { Self.recorded.append((host, action)) }
        let values: [(String, String)]
        switch action {
        case "GetTransportInfo": values = [("CurrentTransportState", "PLAYING")]
        case "GetPositionInfo": values = [("Track", "1"), ("TrackURI", "x-sonos-spotify:abc"), ("RelTime", "0:01:00"),
                                          ("TrackDuration", "0:03:00"), ("TrackMetaData", "")]
        case "GetMediaInfo": values = [("NrTracks", "12"), ("CurrentURI", "x-rincon-queue:RINCON_POLLKITCHEN01400#0"), ("CurrentURIMetaData", "")]
        case "GetTransportSettings": values = [("PlayMode", "NORMAL")]
        case "GetGroupVolume": values = [("CurrentVolume", "31")]
        case "GetGroupMute": values = [("CurrentMute", "0")]
        case "GetMute": values = [("CurrentMute", Self.mutedHosts.contains(host) ? "1" : "0")]
        default: values = []
        }
        let unreachable = Self.unreachableHosts.contains(host)
        let url = request.url!
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay) { [self] in
            if unreachable {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let inner = values.map { "<\($0.0)>\($0.1)</\($0.0)>" }.joined()
            let body = "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><u:\(action)Response xmlns:u=\"x\">\(inner)</u:\(action)Response></s:Body></s:Envelope>"
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/xml"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

/// The poll's reads go out together (2.97, code-health finding 5).
final class PollSpeedTests: SandboxedTestCase {
    private var realSession: URLSession?
    // Addresses no other test uses: an AppModel left polling by an earlier test in this process
    // can still be talking to the other tests' pretend speakers, and its requests would land here.
    private let kitchen = SonosPlayer(id: "RINCON_POLLKITCHEN01400", name: "Poll Kitchen", host: "10.9.0.1")
    private let den = SonosPlayer(id: "RINCON_POLLDEN01400", name: "Poll Den", host: "10.9.0.2")
    private let office = SonosPlayer(id: "RINCON_POLLOFFICE01400", name: "Poll Office", host: "10.9.0.3")
    private var threeRooms: SonosGroup { SonosGroup(id: "RINCON_POLLKITCHEN01400:1", coordinator: kitchen, members: [kitchen, den, office]) }

    override func setUp() {
        super.setUp()
        SlowSonos.reset()
        realSession = SOAPClient.session
        SOAPClient.session = SlowSonos.session()
    }

    override func tearDown() {
        if let realSession { SOAPClient.session = realSession }
        SlowSonos.reset()
        super.tearDown()
    }

    func testAPollTakesAboutAsLongAsItsSlowestCallNotTheirSum() async throws {
        SlowSonos.mutedHosts = [kitchen.host, den.host, office.host]
        let begin = Date()
        let np = try await SonosController.nowPlaying(threeRooms)
        let took = Date().timeIntervalSince(begin)
        // One after another this is 9 calls × 50 ms = 450 ms or more. Together, the slowest path
        // is the group volume's two calls in a row, about 100 ms.
        XCTAssertLessThan(took, 0.25, "the poll took \(took) s")
        XCTAssertTrue(np.isPlaying)
        XCTAssertEqual(np.volume, 31)
        XCTAssertTrue(np.isMuted)
    }

    func testThePollAsksTheSameThingsAsBefore() async throws {
        SlowSonos.mutedHosts = [kitchen.host, den.host, office.host]   // every speaker muted: each is asked
        _ = try await SonosController.nowPlaying(threeRooms)
        let ours: Set<String> = [kitchen.host, den.host, office.host]
        let asked = SlowSonos.requests.filter { ours.contains($0.host) }.map { "\($0.host) \($0.action)" }.sorted()
        let expected = [
            "10.9.0.1 GetTransportInfo", "10.9.0.1 GetPositionInfo", "10.9.0.1 GetMediaInfo",
            "10.9.0.1 GetTransportSettings", "10.9.0.1 GetGroupVolume", "10.9.0.1 GetGroupMute",
            "10.9.0.1 GetMute", "10.9.0.2 GetMute", "10.9.0.3 GetMute",
        ].sorted()
        XCTAssertEqual(asked, expected, "everything the speakers were asked: \(SlowSonos.requests.map { "\($0.host) \($0.action)" })")
    }

    func testASpeakerThatDoesNotAnswerItsMuteDoesNotCountAgainstIt() async throws {
        SlowSonos.unreachableHosts = [den.host]
        SlowSonos.mutedHosts = [kitchen.host, office.host]
        var np = try await SonosController.nowPlaying(threeRooms)
        XCTAssertTrue(np.isMuted, "Den didn't answer; the two that did are muted")

        SlowSonos.mutedHosts = [kitchen.host]
        np = try await SonosController.nowPlaying(threeRooms)
        XCTAssertFalse(np.isMuted, "Office is playing out loud")
    }

    func testTheRoomIsUnreachableOnlyWhenItsCoordinatorIs() async {
        SlowSonos.unreachableHosts = [kitchen.host]
        do {
            _ = try await SonosController.nowPlaying(threeRooms)
            XCTFail("the coordinator didn't answer, so the poll should fail")
        } catch {
            XCTAssertTrue(SonosProblems.isUnreachable(error), "\(error)")
        }
    }
}
