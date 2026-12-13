import Foundation

/// TuneIn links, for Dean's rule on TODO 1 (2.87): "In the + menu, hide 'find a tunein channel'
/// until they have imported at least one tunein channel." TuneIn Channels only come from Sonos
/// Favorites, so a system with one has TuneIn (Dean, 2.89: no warning needed).
enum TuneInPresence {
    /// A TuneIn link: service 254 or 333, or a guide ID in a stream or HLS link. Not service 303
    /// on its own, which is Sonos Radio.
    static func isTuneIn(_ uri: String) -> Bool {
        if let sid = LibraryStore.queryValue("sid", in: uri), sid == "254" || sid == "333" { return true }
        return (uri.hasPrefix("x-sonosapi-stream:") || uri.hasPrefix("x-sonosapi-hls:")) && TuneIn.guideID(in: uri) != nil
    }
}
