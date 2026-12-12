import XCTest
@testable import SonosDriver

/// Play recovery (TODO: "the order of fallbacks when a play fails, and a new tap cancelling one
/// still running"). A pretend speaker records what it was asked to play, in order, and refuses
/// whatever the test tells it to.
@MainActor
private final class PretendSpeaker {
    /// Every request, in order: "play <link>" (the normal way) or "direct <link>".
    var asked: [String] = []
    /// Links the speaker refuses, with the error code it answers.
    var refuses: [String: String] = [:]
    /// Refuse everything not listed in `refuses` with this code.
    var refusesTheRest: String?
    var favorites: [Listen] = []
    var otherAccounts: [Listen] = []
    var somethingStarted = true
    /// Called as a request arrives, before it's answered (to cancel mid-request).
    var onRequest: (String) -> Void = { _ in }
    /// The lines recovery writes for Settings › Diagnostics.
    var log: [String] = []

    private func answer(_ how: String, _ listen: Listen) throws {
        let request = "\(how) \(listen.uri)"
        asked.append(request)
        onRequest(request)
        if let code = refuses[listen.uri] ?? refusesTheRest {
            throw SonosError.badResponse(500, "<s:Fault><detail><UPnPError><errorCode>\(code)</errorCode></UPnPError></detail></s:Fault>")
        }
    }

    func recover(_ listen: Listen) async throws -> String {
        let recovery = PlayRecovery(
            play: { try self.answer("play", $0) },
            playDirectly: { try self.answer("direct", $0) },
            startedPlaying: { self.somethingStarted },
            favorites: { self.favorites },
            accountVariants: { _, _ in self.otherAccounts }
        )
        switch try await recovery.run(listen, log: { self.log.append($0) }) {
        case .asSaved: return "as saved"
        case .favoriteCopy(let fresh): return "favorite copy \(fresh.uri)"
        case .otherLink(let variant): return "other link \(variant.uri)"
        }
    }
}

final class PlayRecoveryTests: XCTestCase {
    /// A YouTube Music playlist saved under an old account link (sn=21).
    private let mix = Listen(title: "Morning Mix", uri: "x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=21", metadata: "", artURL: nil)
    /// The same playlist as Sonos Favorites has it now, and under another account.
    private let fresh = Listen(title: "Morning Mix", uri: "x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32", metadata: "", artURL: nil)
    private let account40 = Listen(title: "Morning Mix", uri: "x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=40", metadata: "", artURL: nil)

