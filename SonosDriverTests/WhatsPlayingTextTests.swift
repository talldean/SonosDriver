import XCTest
@testable import SonosDriver

/// The "what's playing" text in the app and the widget (TODO: playlist vs radio titles, junk
/// station names), worked out from the speaker's replies. The replies here are shaped like
/// the ones a speaker sends, with made-up IDs.
private enum Reply {
    static let open = #"<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" "#
        + #"xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" "#
        + #"xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">"#

    /// One item of metadata; fields left out aren't sent at all.
    static func didl(title: String? = nil, creator: String? = nil, album: String? = nil, stream: String? = nil) -> String {
        var inner = ""
        if let title { inner += "<dc:title>\(title.xmlEscaped)</dc:title>" }
        if let creator { inner += "<dc:creator>\(creator.xmlEscaped)</dc:creator>" }
        if let album { inner += "<upnp:album>\(album.xmlEscaped)</upnp:album>" }
        if let stream { inner += "<r:streamContent>\(stream.xmlEscaped)</r:streamContent>" }
        return open + #"<item id="-1" parentID="-1" restricted="true">"# + inner + "</item></DIDL-Lite>"
    }

    static let queue = "x-rincon-queue:RINCON_000000000000001400#0"
    static let youTubeTrack = "x-sonosapi-hls-static:ABCDEFG1234?sid=284&flags=8&sn=32"
    static let station = "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"
    static let pandoraStation = "x-sonosapi-radio:ST%3a1234567890?sid=236&flags=8300&sn=7"

    /// A Pandora station: radio to the speaker, but every song comes with its title, artist and album.
    static func pandora(name: String? = "Buttrock Pandora", trackTitle: String? = "Money", creator: String? = "Pink Floyd",
                        album: String? = "The Best of Pink Floyd") -> (position: [String: String], media: [String: String]) {
        var media = ["CurrentURI": pandoraStation, "NrTracks": "1"]
        if let name { media["CurrentURIMetaData"] = didl(title: name) }
        return (["TrackURI": "x-sonosapi-hls-static:TR%3a987?sid=236&flags=8&sn=7",
                 "TrackMetaData": didl(title: trackTitle, creator: creator, album: album)], media)
    }

    /// A YouTube Music playlist playing from the queue.
    static func playlist(title: String = "Come Together", creator: String? = "The Beatles", album: String? = "Abbey Road")
        -> (position: [String: String], media: [String: String]) {
        (["TrackURI": youTubeTrack, "TrackMetaData": didl(title: title, creator: creator, album: album)],
         ["CurrentURI": queue, "NrTracks": "42"])
    }

    /// A radio station: its name comes with the station, the track fields are whatever it sends.
    static func radio(name: String?, trackTitle: String? = nil, creator: String? = nil, album: String? = nil, stream: String? = nil)
        -> (position: [String: String], media: [String: String]) {
        var media = ["CurrentURI": station, "NrTracks": "1"]
        if let name { media["CurrentURIMetaData"] = didl(title: name) }
        return (["TrackURI": station, "TrackMetaData": didl(title: trackTitle, creator: creator, album: album, stream: stream)], media)
    }
}

// MARK: The app (Now Playing bar and Lock Screen)

final class AppWhatsPlayingTests: XCTestCase {
    private func describe(_ reply: (position: [String: String], media: [String: String]), state: String = "PLAYING") -> NowPlaying {
        SonosController.describe(transport: ["CurrentTransportState": state], position: reply.position, media: reply.media,
                                 playMode: "NORMAL", host: "192.168.1.20")
    }

    func testPandoraShowsTheSongWithTheStationBelow() {
        let np = describe(Reply.pandora())
        XCTAssertEqual(np.title, "Money")
        XCTAssertEqual(np.artist, "Pink Floyd")
        XCTAssertEqual(np.station, "Buttrock Pandora")
        XCTAssertTrue(np.isStation, "still a station: no repeat or shuffle, forward skip only")
    }

