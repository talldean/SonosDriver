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

    /// The Sonos system this file belongs to. Systems stay fully separate (see Household), so
    /// there is one file per system, with the system's ID in its name.
    var household: String?
    /// The listening log's finished lines, and the weather log that goes with it.
    /// Optional so a file written before the logs synced still loads.
    var playLog: [PlayLogEntry]?
    var weatherLog: [WeatherLogEntry]?
    /// The devices that sync this file: Apple's per-app device ID → when it last synced (2.60).
    /// Lets Settings say that a clear reaches other devices too. Optional so an older
    /// file still loads.
    var devices: [String: Date]? = nil

    /// Every sync file's name starts with this.
    static let filePrefix = "Sonos Driver Sync"

    /// "Sonos Driver Sync Sonos_abc.json": the same name on every device, whichever system
    /// each one met first.
    static func fileName(for household: String) -> String {
        "\(filePrefix) \(Household.safe(household)).json"
    }

    func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> SyncFile {
        try decoder.decode(SyncFile.self, from: data)
    }

    /// The same content, ignoring who saved it and when, and ignoring the order the Channels
    /// are in. Used to skip writes that change nothing. Order alone must never cause a write:
    /// two devices holding the same Channels in a different order would rewrite the file back
    /// and forth for ever (2.72).
    func sameContent(as other: SyncFile) -> Bool {
        Self.sameChannels(library, other.library) && settings == other.settings
            && (playLog ?? []) == (other.playLog ?? []) && (weatherLog ?? []) == (other.weatherLog ?? [])
    }

    /// Two libraries with the same Channels and the same change record, in any order.
    static func sameChannels(_ a: SyncSnapshot, _ b: SyncSnapshot) -> Bool {
        guard a.listens.count == b.listens.count, a.modified == b.modified, a.removed == b.removed,
              a.historyCleared == b.historyCleared, a.logsCleared == b.logsCleared else { return false }
        let inA = Dictionary(a.listens.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let inB = Dictionary(b.listens.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        return inA == inB
    }

    /// Both devices' data together: newest change wins per Channel and per setting, plays
    /// and log lines are joined, and removals and clears stick (SyncMerge).
    /// `newcomer` is true only for a device's first sync, with `a` iCloud's copy and `b` the
    /// device's: then the device's presets are added to the shared ones (SyncedSettings.merge).
    /// `now` is the clock for everything that ages (remembered removals, the logs' one year).
    static func merge(_ a: SyncFile, _ b: SyncFile, newcomer: Bool = false, now: Date = Date()) -> SyncFile {
        let newer = a.savedAt >= b.savedAt ? a : b
        let library = SyncMerge.merge(a.library, b.library, now: now)
        return SyncFile(savedAt: newer.savedAt, savedBy: newer.savedBy,
                        library: library,
                        settings: SyncedSettings.merge(a.settings, b.settings, combiningPresets: newcomer, now: now),
                        household: a.household ?? b.household,
                        playLog: mergeLogs(a.playLog ?? [], b.playLog ?? [], cleared: library.logsCleared, now: now),
                        weatherLog: mergeLogs(a.weatherLog ?? [], b.weatherLog ?? [], cleared: library.logsCleared, now: now),
                        devices: mergeDevices(a.devices, b.devices))
    }

    // MARK: Devices

    /// A device that hasn't synced for this long no longer counts as one of yours.
    static let deviceKeptFor: TimeInterval = 90 * 24 * 3600
    /// A device writes its "last synced" again once it's this old, even if nothing else changed.
    static let deviceStampAge: TimeInterval = 7 * 24 * 3600

    /// Every device either side knows, each with its latest date.
    static func mergeDevices(_ a: [String: Date]?, _ b: [String: Date]?) -> [String: Date]? {
        if a == nil && b == nil { return nil }
        return (a ?? [:]).merging(b ?? [:]) { max($0, $1) }
    }

    /// How many devices have synced this file lately.
    func activeDevices(now: Date = Date()) -> Int {
        (devices ?? [:]).values.filter { now.timeIntervalSince($0) <= Self.deviceKeptFor }.count
    }

    /// True when iCloud's copy doesn't list this device yet, or lists it with an old date.
    static func needsDeviceStamp(mine: SyncFile, remote: SyncFile, now: Date = Date()) -> Bool {
        (mine.devices ?? [:]).keys.contains { id in
            guard let seen = remote.devices?[id] else { return true }
            return now.timeIntervalSince(seen) > deviceStampAge
        }
    }

    /// This device's data merged with iCloud's copy (nil: there's no file yet).
    ///
    /// On a device's first sync with a system (a new install, or after Reset App), what's in
    /// iCloud is trusted over what's here: a Channel both have keeps iCloud's genre and
    /// favorite, even though this device only just added its own copy (say, from Sonos
    /// Favorites). Channels only this device has are still added, and plays are still joined.
    /// The same rule as for settings (SyncedSettings.local).
    ///
    /// iCloud's copy always goes first (2.72), so its order leads on every device and Channels
    /// only this device has go at the end; it also wins a tie. If each device led with its own
    /// order, two devices with the same Channels in a different order would never agree.
    static func merge(mine: SyncFile, remote: SyncFile?, firstSync: Bool, now: Date = Date()) -> SyncFile {
        guard let remote else { return mine }
        var local = mine
        if firstSync { local.library.modified = [:] }   // a newcomer's Channels count as oldest
        return merge(remote, local, newcomer: firstSync, now: now)
    }

    /// One sync, decided: what the data is after merging, and whether this device should save
    /// it to iCloud. It saves when the merge changed something iCloud doesn't have yet, or when
    /// iCloud's copy doesn't list this device (or lists it with an old date). When nothing
    /// needs saving the answer is iCloud's own copy, so the device takes its order too.
    /// No files here: ICloudSync.exchange does the reading and writing around it.
    static func reconcile(mine: SyncFile, remote: SyncFile?, firstSync: Bool, now: Date = Date()) -> (file: SyncFile, write: Bool) {
        let merged = merge(mine: mine, remote: remote, firstSync: firstSync, now: now)
        if let remote, merged.sameContent(as: remote), !needsDeviceStamp(mine: mine, remote: remote, now: now) {
            return (remote, false)
        }
        var out = merged
        out.savedAt = now
        out.savedBy = mine.savedBy
        return (out, true)
    }

    // MARK: Logs

    /// Both devices' listening logs together: finished lines only (a line still playing is
    /// only true on the device watching it), one per ID, nothing from before the last
    /// "Clear All History and Logs" or older than the log keeps, oldest first.
    static func mergeLogs(_ a: [PlayLogEntry], _ b: [PlayLogEntry], cleared: Date?, now: Date = Date()) -> [PlayLogEntry] {
        var seen = Set<UUID>()
        return (a + b)
            .filter { !$0.isOpen && now.timeIntervalSince($0.startedAt) <= PlayLog.keepFor }
            .filter { line in cleared.map { line.startedAt > $0 } ?? true }
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }
    }

    /// The same for the weather log: one line per play.
    static func mergeLogs(_ a: [WeatherLogEntry], _ b: [WeatherLogEntry], cleared: Date?, now: Date = Date()) -> [WeatherLogEntry] {
        var seen = Set<UUID>()
        return (a + b)
            .filter { now.timeIntervalSince($0.at) <= PlayLog.keepFor }
            .filter { line in cleared.map { line.at > $0 } ?? true }
            .filter { seen.insert($0.playID).inserted }
            .sorted { ($0.at, $0.playID.uuidString) < ($1.at, $1.playID.uuidString) }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Dates are kept exactly (the default number form). A text date drops the fraction of
        // a second, and then the same play would count twice after a round trip.
        return e
    }()

    private static let decoder = JSONDecoder()
}

