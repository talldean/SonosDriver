import Foundation

/// Minimal UPnP/SOAP client for the local Sonos API on port 1400.
enum SonosService {
    case avTransport, renderingControl, groupRenderingControl, contentDirectory, zoneGroupTopology, deviceProperties, alarmClock, musicServices

    var path: String {
        switch self {
        case .avTransport: return "/MediaRenderer/AVTransport/Control"
        case .renderingControl: return "/MediaRenderer/RenderingControl/Control"
        case .groupRenderingControl: return "/MediaRenderer/GroupRenderingControl/Control"
        case .contentDirectory: return "/MediaServer/ContentDirectory/Control"
        case .zoneGroupTopology: return "/ZoneGroupTopology/Control"
        case .deviceProperties: return "/DeviceProperties/Control"
        case .alarmClock: return "/AlarmClock/Control"
        case .musicServices: return "/MusicServices/Control"
        }
    }

    var urn: String {
        switch self {
        case .avTransport: return "urn:schemas-upnp-org:service:AVTransport:1"
        case .renderingControl: return "urn:schemas-upnp-org:service:RenderingControl:1"
        case .groupRenderingControl: return "urn:schemas-upnp-org:service:GroupRenderingControl:1"
        case .contentDirectory: return "urn:schemas-upnp-org:service:ContentDirectory:1"
        case .zoneGroupTopology: return "urn:schemas-upnp-org:service:ZoneGroupTopology:1"
        case .deviceProperties: return "urn:schemas-upnp-org:service:DeviceProperties:1"
        case .alarmClock: return "urn:schemas-upnp-org:service:AlarmClock:1"
        case .musicServices: return "urn:schemas-upnp-org:service:MusicServices:1"
        }
    }
}

enum SonosError: LocalizedError {
    case badResponse(Int, String)
    case noSpeakers
    /// The speaker accepted a link but nothing started playing (seen with YouTube Music artist radio).
    case nothingPlayed

    /// The UPnP error code in the speaker's reply, such as "800" or "714".
    var upnpCode: String? {
        if case .badResponse(_, let body) = self { return XMLValues.parse(body)["errorCode"] }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .badResponse(let code, let body):
            if let upnp = XMLValues.parse(body)["errorCode"] {
                return "Sonos returned error \(upnp) (HTTP \(code))."
            }
            return "Sonos returned HTTP \(code)."
        case .noSpeakers:
            return "No Sonos speakers found on this network."
        case .nothingPlayed:
            return "Sonos accepted it, but nothing started playing."
        }
    }
}

struct SOAPClient {
    let host: String  // e.g. "192.168.1.20"

    /// Every request to a speaker goes through this. The app never changes it. Tests swap in a
    /// session with their own URLProtocol to capture requests in memory, and put it back after.
    static var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    var baseURL: URL { URL(string: "http://\(host):1400")! }

    /// The speakers leave Audible books out of the Sonos Favorites list unless the asker says it
    /// is a Sonos controller of a recent enough version (found by Home Assistant users, issue
    /// 136840; this is the header the SoCo library settled on). Sent only to the speakers on the
    /// home network, and only when reading their lists; nothing in it is about the user.
    static let controllerUserAgent = "Linux UPnP/1.0 Sonos/83.1-61210 (WDCR:Microsoft Windows NT 10.0.22631 64-bit)"

    static func userAgent(for service: SonosService) -> String? {
        if case .contentDirectory = service { return controllerUserAgent }
        return nil
    }

    /// Sends a SOAP action and returns the flat map of leaf element values in the response.
    @discardableResult
    func call(_ service: SonosService, _ action: String, _ args: [(String, String)] = []) async throws -> [String: String] {
        var request = URLRequest(url: baseURL.appendingPathComponent(service.path))
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service.urn)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        if let agent = Self.userAgent(for: service) { request.setValue(agent, forHTTPHeaderField: "User-Agent") }

        let argXML = args.map { "<\($0.0)>\($0.1.xmlEscaped)</\($0.0)>" }.joined()
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">\
        <s:Body><u:\(action) xmlns:u="\(service.urn)">\(argXML)</u:\(action)></s:Body></s:Envelope>
        """
        request.httpBody = body.data(using: .utf8)

        let (data, response) = try await Self.session.data(for: request)
        let text = String(decoding: data, as: UTF8.self)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw SonosError.badResponse(status, text) }
        return XMLValues.parse(text)
    }

    func get(_ path: String) async throws -> String {
        let (data, _) = try await Self.session.data(from: baseURL.appendingPathComponent(path))
        return String(decoding: data, as: UTF8.self)
    }
}

extension String {
    var xmlEscaped: String {
        self.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