    func testAmazonMusicStationsShowTheSongToo() {
        // 2.41 (Dean): Amazon Music showed only the station or playlist name.
        var reply = Reply.pandora(name: "Classic Rock Hits")
        reply.media["CurrentURI"] = "x-sonosapi-radio:catalog%2fstations%2fA2ABC?sid=201&flags=8300&sn=5"
        reply.position["TrackURI"] = "x-sonosapi-hls-static:catalog%2ftracks%2fB01ABC?sid=201&flags=0&sn=5"
        let np = describe(reply)
        XCTAssertEqual(np.title, "Money")
        XCTAssertEqual(np.artist, "Pink Floyd")
        XCTAssertEqual(np.station, "Classic Rock Hits")

        var widget = WidgetNowPlaying()
        widget.setText(position: reply.position, media: reply.media, room: "Office")
        XCTAssertEqual(widget.title, "Money")
        XCTAssertEqual(widget.subtitle, "Classic Rock Hits")
        XCTAssertTrue(widget.canSkipForward)
    }

    func testPandoraWithNoSongYetShowsTheStation() {
        let np = describe(Reply.pandora(trackTitle: nil, creator: nil, album: nil))
        XCTAssertEqual(np.title, "Buttrock Pandora")
        XCTAssertEqual(np.station, "")
    }

    func testOtherStationsKeepTheirNameOnTop() {
        let np = describe(Reply.radio(name: "KEXP", trackTitle: "Money", creator: "Pink Floyd"))
        XCTAssertEqual(np.title, "KEXP")
        XCTAssertEqual(np.station, "")
    }

    func testTheWidgetShowsPandoraTheSameWay() {
        var widget = WidgetNowPlaying()
        let reply = Reply.pandora()
        widget.setText(position: reply.position, media: reply.media, room: "Office")
        XCTAssertEqual(widget.title, "Money")
        XCTAssertEqual(widget.subtitle, "Buttrock Pandora")
        XCTAssertTrue(widget.canSkipForward)
        XCTAssertFalse(widget.isQueue)
    }

    func testAPlaylistShowsTheTrackItsArtistAndAlbum() {
        let np = describe(Reply.playlist())
        XCTAssertEqual(np.title, "Come Together")
        XCTAssertEqual(np.artist, "The Beatles")
        XCTAssertEqual(np.album, "Abbey Road")
        XCTAssertTrue(np.isQueue)
        XCTAssertFalse(np.isStation)
        XCTAssertTrue(np.isPlaying)
        XCTAssertEqual(np.trackCount, 42)
        XCTAssertEqual(np.trackURI, Reply.youTubeTrack, "kept, since it says which service the queue is from")
    }

    func testAPlaylistTrackWithNoArtistLeavesThatLineEmpty() {
        let np = describe(Reply.playlist(creator: nil, album: nil))
        XCTAssertEqual(np.title, "Come Together")
        XCTAssertEqual(np.artist, "")
        XCTAssertEqual(np.album, "")
    }

    func testAStationShowsItsNameWithTheSongBelow() {
        let np = describe(Reply.radio(name: "KEXP 90.3", trackTitle: "kexp128.mp3", stream: "The Beatles - Come Together"))
        XCTAssertTrue(np.isStation)
        XCTAssertEqual(np.title, "KEXP 90.3", "the station's name, never the song")
        XCTAssertEqual(np.artist, "The Beatles - Come Together")
        XCTAssertEqual(np.album, "")
    }

    func testAStationsSongCanComeFromTheTrackFields() {
        let np = describe(Reply.radio(name: "KEXP 90.3", trackTitle: "Come Together", creator: "The Beatles"))
        XCTAssertEqual(np.title, "KEXP 90.3")
        XCTAssertEqual(np.artist, "The Beatles - Come Together")
    }

    func testJunkInAStationsSongLineIsLeftOut() {
        // A promo ID, a "connecting" placeholder, and a stream link: none of them is a song.
        for junk in ["bump_sonic_promo", "ZPSTR_CONNECTING", "http://stream.example.com/live"] {
            let np = describe(Reply.radio(name: "KEXP 90.3", stream: junk))
            XCTAssertEqual(np.title, "KEXP 90.3", junk)
            XCTAssertEqual(np.artist, "", junk)
        }
    }

    func testAStationWithNoUsableNameIsCalledRadio() {
        XCTAssertEqual(describe(Reply.radio(name: nil, trackTitle: "wrct-hi.mp3")).title, "Radio", "a file name isn't a name")
        XCTAssertEqual(describe(Reply.radio(name: "x-sonosapi-stream:s24861?sid=254", trackTitle: "bump_sonic_promo")).title, "Radio")
    }

