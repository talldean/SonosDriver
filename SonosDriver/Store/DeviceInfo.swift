import Foundation
import UIKit

/// What the listening log records about the device the app is on (1.97).
enum DeviceInfo {
    /// The name iOS gives apps: "iPhone", unless Apple grants the user-assigned-device-name entitlement.
    @MainActor static var name: String { UIDevice.current.name }

    /// Apple's per-app device ID. Random; stays the same until every app from this developer is deleted.
    @MainActor static var id: String { UIDevice.current.identifierForVendor?.uuidString ?? "" }

    /// "iPhone (iPhone18,1)": the kind of device and Apple's hardware code for the exact model.
    /// iOS has no call for the marketing name ("iPhone 18 Pro"); the code looks it up exactly.
    @MainActor static var model: String {
        let code = hardwareCode
        return code.isEmpty ? UIDevice.current.model : "\(UIDevice.current.model) (\(code))"
    }

    static var hardwareCode: String {
        var info = utsname()
        uname(&info)
        let code = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        // The simulator reports the Mac's chip; it says which device it's pretending to be here.
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? code
    }

    /// The device's IPv4 address on Wi‑Fi (en0), or "" when it isn't on Wi‑Fi.
    static var wifiAddress: String {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return "" }
        defer { freeifaddrs(first) }
        var address = ""
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                address = String(cString: host)
            }
        }
        return address
    }
}
