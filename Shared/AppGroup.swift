import Foundation

/// Storage the app and the widget share. Since 2.30 both targets carry the App Group
/// entitlement (Config/*.entitlements, paid developer team), so this suite is one store they
/// both read. Before that iOS handed each of them a private suite of the same name; the app's
/// is carried over once (see adoptPrivateCopy).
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
        adoptPrivateCopy(into: group)   // first, so these win over the older values below
        migrate(from: .standard, to: group)
        return group
    }()

    /// Where iOS kept this suite while it was private to the app: a file named after the group
    /// in the app's own Preferences folder. The widget never had one worth keeping.
    static var privateCopyURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Preferences/\(id).plist")
    }

    static let adoptedKey = "appGroup.adoptedPrivateCopy"

    /// The first launch with the entitlement finds the shared store empty. This copies in what
    /// the app had saved privately (presets with their volumes, the volume caps, which Sonos
    /// system is which), once, and never over something already there. The old file is only
    /// read, never changed, so it stays as a fallback. Does nothing in the widget (no such
    /// file) and nothing while the store is still the private one (everything is there already).
    static func adoptPrivateCopy(into group: UserDefaults, from file: URL? = privateCopyURL) {
        guard !group.bool(forKey: adoptedKey), let file,
              let old = NSDictionary(contentsOf: file) as? [String: Any], !old.isEmpty else { return }
        for (key, value) in old where group.object(forKey: key) == nil {
            group.set(value, forKey: key)
        }
        group.set(true, forKey: adoptedKey)
    }

    /// Copies each shared key that the group store doesn't have yet. Never overwrites.
    static func migrate(from old: UserDefaults, to group: UserDefaults) {
        guard old !== group else { return }
        for key in sharedKeys where group.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { group.set(value, forKey: key) }
        }
    }
}