/// The "iCloud Storage Is Full" popup: once when it's first noticed, then once a day for as
/// long as it stays full (Dean, 2.35).
enum SyncFullWarning {
    static let warnedKey = "iCloudFullWarnedAt"
    static let repeatEvery: TimeInterval = 24 * 3600

    /// Whether to show the popup now, given when it was last shown (nil: not since iCloud last had room).
    static func isDue(lastWarned: Date?, now: Date = Date()) -> Bool {
        guard let lastWarned else { return true }
        return now.timeIntervalSince(lastWarned) >= repeatEvery
    }
}

/// One setting in the sync file: its value (a property list, stored as data) and when it last changed.
struct SyncedSetting: Codable, Equatable {
    var value: Data?        // nil: the setting is at its default
    var modified: Date
}

/// The settings that sync: grouping presets, both volume caps, the Sources and Genres toggles,
/// and removed Audible books. Each knows where it lives on the device.
///
/// In the sync file a setting goes by its plain name ("maxVolume"). On the device it lives
/// under the current Sonos system's own name for it (Household.key), so each system's file
/// only ever touches that system's settings.
enum SyncedSettings {
    static let presetsName = "groupPresets"

    static var keys: [(name: String, key: String, store: UserDefaults)] {
        [
            (presetsName, GroupPresets.key, AppGroup.defaults),
            ("maxVolume", GroupPresets.maxVolumeKey, AppGroup.defaults),
            ("maxJoinVolume", GroupPresets.maxJoinVolumeKey, AppGroup.defaults),
            ("disabledSources", Household.key("disabledSources"), .standard),
            ("disabledGenres", Household.key("disabledGenres"), .standard),
            ("removedAudibleBooks", Household.key("removedAudibleBooks"), .standard),
        ]
    }

