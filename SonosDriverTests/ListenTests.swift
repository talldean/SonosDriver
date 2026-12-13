import XCTest
@testable import SonosDriver

final class ListenKindAndServiceTests: XCTestCase {
    func testStreamsAreStations() {
        for uri in ["x-sonosapi-stream:s24861?sid=254", "x-sonosapi-radio:abc", "x-rincon-mp3radio://x/y.mp3",
                    "x-sonosapi-hls:abc", "aac://x", "hls-radio://x"] {
            XCTAssertEqual(Listen.kind(for: uri), .station, uri)
        }
    }

    func testContainersArePlaylistsAndGoThroughTheQueue() {
        for uri in ["x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32", "x-rincon-playlist:RINCON_A#S://x",
                    "file:///jffs/settings/savedqueues.rsq#3"] {
            XCTAssertEqual(Listen.kind(for: uri), .playlist, uri)
            XCTAssertTrue(Listen(title: "P", uri: uri, metadata: "", artURL: nil).needsQueue, uri)
        }
        XCTAssertFalse(Fixture.station("s24861", "KEXP").needsQueue)
    }

    func testOtherURIs() {
        XCTAssertEqual(Listen.kind(for: "x-file-cifs://nas/music/song.mp3"), .other)
        XCTAssertEqual(Listen.kind(for: "x-rincon-queue:RINCON_A#0"), .other)
        XCTAssertEqual(Listen.kind(for: "x-sonosapi-audiobook:B0036S4B8E?sid=239&flags=8300&sn=3"), .playlist,
                       "an unfamiliar service link goes through the queue instead of being skipped")
    }

    func testSpotifyChannels() {
        // The link shape Sonos uses for a Spotify playlist; service 9 in the US, 12 elsewhere.
        // Not yet checked against Dean's own favorite.
        for sid in ["9", "12"] {
            let playlist = Listen(title: "Discover Weekly", uri: "x-rincon-cpcontainer:1006206cspotify%3aplaylist%3a37i9dQZEVXcABC?sid=\(sid)&flags=8300&sn=3", metadata: "", artURL: nil)
            XCTAssertEqual(playlist.service, SourceFilter.spotify.rawValue)
            XCTAssertEqual(playlist.kind, .playlist)
            XCTAssertTrue(playlist.needsQueue)
            XCTAssertEqual(SonosServices.name(ofURI: playlist.uri), "Spotify")
        }
        // A link with an unfamiliar service number is still recognized by the word in it.
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:1006206cspotify%3aplaylist%3a1?sid=3079&flags=8300&sn=3", metadata: "", hint: ""), "Spotify")
    }

    func testSpotifyError804GetsItsOwnAlert() {
        let spotify = Listen(title: "Feel Good Motown Mix", uri: "x-rincon-cpcontainer:1006206cspotify%3Aplaylist%3A37i9dQZF1EIcL6Zs0OKjpU?sid=12&flags=8300&sn=24", metadata: "", artURL: nil)
        let youTube = Listen(title: "Mix", uri: "x-rincon-cpcontainer:1006004cPL123?sid=284&flags=76&sn=32", metadata: "", artURL: nil)
        func refusal(_ code: String) -> SonosError {
            .badResponse(500, "<s:Envelope><s:Body><s:Fault><detail><UPnPError><errorCode>\(code)</errorCode></UPnPError></detail></s:Fault></s:Body></s:Envelope>")
        }
        XCTAssertTrue(AppModel.isSpotifyFreeRefusal(refusal("804"), for: spotify))
        XCTAssertFalse(AppModel.isSpotifyFreeRefusal(refusal("800"), for: spotify), "another error keeps the usual alert")
        XCTAssertFalse(AppModel.isSpotifyFreeRefusal(refusal("804"), for: youTube), "only Spotify")
    }

    func testPandoraStations() {
        // The link shape Sonos uses for a Pandora station (service 236).
        let station = Listen(title: "M83 Radio", uri: "x-sonosapi-radio:ST%3a1234567890?sid=236&flags=8300&sn=7", metadata: "", artURL: nil)
        XCTAssertEqual(station.service, SourceFilter.pandora.rawValue)
        XCTAssertEqual(station.kind, .station)
        XCTAssertFalse(station.needsQueue)
        XCTAssertTrue(station.learnsGenreFromArtists, "learns its genre from the artists it plays")
        XCTAssertEqual(SonosServices.name(ofURI: station.uri), "Pandora")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-radio:ST%3a1", metadata: "", hint: "Pandora"), "Pandora")
    }

