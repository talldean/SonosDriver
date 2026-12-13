import Foundation

/// Which music services this Sonos system has, as its speakers report them (2.84). For Dean's
/// rule on TODO 1, "free TuneIn should only work if they have TuneIn in their Sonos already".
///
/// 2.84 only reads and shows the list in Settings › Diagnostics. Nothing is hidden on it yet:
/// first Dean checks that it lists the services he added and leaves out the ones he didn't.
/// The speaker's list is of service types, each a service ID times 256 plus 7.
enum AddedServices {
    /// TuneIn as classic TuneIn (254) or "TuneIn (New)" (333).
    static let tuneInIDs: Set<Int> = [254, 333]

    private static var key: String { Household.key("serviceTypeList") }
    private static var offeredKey: String { Household.key("serviceDescriptorCount") }

    /// Asks a speaker. A failed ask keeps what was known before.
    static func read(via host: String) async {
        guard let reply = try? await SOAPClient(host: host).call(.musicServices, "ListAvailableServices", []),
              let list = reply["AvailableServiceTypeList"] else { return }
        UserDefaults.standard.set(list, forKey: key)
        let descriptors = reply["AvailableServiceDescriptorList"] ?? ""
        UserDefaults.standard.set(descriptors.components(separatedBy: "<Service ").count - 1, forKey: offeredKey)
    }

    /// Service IDs from a type list such as "65031,72711,77575": 254, 284, 303.
    static func serviceIDs(fromTypeList list: String) -> [Int] {
        list.split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .map { $0 / 256 }
            .sorted()
    }

    /// This system's services, or nil when its speakers haven't said yet.
    static var serviceIDs: [Int]? {
        UserDefaults.standard.string(forKey: key).map(serviceIDs(fromTypeList:))
    }

    /// Whether this system has TuneIn; nil when not known.
    static var hasTuneIn: Bool? {
        serviceIDs.map { !tuneInIDs.isDisjoint(with: $0) }
    }

    /// For Settings › Diagnostics.
    static var diagnostics: String {
        guard let ids = serviceIDs else { return "Not read yet · TuneIn: unknown" }
        let offered = UserDefaults.standard.integer(forKey: offeredKey)
        let names = ids.map { id in SonosServices.byID[String(id)].map { "\(id) \($0)" } ?? String(id) }
        return names.joined(separator: ", ")
            + " · TuneIn: \(hasTuneIn == true ? "yes" : "no")"
            + (offered > 0 ? " · \(offered) services described" : "")
    }
}