    /// What the settings were at the last sync, so a local change can be told apart from no
    /// change. Per Sonos system, like the settings themselves.
    static var lastSyncedKey: String { Household.key("iCloudSyncLastSettings") }

    /// True until this device has synced the system in use once (also after Reset App).
    static var isFirstSync: Bool { UserDefaults.standard.data(forKey: lastSyncedKey) == nil }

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
        let firstTime = isFirstSync
        var result: [String: SyncedSetting] = [:]
        for (name, key, store) in keys {
            let value = encode(store.object(forKey: key))
            if let previous = last[name], previous.value == value {
                result[name] = previous
            } else if value != nil || last[name] != nil {
                result[name] = SyncedSetting(value: value, modified: firstTime ? .distantPast : now)
            }
        }
        return result
    }

    /// Newer wins, key by key; `a` wins a tie.
    ///
    /// `combiningPresets` is for a device's first sync only, with `a` iCloud's settings and `b`
    /// the newcomer's: the newcomer's presets are added to the shared ones rather than lost
    /// (same name: the shared one wins). When it has none to add, iCloud's setting is left
    /// exactly as it was. When it adds some, the new list is dated `now` and written with its
    /// keys in order, so every device produces the same bytes.
    ///
    /// Before 2.73 the combining ran whenever either side's presets had never been dated, which
    /// is true of the first device's file until its presets are edited. So a deleted preset
    /// came back, a renamed one came back beside its new name, and the list was re-encoded on
    /// every sync, which could keep two devices saving for ever.
    static func merge(_ a: [String: SyncedSetting], _ b: [String: SyncedSetting],
                      combiningPresets: Bool = false, now: Date = Date()) -> [String: SyncedSetting] {
        var merged = a.merging(b) { x, y in y.modified > x.modified ? y : x }
        guard combiningPresets, let shared = a[presetsName], let newcomer = b[presetsName],
              let theirs = presets(in: shared), let mine = presets(in: newcomer) else { return merged }
        let extra = mine.filter { preset in
            !theirs.contains { $0.name.localizedCaseInsensitiveCompare(preset.name) == .orderedSame }
        }
        guard !extra.isEmpty else {
            merged[presetsName] = shared
            return merged
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        merged[presetsName] = SyncedSetting(value: encode(try? encoder.encode(theirs + extra)), modified: now)
        return merged
    }

    /// The presets in a setting ([] when it's at its default; nil when it can't be read).
    static func presets(in setting: SyncedSetting) -> [GroupPreset]? {
        guard let data = decode(setting.value) as? Data else { return setting.value == nil ? [] : nil }
        return try? JSONDecoder().decode([GroupPreset].self, from: data)
    }

    /// Puts merged settings on this device. Returns true if anything changed here.
    @discardableResult
    static func apply(_ settings: [String: SyncedSetting]) -> Bool {
        var changed = false
        for (name, key, store) in keys {
            guard let setting = settings[name] else { continue }
            if encode(store.object(forKey: key)) != setting.value {
                if let value = decode(setting.value) { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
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