    func testOnlyPandoraAndAmazonStationsAllowASkip() {
        XCTAssertTrue(SonosServices.stationAllowsSkip("x-sonosapi-radio:ST%3a1234567890?sid=236&flags=8300&sn=7"))
        XCTAssertTrue(SonosServices.stationAllowsSkip("x-sonosapi-radio:catalog%2fstations%2fA2ABC?sid=201&flags=8300&sn=5"), "Amazon Music")
        XCTAssertFalse(SonosServices.stationAllowsSkip("x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"), "TuneIn")
        XCTAssertFalse(SonosServices.stationAllowsSkip("x-sonosapi-radio:sonos%3aRADIO%3adp?sid=303&flags=8300&sn=4"), "Sonos Radio")
        XCTAssertFalse(SonosServices.stationAllowsSkip("x-rincon-queue:RINCON_X#0"), "a playlist has its own buttons")
    }

    func testAmazonMusicChannels() {
        // Link shapes Sonos uses for Amazon Music (service 201); not checked on a real account.
        let playlist = Listen(title: "Classic Rock Hits", uri: "x-rincon-cpcontainer:1006206ccatalog%2fplaylists%2fB07ABC%2f%23prime_playlist?sid=201&flags=8300&sn=5", metadata: "", artURL: nil)
        XCTAssertEqual(playlist.service, SourceFilter.amazonMusic.rawValue)
        XCTAssertEqual(playlist.kind, .playlist)
        XCTAssertTrue(playlist.needsQueue)
        let station = Listen(title: "Jazz Station", uri: "x-sonosapi-radio:catalog%2fstations%2fA2ABC?sid=201&flags=8300&sn=5", metadata: "", artURL: nil)
        XCTAssertEqual(station.service, "Amazon Music")
        XCTAssertEqual(station.kind, .station)
        let track = Listen(title: "Song", uri: "x-sonosapi-hls-static:catalog%2ftracks%2fB01ABC?sid=201&flags=0&sn=5", metadata: "", artURL: nil)
        XCTAssertEqual(track.service, "Amazon Music")
        XCTAssertTrue(track.learnsGenreFromArtists)
        XCTAssertEqual(SonosServices.name(ofURI: track.uri), "Amazon Music")
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:abc", metadata: "", hint: "Amazon Music"), "Amazon Music")
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:abc", metadata: "https://x.s3.amazonaws.com/a.jpg", hint: ""), "Other",
                       "artwork on amazonaws.com doesn't make it Amazon Music")
    }

    func testServiceFromSid() {
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-stream:s1234?sid=254&sn=0", metadata: "", hint: ""), "TuneIn")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-stream:s1234?sid=333&sn=26", metadata: "", hint: ""), "TuneIn")
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32", metadata: "", hint: ""),
                       "YouTube Music")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-radio:abc?sid=303&sn=1", metadata: "", hint: ""), "Sonos Radio")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-stream:s24861?sid=303&flags=8300&sn=4", metadata: "", hint: ""), "TuneIn",
                       "a TuneIn station the speaker rewrote to sid 303")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-hls:station%3as24861?sid=303&flags=8300&sn=4", metadata: "", hint: ""), "TuneIn",
                       "the HLS form of a rewritten TuneIn station")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-hls:sonos%3aRADIO%3ahiphop?sid=303&flags=8300&sn=4", metadata: "", hint: ""), "Sonos Radio")
    }

    func testServiceFromTextWhenNoKnownSid() {
        XCTAssertEqual(Listen.service(uri: "x-rincon-mp3radio://ice.somafm.com/groovesalad", metadata: "", hint: ""), "SomaFM")
        XCTAssertEqual(Listen.service(uri: "x-sonosapi-hls:abc?sid=37", metadata: "SiriusXM", hint: ""), "SiriusXM")
        XCTAssertEqual(Listen.service(uri: "aac://example", metadata: "", hint: ""), "Other")
        XCTAssertEqual(Listen.service(uri: "aac://example", metadata: "", hint: "Mixcloud"), "Mixcloud")
    }
}