    @MainActor
    func testAChannelThatPlaysIsNotRetried() async throws {
        let speaker = PretendSpeaker()
        let outcome = try await speaker.recover(mix)
        XCTAssertEqual(outcome, "as saved")
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)"])
        XCTAssertEqual(speaker.log, [], "nothing to report")
    }

    @MainActor
    func testARefusedStationIsNotRetried() async {
        let speaker = PretendSpeaker()
        let station = Fixture.station("s24861", "KEXP")
        speaker.refusesTheRest = "714"
        do {
            _ = try await speaker.recover(station)
            XCTFail("a refused station should fail")
        } catch {
            XCTAssertEqual((error as? SonosError)?.upnpCode, "714")
        }
        XCTAssertEqual(speaker.asked, ["play \(station.uri)"], "fallbacks are for playlists and tracks")
        XCTAssertEqual(speaker.log, [])
    }

    @MainActor
    func testAFreshCopyFromSonosFavoritesIsTriedFirst() async throws {
        let speaker = PretendSpeaker()
        speaker.refuses = [mix.uri: "800"]
        speaker.favorites = [fresh]
        speaker.otherAccounts = [account40]
        let outcome = try await speaker.recover(mix)
        XCTAssertEqual(outcome, "favorite copy \(fresh.uri)", "and it's the one to save")
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)", "play \(fresh.uri)"], "it stops at the first that plays")
        XCTAssertEqual(speaker.log, ["first try: 800", "favorite copy: ok"])
    }

    @MainActor
    func testAFavoriteCopyIdenticalToOursIsNotTriedAgain() async throws {
        let speaker = PretendSpeaker()
        speaker.favorites = [mix]   // the same link and details we already have
        // The normal way is refused; directly works.
        speaker.onRequest = { request in
            speaker.refusesTheRest = request.hasPrefix("play ") ? "800" : nil
        }
        let outcome = try await speaker.recover(mix)
        XCTAssertEqual(outcome, "as saved")
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)", "direct \(mix.uri)"], "the identical copy is skipped")
        XCTAssertEqual(speaker.log, ["first try: 800", "direct: ok"])
    }

    @MainActor
    func testTheOrderOfEveryFallbackWhenNothingWorks() async {
        let speaker = PretendSpeaker()
        speaker.refuses = [mix.uri: "800"]
        speaker.refusesTheRest = "714"
        speaker.favorites = [fresh]
        speaker.otherAccounts = [account40]
        do {
            _ = try await speaker.recover(mix)
            XCTFail("nothing played, so it should fail")
        } catch {
            XCTAssertEqual((error as? SonosError)?.upnpCode, "800", "the first error is the one reported")
        }
        XCTAssertEqual(speaker.asked, [
            "play \(mix.uri)",            // as saved
            "play \(fresh.uri)",          // 1. the copy in Sonos Favorites
            "play \(account40.uri)",      // 3. another account, the normal way
            "direct \(account40.uri)",    //    and directly
            "direct \(mix.uri)",          // 4. ours, directly
        ])
        XCTAssertEqual(speaker.log, ["first try: 800", "favorite copy: 714", "account sn=40: 714", "account sn=40 direct: 714", "direct: 800"])
    }

    @MainActor
    func testAnotherAccountPlayedDirectlyIsRemembered() async throws {
        let speaker = PretendSpeaker()
        // Everything the normal way is refused; directly works.
        speaker.onRequest = { request in
            speaker.refusesTheRest = request.hasPrefix("play ") ? "800" : nil
        }
        speaker.otherAccounts = [account40]
        let outcome = try await speaker.recover(mix)
        XCTAssertEqual(outcome, "other link \(account40.uri)")
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)", "play \(account40.uri)", "direct \(account40.uri)"])
        XCTAssertEqual(speaker.log, ["first try: 800", "account sn=40: 800", "account sn=40 direct: ok"])
    }

    @MainActor
    func testAnArtistLinkThatPlaysNothingCountsAsRefused() async {
        let speaker = PretendSpeaker()
        speaker.somethingStarted = false   // the speaker says yes to everything, then stays silent
        let artist = Listen(title: "Cafe Music", uri: "x-rincon-cpcontainer:10050044xyz?sid=284&flags=8300&sn=32",
                            metadata: "<upnp:class>object.container.person.musicArtist</upnp:class>", artURL: nil)
        XCTAssertTrue(artist.isArtist)
        do {
            _ = try await speaker.recover(artist)
            XCTFail("nothing played, so it should fail")
        } catch {
            guard case .nothingPlayed? = error as? SonosError else { return XCTFail("expected nothingPlayed, got \(error)") }
        }
        XCTAssertEqual(speaker.log.first, "first try: failed")
        XCTAssertEqual(speaker.log.last, "direct: nothing played")
        XCTAssertTrue(speaker.log.dropFirst().dropLast().allSatisfy { $0.hasPrefix("artist link ") && $0.hasSuffix(": nothing played") },
                      "each other artist link is tried in between: \(speaker.log)")
    }

    // MARK: A new tap cancelling one still running

    @MainActor
    func testATapThatArrivesDuringTheFirstTryStopsEverything() async {
        let speaker = PretendSpeaker()
        speaker.refusesTheRest = "800"
        speaker.favorites = [fresh]
        speaker.otherAccounts = [account40]
        let running = Task { @MainActor in try await speaker.recover(self.mix) }
        // The new tap cancels the play that's running, while the speaker is still answering it.
        speaker.onRequest = { _ in running.cancel() }
        do {
            _ = try await running.value
            XCTFail("a cancelled play shouldn't report success")
        } catch {
            XCTAssertTrue(error is CancellationError, "cancelled, not a play failure: \(error)")
        }
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)"], "no fallback is sent after the new tap")
        XCTAssertEqual(speaker.log, [], "and nothing is written for the play that was replaced")
    }

    @MainActor
    func testATapThatArrivesDuringAFallbackStopsTheRest() async {
        let speaker = PretendSpeaker()
        speaker.refusesTheRest = "800"
        speaker.favorites = [fresh]
        speaker.otherAccounts = [account40]
        let running = Task { @MainActor in try await speaker.recover(self.mix) }
        speaker.onRequest = { request in
            if request == "play \(self.fresh.uri)" { running.cancel() }   // during the first fallback
        }
        do {
            _ = try await running.value
            XCTFail("a cancelled play shouldn't report success")
        } catch {}
        XCTAssertEqual(speaker.asked, ["play \(mix.uri)", "play \(fresh.uri)"], "the remaining fallbacks are never sent")
    }
}
