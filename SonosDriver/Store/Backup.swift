import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// A backup of everything you'd miss after a reinstall: channels (favorites, genres you set,
/// play history), grouping presets, and the Sources/Genres/volume settings. Saved as one JSON
/// file wherever you pick in Files, such as iCloud Drive. (Automatic iCloud sync needs a paid
/// developer account; see the README TODO.)
struct Backup: Codable {
    var version = 1
    var made = Date()
    var listens: [Listen]
    var presets: [GroupPreset]
    var settings: [String: Int]          // maxVolume, maxJoinVolume
    var disabledSources: [String]
    var disabledGenres: [String]
    var removedAudibleBooks: [String]
    /// The listening log (1.96). Optional: backups made before then don't have one.
    var playLog: [PlayLogEntry]?
    /// The weather log that goes with it (2.01).
    var weatherLog: [WeatherLogEntry]?

    /// Named plainly in the file; stored under the current Sonos system's names (see Household).
    static let intSettingKeys = ["maxVolume", "maxJoinVolume"]

    static func current(_ library: LibraryStore) -> Backup {
        let defaults = UserDefaults.standard
        var settings: [String: Int] = [:]
        for key in intSettingKeys { if let v = GroupPresets.defaults.object(forKey: Household.key(key)) as? Int { settings[key] = v } }
        return Backup(listens: library.listens, presets: GroupPresets.all, settings: settings,
                      disabledSources: defaults.stringArray(forKey: Household.key("disabledSources")) ?? [],
                      disabledGenres: defaults.stringArray(forKey: Household.key("disabledGenres")) ?? [],
                      removedAudibleBooks: Array(LibraryStore.removedAudibleBooks))
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Backup.self, from: data)
    }

    var fileName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "SonosDriver Backup \(f.string(from: made))"
    }

    /// Restores into the app without losing anything: channels are merged (a channel you already
    /// have keeps its history and gains the backup's), presets are added or replaced by name,
    /// and settings come back from the backup. Returns how many channels were new.
    @discardableResult
    func restore(into library: inout LibraryStore) -> Int {
        let added = library.merge(listens)
        for preset in presets { GroupPresets.save(name: preset.name, rooms: preset.rooms, volumes: preset.volumes) }
        let defaults = UserDefaults.standard
        for (key, value) in settings where Self.intSettingKeys.contains(key) { GroupPresets.defaults.set(value, forKey: Household.key(key)) }
        let sourcesKey = Household.key("disabledSources"), genresKey = Household.key("disabledGenres")
        defaults.set(Array(Set((defaults.stringArray(forKey: sourcesKey) ?? []) + disabledSources)), forKey: sourcesKey)
        defaults.set(Array(Set((defaults.stringArray(forKey: genresKey) ?? []) + disabledGenres)), forKey: genresKey)
        LibraryStore.removedAudibleBooks.formUnion(removedAudibleBooks)
        return added
    }
}

/// The backup as a file for the Save/Open panels.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