final class TuneInTests: SandboxedTestCase {
    func testGuideIDFromTheDifferentURIForms() {
        XCTAssertEqual(TuneIn.guideID(in: "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"), "s24861")
        XCTAssertEqual(TuneIn.guideID(in: "x-sonosapi-stream:s24861?sid=333&flags=8224&sn=26"), "s24861")
        XCTAssertEqual(TuneIn.guideID(in: "x-sonosapi-hls:station%3as24861?sid=303"), "s24861")
        XCTAssertNil(TuneIn.guideID(in: "x-rincon-cpcontainer:1006004cabc?sid=284"))
        XCTAssertNil(TuneIn.guideID(in: "x-sonosapi-stream:s12?sid=254"), "guide IDs have at least 3 digits")
    }

    func testStationIsClassicTuneIn() {
        let station = TuneIn.station(guideID: "s24861", title: "Rock & Roll", subtitle: "Seattle", artURL: nil)
        XCTAssertEqual(station.uri, "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0")
        XCTAssertEqual(station.kind, .station)
        XCTAssertEqual(station.service, "TuneIn")
        XCTAssertTrue(station.metadata.contains("Rock &amp; Roll"), "title is XML-escaped in the metadata")
        XCTAssertTrue(station.metadata.contains("SA_RINCON65031_"))
    }

    func testNormalizedTurnsTuneInNewIntoClassic() {
        var pro = Listen(title: "KEXP", uri: "x-sonosapi-stream:s32500?sid=333&flags=8224&sn=26",
                         metadata: "<desc>SA_RINCON85255_X_#Svc85255-0-Token</desc>", artURL: nil)
        pro.isFavorite = true
        pro.genre = .rock
        let normal = TuneIn.normalized(pro)
        XCTAssertEqual(normal.uri, "x-sonosapi-stream:s32500?sid=254&flags=8224&sn=0")
        XCTAssertTrue(normal.isFavorite)
        XCTAssertEqual(normal.genre, .rock)
        XCTAssertEqual(TuneIn.proAccountSerial, "26", "learns the Pro account serial from the import")
    }

    func testNormalizedLeavesPlaylistsAlone() {
        let playlist = Fixture.playlist("abc", "Jazz Mix")
        XCTAssertEqual(TuneIn.normalized(playlist), playlist)
    }

    func testProVersion() {
        TuneIn.proAccountSerial = "7"
        let pro = TuneIn.proVersion(of: Fixture.station("s24861", "KEXP"))
        XCTAssertEqual(pro?.uri, "x-sonosapi-stream:s24861?sid=333&flags=8224&sn=7")
        XCTAssertEqual(pro?.metadata.contains("SA_RINCON85255_X_#Svc85255-0-Token"), true)
        XCTAssertNil(TuneIn.proVersion(of: Fixture.playlist("abc", "Mix")))
    }

    func testDiscontinuedServices() {
        let gpm = Listen(title: "Morning Indie Boogie", uri: "x-sonosapi-radio:abc?sid=151&sn=1", metadata: "",
                         artURL: nil, serviceHint: "Google Play Music Station")
        XCTAssertEqual(gpm.service, "Google Play Music (discontinued)")
        XCTAssertTrue(gpm.isDiscontinued)
        XCTAssertEqual(Listen.cleanService("Google Play Music Station"), "Google Play Music (discontinued)")
        XCTAssertEqual(Listen.cleanService("YouTube Music"), "YouTube Music")
        XCTAssertFalse(Fixture.playlist("a", "A").isDiscontinued)
    }

    func testArtistsFromTitle() {
        XCTAssertEqual(Listen.artists(inTitle: "Sam Feldt - Winterdromen (Mixtape)"), ["Sam Feldt"])
        XCTAssertEqual(Listen.artists(inTitle: "Bob Moses & RÜFÜS DU SOL - Live Set"), ["Bob Moses", "RÜFÜS DU SOL"])
        XCTAssertEqual(Listen.artists(inTitle: "Fred again.. x Skrillex – Rumble"), ["Fred again..", "Skrillex"])
        XCTAssertEqual(Listen.artists(inTitle: "Rinse FM Podcast"), [])
    }

    func testWhichChannelsLearnGenreFromArtists() {
        let soundCloud = Listen(title: "Sam Feldt - Winterdromen", uri: "x-sonos-http:track%3a1.mp3?sid=160&flags=8224&sn=5", metadata: "", artURL: nil)
        XCTAssertTrue(soundCloud.learnsGenreFromArtists)
        XCTAssertTrue(Fixture.playlist("abc", "Mix").learnsGenreFromArtists, "YouTube Music playlists")
        XCTAssertFalse(Fixture.station("s24861", "KEXP").learnsGenreFromArtists, "TuneIn has its own genres")
    }

