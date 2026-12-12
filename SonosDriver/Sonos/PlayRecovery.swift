import Foundation

/// What to try, and in what order, when a speaker refuses to play a Channel. Kept apart from
/// the speaker calls (they're handed in) so tests can check the order without a speaker.
///
/// If the speaker refuses a playlist or track from any service (YouTube Music answers some with
/// UPnP error 800), this tries in turn: a fresh copy from Sonos Favorites (same item or same
/// title) in case ours is out of date; for a favorite artist, the other links YouTube Music may
/// accept; the same item under each of the household's other accounts for that service (a
/// favorite saved under an old account link, sn=21, while the working one is sn=32), through
/// the queue and then directly; and last, ours handed straight to the speaker. A station isn't
/// retried: its first error is the answer. Throws the first error when nothing works.
@MainActor
struct PlayRecovery {
    /// Plays a Channel the normal way (playlists go through the queue).
    var play: (Listen) async throws -> Void
    /// Hands a Channel straight to the player, skipping the queue.
    var playDirectly: (Listen) async throws -> Void
    /// Whether something actually started (asked only for a favorite artist, whose links the
    /// speaker sometimes accepts and then plays nothing).
    var startedPlaying: () async -> Bool
    /// A fresh read of Sonos Favorites; empty when they can't be read.
    var favorites: () async -> [Listen]
    /// The same Channel under the household's other accounts for its service.
    var accountVariants: (_ listen: Listen, _ favorites: [Listen]) -> [Listen]

    enum Outcome {
        /// The Channel played as saved; nothing to remember.
        case asSaved
        /// A fresher copy from Sonos Favorites played; save it over ours.
        case favoriteCopy(Listen)
        /// Another link for the same Channel played (an artist link or another account);
        /// save it over ours, and it is now the Channel that's playing.
        case otherLink(Listen)
    }

    /// Plays `listen`, falling back as described above. `log` gets one line per attempt
    /// ("first try: 800", "account sn=32: ok"), for Settings › Diagnostics.
    func run(_ listen: Listen, log: @escaping (String) -> Void) async throws -> Outcome {
        func checkStarted() async throws {
            if listen.isArtist, !(await startedPlaying()) { throw SonosError.nothingPlayed }
        }
        func playChecked(_ l: Listen) async throws {
            try await play(l)
            try await checkStarted()
        }
        func attempt(_ label: String, _ action: () async throws -> Void) async -> Bool {
            guard !Task.isCancelled else { return false }   // a newer tap took over
            do { try await action(); log("\(label): ok"); return true }
            catch {
                var code = (error as? SonosError)?.upnpCode ?? "failed"
                if case .nothingPlayed? = error as? SonosError { code = "nothing played" }
                log("\(label): \(code)")
                return false
            }
        }
        do {
            try await playChecked(listen)
            return .asSaved
        } catch let firstError where listen.needsQueue || listen.isArtist {
            try Task.checkCancellation()
            let firstCode = (firstError as? SonosError)?.upnpCode ?? "failed"
            log("first try: \(firstCode)")
            let favorites = await favorites()

            // 1. A fresh copy from Sonos Favorites (same item or same title), if it differs from ours.
            let key = LibraryStore.identity(of: listen.uri), title = LibraryStore.titleKey(of: listen)
            for fresh in favorites where (LibraryStore.identity(of: fresh.uri) == key || LibraryStore.titleKey(of: fresh) == title)
                && (fresh.uri != listen.uri || fresh.metadata != listen.metadata) {
                if await attempt("favorite copy", { try await playChecked(fresh) }) { return .favoriteCopy(fresh) }
            }
            // 2. A favorite artist: other links YouTube Music may accept for it.
            for (n, variant) in listen.artistVariants.enumerated() {
                if await attempt("artist link \(n + 1)", { try await playChecked(variant) }) { return .otherLink(variant) }
            }
            // 3. The same item under each other account this household uses for the service (any
            //    service: YouTube Music, SoundCloud, ...), through the queue and then directly.
            for variant in accountVariants(listen, favorites) {
                let sn = LibraryStore.queryValue("sn", in: variant.uri) ?? "?"
                var played = await attempt("account sn=\(sn)", { try await playChecked(variant) })
                if !played {
                    played = await attempt("account sn=\(sn) direct", { try await playDirectly(variant); try await checkStarted() })
                }
                if played { return .otherLink(variant) }
            }
            // 4. Our copy handed straight to the player (some services refuse the queue).
            if await attempt("direct", { try await playDirectly(listen); try await checkStarted() }) { return .asSaved }
            throw firstError
        }
    }
}
