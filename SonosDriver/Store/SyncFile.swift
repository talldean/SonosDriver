import Foundation

/// The file "Sync and backup via iCloud" keeps in iCloud Drive › Sonos Driver.
/// Every device reads it, merges it with what it has, and writes the result back.
struct SyncFile: Codable, Equatable {
    /// Bumped if the layout ever changes in a way older builds can't read.
    var version = SyncFile.currentVersion
    static let currentVersion = 1

    /// When and from which device the file was last saved (shown under the toggle).
    var savedAt: Date
    var savedBy: String

    var library: SyncSnapshot
    var settings: [String: SyncedSetting]

    static let fileName = "Sonos Driver Sync.json"

    func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> SyncFile {
        try decoder.decode(SyncFile.self, from: data)
    }

    /// The same content, ignoring who saved it and when. Used to skip writes that change nothing.
    func sameContent(as other: SyncFile) -> Bool {
        library == other.library && settings == other.settings
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// One setting in the sync file: its value (a property list, stored as data) and when it last changed.
struct SyncedSetting: Codable, Equatable {
    var value: Data?        // nil: the setting is at its default
    var modified: Date
}

/// The settings that sync: grouping presets, both volume caps, the Sources and Genres toggles,
/// and removed Audible books. Each knows where it lives on the device.
enum SyncedSettings {
    static let keys: [(key: String, store: () -> UserDefaults)] = [
        (GroupPresets.key, { AppGroup.defaults }),
        (GroupPresets.maxVolumeKey, { AppGroup.defaults }),
        (GroupPresets.maxJoinVolumeKey, { AppGroup.defaults }),
        ("disabledSources", { .standard }),
        ("disabledGenres", { .standard }),
        ("removedAudibleBooks", { .standard }),
    ]

    /// What the settings were at the last sync, so a local change can be told apart from no change.
    static let lastSyncedKey = "iCloudSyncLastSettings"

    /// A setting's value as data, with lists that are really sets put in order (so the same
    /// set always compares equal).
    static func encode(_ object: Any?) -> Data? {
        guard var object else { return nil }
        if let list = object as? [String] { object = list.sorted() }
        return try? PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
    }

    static func decode(_ data: Data?) -> Any? {
        guard let data else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    }

    /// This device's settings, each dated now if it changed since the last sync, else with the
    /// date it had then.
    /// On a device that has never synced, its settings count as oldest, so turning sync on
    /// takes the settings your other devices already share (presets are combined instead).
    static func local(now: Date = Date()) -> [String: SyncedSetting] {
        let last = lastSynced
        let firstTime = UserDefaults.standard.data(forKey: lastSyncedKey) == nil
        var result: [String: SyncedSetting] = [:]
        for (key, store) in keys {
            let value = encode(store().object(forKey: key))
            if let previous = last[key], previous.value == value {
                result[key] = previous
            } else if value != nil || last[key] != nil {
                result[key] = SyncedSetting(value: value, modified: firstTime ? .distantPast : now)
            }
        }
        return result
    }

    /// Newer wins, key by key. A first-time device's presets are added to the shared ones
    /// rather than lost (same name: the shared one wins).
    static func merge(_ a: [String: SyncedSetting], _ b: [String: SyncedSetting]) -> [String: SyncedSetting] {
        var merged = a.merging(b) { x, y in y.modified > x.modified ? y : x }
        if let x = a[GroupPresets.key], let y = b[GroupPresets.key],
           x.modified == .distantPast || y.modified == .distantPast,
           let mine = presets(in: x), let theirs = presets(in: y) {
            let (old, new) = x.modified == .distantPast ? (mine, theirs) : (theirs, mine)
            var combined = new
            for preset in old where !combined.contains(where: { $0.name.localizedCaseInsensitiveCompare(preset.name) == .orderedSame }) {
                combined.append(preset)
            }
            merged[GroupPresets.key] = SyncedSetting(value: encode(try? JSONEncoder().encode(combined)),
                                                     modified: max(x.modified, y.modified))
        }
        return merged
    }

    private static func presets(in setting: SyncedSetting) -> [GroupPreset]? {
        guard let data = decode(setting.value) as? Data else { return setting.value == nil ? [] : nil }
        return try? JSONDecoder().decode([GroupPreset].self, from: data)
    }

    /// Puts merged settings on this device. Returns true if anything changed here.
    @discardableResult
    static func apply(_ settings: [String: SyncedSetting]) -> Bool {
        var changed = false
        for (key, store) in keys {
            guard let setting = settings[key] else { continue }
            if encode(store().object(forKey: key)) != setting.value {
                if let value = decode(setting.value) { store().set(value, forKey: key) } else { store().removeObject(forKey: key) }
                changed = true
            }
        }
        lastSynced = settings
        return changed
    }

    static var lastSynced: [String: SyncedSetting] {
        get {
            guard let data = UserDefaults.standard.data(forKey: lastSyncedKey),
                  let value = try? JSONDecoder().decode([String: SyncedSetting].self, from: data) else { return [:] }
            return value
        }
        set {
            let data = try? JSONEncoder().encode(newValue)
            if UserDefaults.standard.data(forKey: lastSyncedKey) != data { UserDefaults.standard.set(data, forKey: lastSyncedKey) }
        }
    }
}