    func testAStationFallsBackToTheTrackOrAlbumForItsName() {
        XCTAssertEqual(describe(Reply.radio(name: nil, trackTitle: "WRCT 88.3")).title, "WRCT 88.3")
        XCTAssertEqual(describe(Reply.radio(name: nil, trackTitle: "wrct-hi.mp3", album: "WRCT Pittsburgh")).title, "WRCT Pittsburgh")
    }

    func testAStationsNameIsNotRepeatedAsItsSong() {
        let np = describe(Reply.radio(name: "KEXP 90.3", stream: "KEXP 90.3"))
        XCTAssertEqual(np.artist, "")
    }

    func testNothingLoadedHasNoTitle() {
        let np = describe((position: [:], media: [:]), state: "STOPPED")
        XCTAssertEqual(np.title, "")
        XCTAssertFalse(np.isPlaying)
        XCTAssertFalse(np.isQueue)
    }

    func testPausedIsNotPlaying() {
        XCTAssertFalse(describe(Reply.playlist(), state: "PAUSED_PLAYBACK").isPlaying)
        XCTAssertTrue(describe(Reply.playlist(), state: "TRANSITIONING").isPlaying, "about to play counts as playing")
    }
}

// MARK: The Home Screen widget

final class WidgetWhatsPlayingTests: SandboxedTestCase {
    private func widget(_ reply: (position: [String: String], media: [String: String]), room: String = "Office") -> WidgetNowPlaying {
        var np = WidgetNowPlaying(host: "192.168.1.20")
        np.setText(position: reply.position, media: reply.media, room: room)
        return np
    }

    func testAPlaylistShowsTheTrackWithItsServiceBelow() {
        let np = widget(Reply.playlist())
        XCTAssertTrue(np.isQueue)
        XCTAssertEqual(np.title, "Come Together")
        XCTAssertEqual(np.subtitle, "YouTube Music", "the service, when the app hasn't said which Channel it is")
    }

    func testAPlaylistTheAppStartedShowsItsChannelName() {
        ChannelMemory.remember(title: "Morning Mix", service: "YouTube Music", room: "Office")
        XCTAssertEqual(widget(Reply.playlist()).subtitle, "Morning Mix")
        XCTAssertEqual(widget(Reply.playlist(), room: "Kitchen").subtitle, "YouTube Music", "another room's Channel doesn't count")
    }

    func testAChannelFromAnotherServiceIsNotShown() {
        // The app started a SoundCloud Channel, then something else filled the queue from YouTube Music.
        ChannelMemory.remember(title: "Late Night Set", service: "SoundCloud", room: "Office")
        XCTAssertEqual(widget(Reply.playlist()).subtitle, "YouTube Music")
    }

    func testAnEmptyQueueSaysNothingPlaying() {
        let np = widget((position: [:], media: ["CurrentURI": Reply.queue]))
        XCTAssertEqual(np.title, "Nothing playing")
    }

    // Under a station's name the widget shows the service, like the app and the Lock Screen
    // (Dean, 2.42). It showed the current song before.

    func testAStationShowsItsNameWithTheServiceBelow() {
        let np = widget(Reply.radio(name: "KEXP 90.3", trackTitle: "x-sonosapi-stream:s24861?sid=254", stream: "The Beatles - Come Together"))
        XCTAssertFalse(np.isQueue)
        XCTAssertEqual(np.title, "KEXP 90.3")
        XCTAssertEqual(np.subtitle, "TuneIn Radio")
    }

    func testAStationWithNoSongShowsTheServiceToo() {
        XCTAssertEqual(widget(Reply.radio(name: "KEXP 90.3")).subtitle, "TuneIn Radio")
        XCTAssertEqual(widget(Reply.radio(name: "KEXP 90.3", stream: "ZPSTR_CONNECTING")).subtitle, "TuneIn Radio")
    }

