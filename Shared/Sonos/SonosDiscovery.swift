import Foundation
import Network

/// Finds Sonos speakers with Bonjour (_sonos._tcp). Bonjour does not need Apple's
/// multicast entitlement, unlike raw SSDP. We only need one speaker's IP:
/// ZoneGroupTopology on that speaker describes the whole household.
enum SonosDiscovery {
    struct Outcome {
        var hosts: [String]
        /// iOS blocked the search because Local Network access is off for this app.
        var localNetworkDenied: Bool
    }

    static func discover(timeout: TimeInterval = 4) async -> [String] {
        await search(timeout: timeout).hosts
    }

    static func search(timeout: TimeInterval = 4) async -> Outcome {
        await withCheckedContinuation { continuation in
            BrowseSession(timeout: timeout) { continuation.resume(returning: $0) }.start()
        }
    }
}

/// All state lives on one serial queue, so @unchecked Sendable is safe here.
private final class BrowseSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sonos.discovery")
    private let timeout: TimeInterval
    private let completion: (SonosDiscovery.Outcome) -> Void
    private var denied = false
    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private var hosts = Set<String>()
    private var finished = false

    init(timeout: TimeInterval, completion: @escaping (SonosDiscovery.Outcome) -> Void) {
        self.timeout = timeout
        self.completion = completion
    }

    func start() {
        let params = NWParameters.tcp
        params.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjour(type: "_sonos._tcp", domain: nil), using: params)
        self.browser = browser
        browser.browseResultsChangedHandler = { [self] results, _ in
            for result in results { resolve(result.endpoint) }
        }
        browser.stateUpdateHandler = { [self] state in
            switch state {
            case .failed:
                finish()
            case .waiting(let error):
                // kDNSServiceErr_PolicyDenied: Local Network access is off in Settings.
                if case .dns(let code) = error, code == -65570 { denied = true; finish() }
            default:
                break
            }
        }
        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { [self] in finish() }
    }

    /// Resolve a Bonjour service to an IPv4 address by opening a short TCP connection.
    private func resolve(_ endpoint: NWEndpoint) {
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [self, weak conn] state in
            guard case .ready = state, let conn else { return }
            if case .hostPort(let host, _) = conn.currentPath?.remoteEndpoint {
                var text = "\(host)"
                if let pct = text.firstIndex(of: "%") { text = String(text[..<pct]) }
                if !text.contains(":") {
                    hosts.insert(text)
                    // One speaker is enough; give others a moment, then stop.
                    queue.asyncAfter(deadline: .now() + 0.5) { [self] in finish() }
                }
            }
            conn.cancel()
        }
        connections.append(conn)
        conn.start(queue: queue)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser?.browseResultsChangedHandler = nil
        browser?.stateUpdateHandler = nil
        browser?.cancel()
        connections.forEach { $0.stateUpdateHandler = nil }
        connections.forEach { $0.cancel() }
        connections.removeAll()
        completion(SonosDiscovery.Outcome(hosts: Array(hosts), localNetworkDenied: denied && hosts.isEmpty))
    }
}
