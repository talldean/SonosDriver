import Foundation

/// Sorts failures into what the app tells you (TODO: error states, 1.45).
enum SonosProblems {
    /// The speaker didn't answer at all: unplugged, asleep, the router restarted, or this
    /// iPhone left the home Wi‑Fi. Shown as the "Can't reach" banner, never as "Won't Play".
    static func isUnreachable(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let url = URLError.Code(rawValue: ns.code)
        return [.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
                .notConnectedToInternet, .dnsLookupFailed, .internationalRoamingOff,
                .dataNotAllowed, .secureConnectionFailed].contains(url)
    }

    /// The music service's sign‑in on Sonos has expired or was revoked. Sonos passes the
    /// service's own fault along (SMAPI names such as AuthTokenExpired), or UPnP 402, which
    /// Dean's TuneIn (New) account returned when it needed reauthorizing.
    static func isSignInProblem(_ error: Error) -> Bool {
        guard case .badResponse(_, let body) = error as? SonosError else { return false }
        if (error as? SonosError)?.upnpCode == "402" { return true }
        let text = body.lowercased()
        return ["authtokenexpired", "logininvalid", "loginunauthorized", "notlinked",
                "sessionidinvalid", "tokenrefreshrequired", "unauthorized"].contains { text.contains($0) }
    }

    /// Plain English for a failure, for alerts and the banner. The raw code goes to Diagnostics.
    static func plainEnglish(_ error: Error) -> String {
        if isUnreachable(error) { return "Couldn't reach your Sonos speakers. Check that this iPhone is on your home Wi‑Fi and the speakers are plugged in." }
        if isSignInProblem(error) { return "Your music service sign‑in on Sonos has expired. Open the Sonos app and sign in again." }
        switch (error as? SonosError)?.upnpCode {
        case "701": return "The speaker couldn't do that right now. Try again in a moment."
        case "714": return "Sonos can't play this kind of file."
        case "800": return "The music service wouldn't play this. It may not be available on your account."
        case "802": return "Sonos won't play this kind of item directly from here."
        default:
            if case .noSpeakers = error as? SonosError { return "No Sonos speakers found on this Wi‑Fi." }
            return "Sonos couldn't do that. Try again in a moment."
        }
    }

    /// The technical details, for Settings › Diagnostics.
    static func detail(_ error: Error) -> String {
        let code = (error as? SonosError)?.upnpCode.map { "UPnP \($0): " } ?? ""
        return code + error.localizedDescription
    }
}
