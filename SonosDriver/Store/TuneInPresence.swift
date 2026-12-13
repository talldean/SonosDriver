import Foundation

/// Whether this Sonos system has TuneIn (Dean, TODO 1, 2.86): "free TuneIn should only work if
/// they have TuneIn in their Sonos already." Speakers don't say which services a system added
/// (2.84 found their list is every service Sonos offers), so the app goes by what it has seen
/// on this system. Dean chose (Dec 13) to hide TuneIn until it has been seen.
///
/// Any one of these counts, and the first three stay counted once seen:
/// 1. a TuneIn (New) account was learned from this system's favorites (TuneIn.proAccountSerial);
/// 2. this system's Sonos Favorites held a TuneIn station;
/// 3. this system's speakers were seen playing TuneIn;
/// 4. this system's library holds a TuneIn Channel (read live; covers a new phone or Reset App,
///    where iCloud brings the library back first, and every install from before 2.86).
enum TuneInPresence {
    private static var favoritesKey: String { Household.key("tuneInSeenInFavorites") }
    private static var heardKey: String { Household.key("tuneInHeard") }

    /// A TuneIn link: service 254 or 333, or a guide ID in a stream or HLS link. Not service 303
    /// on its own, which is Sonos Radio.
    static func isTuneIn(_ uri: String) -> Bool {
        if let sid = LibraryStore.queryValue("sid", in: uri), sid == "254" || sid == "333" { return true }
        return (uri.hasPrefix("x-sonosapi-stream:") || uri.hasPrefix("x-sonosapi-hls:")) && TuneIn.guideID(in: uri) != nil
    }

    /// Called with every Sonos Favorites read from this system.
    static func noteFavorites(_ uris: [String]) {
        if uris.contains(where: isTuneIn) { UserDefaults.standard.set(true, forKey: favoritesKey) }
    }

    /// Called with what this system's speakers are playing.
    static func noteHeard(_ sourceURI: String) {
        guard isTuneIn(sourceURI), !UserDefaults.standard.bool(forKey: heardKey) else { return }
        UserDefaults.standard.set(true, forKey: heardKey)
    }

    /// The rule, as a pure function. The reason is shown in Settings › Diagnostics.
    static func decide(serial: Bool, favorites: Bool, heard: Bool, library: Bool) -> (hasTuneIn: Bool, reason: String) {
        if serial { return (true, "yes (TuneIn account seen in Sonos Favorites)") }
        if favorites { return (true, "yes (seen in Sonos Favorites)") }
        if heard { return (true, "yes (heard playing)") }
        if library { return (true, "yes (TuneIn Channel in the library)") }
        return (false, "no (not seen on this system yet)")
    }

    /// For this system. `library` is only asked when nothing else already says yes.
    static func current(library: () -> Bool) -> (hasTuneIn: Bool, reason: String) {
        let serial = TuneIn.proAccountSerial != nil
        let favorites = UserDefaults.standard.bool(forKey: favoritesKey)
        let heard = UserDefaults.standard.bool(forKey: heardKey)
        return decide(serial: serial, favorites: favorites, heard: heard,
                      library: !(serial || favorites || heard) && library())
    }
}
