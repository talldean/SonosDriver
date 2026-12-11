import Foundation
import Network

/// Finds Sonos speakers with Bonjour (_sonos._tcp). Bonjour does not need Apple's
/// multicast entitlement, unlike raw SSDP. We only need one speaker's IP:
/// ZoneGroupTopology on that speaker describes the whole household.
enum SonosDiscovery {
    static func discover(timeout: TimeInterval = 4) async -> [String] {
        await withCheckedContinuation { continuation in
            BrowseSession(timeout: timeout) { continuation.resume(returning: $0) }.start()
        }
    }
}

/// All state lives on one serial queue, so @unchecked Sendable is safe here.
private final class BrowseSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sonos.discovery")
    private let timeout: TimeInterval
    private let completion: ([String]) -> Void
    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private var hosts = Set<String>()
    private var finished = false

    init(timeout: TimeInterval, completion: @escaping ([String]) -> Void) {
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
            if case .failed = state { finish() }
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
        completion(Array(hosts))
    }
}
