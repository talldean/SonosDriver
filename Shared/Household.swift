import Foundation

/// Which Sonos system the app is on. Each system (Sonos calls it a household) keeps its own
/// Channels, presets, volume caps, source and genre switches and rooms, fully separate (Dean,
/// 2.02): a home and a cabin never mix. The app tells them apart by the ID the speakers report,
/// on the rule that a Wi‑Fi network has at most one system.
///
/// The first system the app ever meets is the "primary": its data stays under the original file
/// and setting names, so nothing had to move when this arrived. Every other system's data
/// carries its ID in the name.
enum Household {
    static let currentKey = "household.current"
    static let primaryKey = "household.primary"
    static let knownKey = "household.known"

    /// Where the IDs are kept; tests swap in a scratch store.
    static var defaults: UserDefaults { AppGroup.defaults }

    /// The system in use now. Empty until the app has met one.
    static var current: String { defaults.string(forKey: currentKey) ?? "" }
    static var primary: String { defaults.string(forKey: primaryKey) ?? "" }
    /// Every system this phone has met, oldest first.
    static var known: [String] { defaults.stringArray(forKey: knownKey) ?? [] }

    static var isPrimary: Bool { current.isEmpty || primary.isEmpty || current == primary }

    /// The speakers just said which system they are. Returns true when that's a different
    /// system from the one in use, so everything on screen must be loaded again.
    /// The first system ever met takes over the data already on the phone.
    @discardableResult
    static func adopt(_ id: String) -> Bool {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return false }
        if !known.contains(id) { defaults.set(known + [id], forKey: knownKey) }
        if primary.isEmpty {
            defaults.set(id, forKey: primaryKey)
            defaults.set(id, forKey: currentKey)
            return false
        }
        guard id != current else { return false }
        defaults.set(id, forKey: currentKey)
        return true
    }

    /// Runs `work` as if another system were the one in use, then puts things back. For jobs
    /// that reach across systems, like Clear All History and Logs.
    static func using<T>(_ id: String, _ work: () -> T) -> T {
        let before = defaults.string(forKey: currentKey)
        defaults.set(id, forKey: currentKey)
        defer { defaults.set(before, forKey: currentKey) }
        return work()
    }

    /// Every log file (any system's, and old un-named ones) for `base` in a folder.
    static func allFiles(_ base: String, ext: String = "json", in folder: URL = URL.documentsDirectory,
                         files: FileManager = .default) -> [URL] {
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0 == "\(base).\(ext)" || ($0.hasPrefix(base + "-") && $0.hasSuffix("." + ext)) }
            .sorted().map { folder.appendingPathComponent($0) }
    }

    /// A setting's name for the system in use: unchanged for the primary, "name@ID" for others.
    static func key(_ base: String) -> String { isPrimary ? base : base + "@" + current }

    /// A file's name for the system in use: "library.json" for the primary, "library-ID.json" for others.
    static func fileName(_ base: String, ext: String = "json") -> String {
        isPrimary ? "\(base).\(ext)" : "\(base)-\(safe(current)).\(ext)"
    }

    /// A file's name with the system's ID always in it ("playlog-ID.json"), so there's plainly
    /// one per system (Dean, 2.03). Before any system has been met it's just "playlog.json".
    static func idFileName(_ base: String, ext: String = "json") -> String {
        current.isEmpty ? "\(base).\(ext)" : "\(base)-\(safe(current)).\(ext)"
    }

    /// The file for the system in use, in Documents. Lines written before files carried an ID
    /// ("playlog.json") all belong to the first system, so on that system the old file is
    /// renamed to the new name the first time it's asked for.
    static func idFile(_ base: String, ext: String = "json", in folder: URL = URL.documentsDirectory,
                       files: FileManager = .default) -> URL {
        let named = folder.appendingPathComponent(idFileName(base, ext: ext))
        let old = folder.appendingPathComponent("\(base).\(ext)")
        if !current.isEmpty, isPrimary, named != old,
           files.fileExists(atPath: old.path), !files.fileExists(atPath: named.path) {
            try? files.moveItem(at: old, to: named)
        }
        return named
    }

    /// The ID with anything a file name shouldn't hold replaced.
    static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." ? $0 : "_" })
    }
}
