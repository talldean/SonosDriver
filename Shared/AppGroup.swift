import Foundation

/// Storage the app and the widget share. With a paid developer team both targets carry the
/// App Group entitlement, so this suite is one store they both read. Without the entitlement
/// (free Personal Team) iOS still hands back a working suite, just private to each process.
enum AppGroup {
    static let id = "group.com.talldean.SonosDriver"

    /// Settings the widget needs too: grouping presets, the volume caps, and the Channel each room last started.
    static let sharedKeys = ["groupPresets", "maxJoinVolume", "maxVolume", "startedChannels"]

    /// The shared store. The first use copies the shared settings over from the app's
    /// old private store (builds up to 1.30 kept them there).
    static var defaults: UserDefaults = {
        // Under tests: a scratch store, emptied at the start of each run, so your real presets
        // and Max volume never leak into a test (or a test into them).
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let scratch = "SonosDriverTests.appGroup"
            UserDefaults().removePersistentDomain(forName: scratch)
            return UserDefaults(suiteName: scratch) ?? .standard
        }
        let group = UserDefaults(suiteName: id) ?? .standard
        migrate(from: .standard, to: group)
        return group
    }()

    /// Copies each shared key that the group store doesn't have yet. Never overwrites.
    static func migrate(from old: UserDefaults, to group: UserDefaults) {
        guard old !== group else { return }
        for key in sharedKeys where group.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { group.set(value, forKey: key) }
        }
    }
}