    func testAStationTheAppStartedKeepsItsServiceWhenTheSpeakerRewritesTheLink() {
        // The app started a TuneIn station; the speaker reports it back under Sonos Radio's number.
        ChannelMemory.remember(title: "KEXP", service: "TuneIn", room: "Den", uri: Reply.station)
        var reply = Reply.radio(name: "KEXP 90.3")
        reply.media["CurrentURI"] = "x-sonosapi-stream:s24861?sid=303&flags=8224&sn=4"
        XCTAssertEqual(widget(reply, room: "Den").subtitle, "TuneIn Radio")
        XCTAssertEqual(widget(reply, room: "Attic").subtitle, "Sonos Radio", "no memory for this room: go by the link")
        // A different station in the same room goes by its own link.
        reply.media["CurrentURI"] = "x-sonosapi-stream:s99999?sid=303&flags=8224&sn=4"
        XCTAssertEqual(widget(reply, room: "Den").subtitle, "Sonos Radio")
    }

    func testStationIDsIgnoreTheServiceNumbers() {
        XCTAssertEqual(ChannelMemory.stationID(in: "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"), "s24861")
        XCTAssertEqual(ChannelMemory.stationID(in: "x-sonosapi-radio:ST%3a123?sid=236"), "st:123")
        XCTAssertNil(ChannelMemory.stationID(in: "nothing"))
    }

    func testAStationWithOnlyLinksForNamesIsCalledRadio() {
        let np = widget(Reply.radio(name: "x-sonosapi-stream:s24861?sid=254", trackTitle: "http://stream.example.com/live"))
        XCTAssertEqual(np.title, "Radio")
    }

    // The widget matches the app (Dean, 1.81): the same junk filter, and the same words when
    // nothing is loaded.

    func testTheWidgetLeavesOutTheSameJunkAsTheApp() {
        XCTAssertEqual(widget(Reply.radio(name: nil, trackTitle: "wrct-hi.mp3")).title, "Radio", "a file name isn't a name")
        XCTAssertEqual(widget(Reply.radio(name: nil, trackTitle: "wrct-hi.mp3", album: "WRCT Pittsburgh")).title, "WRCT Pittsburgh")
        let promo = widget(Reply.radio(name: "KEXP 90.3", stream: "bump_sonic_promo"))
        XCTAssertEqual(promo.title, "KEXP 90.3")
        XCTAssertEqual(promo.subtitle, "TuneIn Radio", "the service, never a promo ID")
        XCTAssertEqual(widget(Reply.radio(name: "KEXP 90.3", trackTitle: "Come Together", creator: "The Beatles")).subtitle,
                       "TuneIn Radio", "the service, as in the app")
    }

    func testTheWidgetSaysNothingPlayingWhenNothingIsLoaded() {
        let np = widget((position: [:], media: [:]))
        XCTAssertEqual(np.title, "Nothing playing")
        XCTAssertEqual(np.subtitle, "")
    }

    func testTheAppAndWidgetAgreeOnJunkyStations() {
        let replies = [
            Reply.radio(name: nil, trackTitle: "wrct-hi.mp3"),
            Reply.radio(name: "KEXP 90.3", stream: "bump_sonic_promo"),
            Reply.radio(name: "x-sonosapi-stream:s24861?sid=254", trackTitle: "ZPSTR_CONNECTING"),
            Reply.radio(name: "KEXP 90.3", trackTitle: "kexp128.mp3", stream: "The Beatles - Come Together"),
        ]
        for reply in replies {
            let app = SonosController.describe(transport: [:], position: reply.position, media: reply.media, playMode: "", host: "192.168.1.20")
            XCTAssertEqual(widget(reply).title, app.title)
            XCTAssertEqual(widget(reply).subtitle, "TuneIn Radio")
        }
    }

    func testTheAppAndWidgetAgreeOnAPlaylistAndAStation() {
        let playlist = Reply.playlist()
        let app = SonosController.describe(transport: [:], position: playlist.position, media: playlist.media, playMode: "", host: "192.168.1.20")
        XCTAssertEqual(widget(playlist).title, app.title)
        let station = Reply.radio(name: "KEXP 90.3", stream: "The Beatles - Come Together")
        let appStation = SonosController.describe(transport: [:], position: station.position, media: station.media, playMode: "", host: "192.168.1.20")
        XCTAssertEqual(widget(station).title, appStation.title)
        XCTAssertEqual(widget(station).subtitle, "TuneIn Radio")
    }
}