    func testOneVoteIsEnoughForASingleTrack() {
        XCTAssertNil(ArtistGenres.winner(of: [.electronic: 1]))
        XCTAssertEqual(ArtistGenres.winner(of: [.electronic: 1], minimumVotes: 1), .electronic)
    }

    func testSonosRadioIsAStationSource() {
        let station = Listen(title: "Sonos Presents: Hip-Hop", uri: "x-sonosapi-radio:sonos%3aRADIO%3ahiphop?sid=303&flags=8300&sn=4", metadata: "", artURL: nil)
        XCTAssertEqual(station.kind, .station, "station-style controls")
        XCTAssertEqual(station.service, SourceFilter.sonosRadio.rawValue)
        XCTAssertTrue(station.learnsGenreFromArtists, "learns from what it plays")
        XCTAssertEqual(station.effectiveGenre, .hipHop, "the name is the starting point")
        XCTAssertFalse(Fixture.station("s24861", "KEXP").learnsGenreFromArtists, "TuneIn has its own genres")
    }

    func testAudibleBookLinks() {
        XCTAssertTrue(Listen.isAudibleBook("x-rincon-cpcontainer:101340c8reftitle%3aB004G7VN04_com?sid=239&flags=16584&sn=13"))
        XCTAssertFalse(Listen.isAudibleBook("x-sonosapi-hls-static:refchapter%3aB004G7VN04_1?sid=239&flags=24616&sn=13"), "a chapter, not the book")
        XCTAssertFalse(Listen.isAudibleBook("x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32"))
    }

    func testSoundCloudTrackIsAPlayableChannel() {
        let mix = Listen(title: "Rinse FM Podcast", uri: "x-sonos-http:track%3a123456.mp3?sid=160&flags=8224&sn=5",
                         metadata: "", artURL: nil)
        XCTAssertEqual(mix.kind, .playlist)
        XCTAssertTrue(mix.needsQueue)
        XCTAssertEqual(mix.service, "SoundCloud")
    }

    func testChannelSearchMatchesNameSourceAndGenre() {
        let kexp = Fixture.station("s1", "KEXP", genre: .rock, favorite: false)
        let mix = Fixture.playlist("m", "Jazz Mix", genre: .jazz, favorite: true)
        let all = [kexp, mix]
        let genre: (Listen) -> Genre = { $0.effectiveGenre }
        XCTAssertEqual(ChannelSearchView.matches(for: "kex", in: all, genre: genre).map(\.title), ["KEXP"])
        XCTAssertEqual(ChannelSearchView.matches(for: "youtube jazz", in: all, genre: genre).map(\.title), ["Jazz Mix"])
        XCTAssertEqual(ChannelSearchView.matches(for: "rock", in: all, genre: genre).map(\.title), ["KEXP"])
        XCTAssertEqual(ChannelSearchView.matches(for: "", in: all, genre: genre).map(\.title), ["Jazz Mix", "KEXP"],
                       "favorites first")
    }

    func testTheAccountTokenNamesTheServiceWhenTheLinkHasNoServiceID() {
        XCTAssertEqual(Listen.serviceID(inToken: "<desc>SA_RINCON72711_X_#Svc72711-0-Token</desc>"), "284")
        XCTAssertEqual(Listen.serviceID(inToken: "SA_RINCON65031_"), "254")
        XCTAssertNil(Listen.serviceID(inToken: "<dc:title>No token here</dc:title>"))
        let details = "<item><dc:title>Pandora's Box</dc:title><desc>SA_RINCON72711_X_#Svc72711-0-Token</desc></item>"
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:1006004cabc", metadata: details, hint: ""), "YouTube Music")
    }

    func testABareKindFromSonosDoesNotBecomeTheSource() {
        let link = "x-rincon-cpcontainer:10052064spotify%3aartist%3a4tZwfgrHOc3mvqYlEYSvVi?sid=4242&flags=8300&sn=3"
        XCTAssertEqual(Listen.service(uri: link, metadata: "", hint: "Artist"), "Spotify")
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:1006206cplaylist%3apl.1?sid=204&flags=8300&sn=3",
                                      metadata: "<dc:title>Spotify\nWrapped</dc:title>", hint: "Apple Music"), "Apple Music")
        XCTAssertEqual(Listen.service(uri: "x-rincon-cpcontainer:1006206cplaylist%3apl.1?sid=204", metadata: "", hint: ""), "Other")
    }
}
