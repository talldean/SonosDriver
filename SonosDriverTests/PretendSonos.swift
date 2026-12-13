import XCTest
@testable import SonosDriver

/// A pretend Sonos system that lives in memory. Every request the app makes to a speaker
/// (port 1400) lands here instead of on the network: it's recorded, and answered the way the
/// test says. Nothing leaves the device.
final class PretendSonos: URLProtocol {
    /// One request a speaker received.
    struct Request: CustomStringConvertible {
        let host: String
        let path: String
        /// The SOAP action ("Play", "SetGroupVolume"), or "GET" for a plain page.
        let action: String
        /// The action's arguments, in the order they were sent, with XML escapes undone.
        let args: [(String, String)]
        let userAgent: String?

        func arg(_ name: String) -> String? { args.first { $0.0 == name }?.1 }
        var argNames: [String] { args.map(\.0) }
        var description: String { "\(host) \(action) \(args.map { "\($0.0)=\($0.1)" }.joined(separator: " "))" }
    }

    /// How a speaker answers.
    enum Reply {
        /// HTTP 200 with these output values (escaped for you).
        case ok([(String, String)])
        /// HTTP 500 with a UPnP fault carrying this error code ("701", "804").
        case fault(String)
        /// No answer at all, as when a speaker is unplugged.
        case unreachable
        /// A plain page (for GET requests such as /status/zp).
        case page(String)
    }

    private static let lock = NSLock()
    private static var recorded: [Request] = []
    private static var answer: (Request) -> Reply = { _ in .ok([]) }

    /// Everything the speakers were asked, in order.
    static var requests: [Request] { lock.withLock { recorded } }
    /// Only the SOAP actions, in order ("Play", "Pause"), for quick checks.
    static var actions: [String] { requests.map(\.action) }

    static func requests(_ action: String) -> [Request] { requests.filter { $0.action == action } }

    /// Sets how the speakers answer each request.
    static func answer(with reply: @escaping (Request) -> Reply) { lock.withLock { answer = reply } }

    static func reset() {
        lock.withLock {
            recorded = []
            answer = { _ in .ok([]) }
        }
    }

    // MARK: Installing it

    /// A session that sends everything here.
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PretendSonos.self]
        config.timeoutIntervalForRequest = 2
        return URLSession(configuration: config)
    }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 1400 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let body = Self.bodyText(request)
        let soapAction = request.value(forHTTPHeaderField: "SOAPACTION") ?? ""
        let action = soapAction.isEmpty ? "GET" : String(soapAction.split(separator: "#").last ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let received = Request(host: url.host ?? "", path: url.path, action: action,
                               args: Self.arguments(of: action, in: body),
                               userAgent: request.value(forHTTPHeaderField: "User-Agent"))
        let reply: Reply = Self.lock.withLock {
            Self.recorded.append(received)
            return Self.answer(received)
        }
        switch reply {
        case .unreachable:
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case .ok(let values):
            let inner = values.map { "<\($0.0)>\($0.1.xmlEscaped)</\($0.0)>" }.joined()
            send(200, "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><u:\(action)Response xmlns:u=\"x\">\(inner)</u:\(action)Response></s:Body></s:Envelope>")
        case .fault(let code):
            send(500, "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>\(code)</errorCode></UPnPError></detail></s:Fault></s:Body></s:Envelope>")
        case .page(let text):
            send(200, text)
        }
    }

    override func stopLoading() {}

    private func send(_ status: Int, _ text: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/xml"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: Reading what was sent

    private static func bodyText(_ request: URLRequest) -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The children of <u:Action …>…</u:Action>, in order. Values are escaped text, so they hold no "<".
    static func arguments(of action: String, in body: String) -> [(String, String)] {
        guard let open = body.range(of: "<u:\(action) "), let start = body[open.upperBound...].range(of: ">"),
              let end = body.range(of: "</u:\(action)>", range: start.upperBound..<body.endIndex) else { return [] }
        var rest = Substring(body[start.upperBound..<end.lowerBound])
        var args: [(String, String)] = []
        while rest.first == "<", let close = rest.firstIndex(of: ">") {
            let name = String(rest[rest.index(after: rest.startIndex)..<close])
            let after = rest[rest.index(after: close)...]
            guard let endTag = after.range(of: "</\(name)>") else { break }
            args.append((name, unescaped(String(after[..<endTag.lowerBound]))))
            rest = after[endTag.upperBound...]
        }
        return args
    }

    static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// Base class for tests that talk to the pretend Sonos system. Puts the real session back after.
class PretendSonosTestCase: SandboxedTestCase {
    private var realSession: URLSession?

    override func setUp() {
        super.setUp()
        PretendSonos.reset()
        realSession = SOAPClient.session
        SOAPClient.session = PretendSonos.session()
        URLProtocol.registerClass(PretendSonos.self)   // householdID's /status/zp fallback uses URLSession.shared
        SonosController.tuneInProRefused = false
    }

    override func tearDown() {
        URLProtocol.unregisterClass(PretendSonos.self)
        if let realSession { SOAPClient.session = realSession }
        PretendSonos.reset()
        SonosController.tuneInProRefused = false
        super.tearDown()
    }

    // MARK: A small household

    let kitchen = SonosPlayer(id: "RINCON_KITCHEN01400", name: "Kitchen", host: "10.0.0.11")
    let den = SonosPlayer(id: "RINCON_DEN01400", name: "Den", host: "10.0.0.12")
    let office = SonosPlayer(id: "RINCON_OFFICE01400", name: "Office", host: "10.0.0.13")

    /// Kitchen leading Den.
    var kitchenAndDen: SonosGroup { SonosGroup(id: "RINCON_KITCHEN01400:1", coordinator: kitchen, members: [kitchen, den]) }
    var officeAlone: SonosGroup { SonosGroup(id: "RINCON_OFFICE01400:2", coordinator: office, members: [office]) }
}
