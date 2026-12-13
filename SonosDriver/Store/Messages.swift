import Foundation

/// The app's error messages, read from Messages.txt (bundled with the app), so the wording
/// can be changed by editing that one file. See the notes at the top of Messages.txt.
enum Messages {
    enum Key: String, CaseIterable {
        case noSonosTitle = "noSonos.title", noSonosBody = "noSonos.body"
        case wifiTitle = "wifi.title", wifiBody = "wifi.body"
        case localNetworkTitle = "localNetwork.title", localNetworkBody = "localNetwork.body"
        case bannerCantReach = "banner.cantReach"
        case noteRegrouped = "note.regrouped", noteRoomGone = "note.roomGone", noteSkipLimit = "note.skipLimit"
        case noteSystemSwitched = "note.systemSwitched", noteBackupOtherSystem = "note.backupOtherSystem"
        case signInTitle = "signIn.title", signInBody = "signIn.body"
        case alertTitle = "alert.title"
        case errorUnreachable = "error.unreachable", errorSignIn = "error.signIn"
        case error701 = "error.701", error714 = "error.714", error800 = "error.800", error802 = "error.802"
        case errorNoSpeakers = "error.noSpeakers", errorOther = "error.other"
        case tuneInTitle = "tuneIn.title", tuneInBody = "tuneIn.body"
        case wontPlayTitle = "wontPlay.title", wontPlayArtist = "wontPlay.artist"
        case wontPlayShutDown = "wontPlay.shutDown", wontPlayOther = "wontPlay.other"
        case wontPlaySpotifyFree = "wontPlay.spotifyFree"
        case hideSpotify = "button.hideSpotify", clearSpotifyFavorites = "button.clearSpotifyFavorites"
        case tryAgain = "button.tryAgain", openSettings = "button.openSettings", retry = "button.retry"
        case openSonosApp = "button.openSonosApp", cancel = "button.cancel", ok = "button.ok"
        case notNow = "button.notNow", remove = "button.remove", keep = "button.keep"
        case syncToggle = "sync.toggle", syncFooter = "sync.footer", syncLastSynced = "sync.lastSynced"
        case syncDownloading = "sync.downloading", syncUnavailable = "sync.unavailable", syncFailed = "sync.failed", syncFull = "sync.full"
        case syncLoading = "sync.loading", syncFullTitle = "sync.full.title", syncFullBody = "sync.full.body"
        case syncClearNote = "sync.clearNote"
        case reportProblem = "button.reportProblem", reportSubject = "report.subject", reportBody = "report.body"
        case reportNoMailTitle = "report.noMail.title", reportNoMailBody = "report.noMail.body"
        case siriPlaying = "siri.playing", siriNoSpeakers = "siri.noSpeakers"
        case siriNotFound = "siri.notFound", siriSpeakerGone = "siri.speakerGone", siriCouldNotPlay = "siri.couldNotPlay"
        case siriPlayingGenre = "siri.playingGenre", siriNextTrack = "siri.nextTrack"
        case siriNoFavorites = "siri.noFavorites"
        case siriStopped = "siri.stopped", siriNothingToStop = "siri.nothingToStop", siriCouldNotStop = "siri.couldNotStop", siriStoppedAll = "siri.stoppedAll"
    }

    /// The text for a message, with {room}, {group}, {channel}, {genre}, {service}, {time}, {device}
    /// and {error} filled in.
    static func text(_ key: Key, room: String = "", group: String = "", channel: String = "", genre: String = "",
                     service: String = "", time: String = "", device: String = "", error: String = "") -> String {
        let raw = all[key.rawValue] ?? key.rawValue   // a missing entry shows its name, so it's easy to spot
        return raw.replacingOccurrences(of: "{room}", with: room)
            .replacingOccurrences(of: "{group}", with: group)
            .replacingOccurrences(of: "{channel}", with: channel)
            .replacingOccurrences(of: "{genre}", with: genre)
            .replacingOccurrences(of: "{service}", with: service)
            .replacingOccurrences(of: "{time}", with: time)
            .replacingOccurrences(of: "{device}", with: device)
            .replacingOccurrences(of: "{error}", with: error)
    }

    /// Everything in Messages.txt, by name.
    static let all: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Messages", withExtension: "txt"),
              let file = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return parse(file)
    }()

    /// "[name]" starts an entry; its text runs to the next "[name]". Lines starting with "#"
    /// are notes. Blank lines at the ends are dropped; blank lines inside are kept.
    static func parse(_ file: String) -> [String: String] {
        var result: [String: String] = [:]
        var name: String?
        var lines: [String] = []
        func finish() {
            if let name { result[name] = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            lines = []
        }
        for line in file.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
                finish()
                name = String(trimmed.dropFirst().dropLast())
            } else if name != nil {
                lines.append(line)
            }
        }
        finish()
        return result
    }
}
