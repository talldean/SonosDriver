# Sonos Driver

**Stable: 1.16** (code commit `645c08d`, Dec 11, 2026). Good enough to use day to day; return here if a later build misbehaves.

A personal iOS app (SwiftUI, iOS 17+) that controls the Sonos speakers on your home Wi‑Fi directly, with no cloud account. It is built favorites-first: open it, tap a favorite, music plays.

## What v0.2 does

The app is built around **listens**: a radio station or a playlist, treated the same way. A TuneIn station and a YouTube Music playlist are both one tap.

- **Home screen**: Suggested Listens, New Channels, Recent Plays, Favorite Stations, Favorite Playlists. New Channels shows up to five favorites added in the last 48 hours that you haven't played yet (playing one long enough to land in Recent takes it out); it's hidden when empty. Clear and Reload doesn't count as adding.
- **Shuffle Favorites**: the shuffle button at the right of the Favorites heading puts the channels in each Favorites row in a random order and lights up, with the cards lifting and sliding into their new places. Tap it again to go back to the normal order. Each time you turn it on you get a new order.
- **Suggested** learns from your history: what you play at this time of day, on weekdays vs weekends, weighted toward the last month. On day one it shows your favorites.
- **Genres**: Suggested has genre chips (Right Now, Jazz, Rock, Electronic, …) showing only genres you have something in. Favorite Playlists are grouped into a row per genre; Favorite Stations stay one flat list for flipping. Genre is guessed from the title and description, and you can change it with a long-press → Genre.
- **Adding things** (the + menu):
  - *Add New From Sonos Favorites*: adds anything in Sonos Favorites that isn't here yet. The app does not depend on Sonos Favorites after that.
  - *Find a TuneIn Channel*: searches TuneIn's public directory, then play or heart a station.
  - *Save What's Playing*: saves the current room's station as a favorite.
- **Station flipping**: while a station is playing, Next/Previous (or a swipe on the now-playing bar) jump to your next/previous favorite station, like car radio presets. On a playlist they skip tracks as usual. A play only counts toward Suggested after a minute, so skipped stations don't skew it.
- Long-press any tile for **Add/Remove Favorite**, **Play in…** another room, or **Remove**.
- **Finds your system automatically** with Bonjour (`_sonos._tcp`), or you can type a speaker IP in Settings.
- **Now playing bar** with art, title/artist (radio shows the current song plus station), previous/play/pause/next, and group volume with mute.
- **Repeat**: while a playlist is playing, a repeat button sits at the top right of the now playing bar. Tap it to have Sonos play the whole playlist again when it ends (it lights up); tap again to stop. Shuffle is left as it was. It's hidden for radio and Audible books, and shows the speaker's current setting, even one set in the Sonos app. The Lock Screen and Dynamic Island have the same button.
- **Rooms**: pick which room or group you control, and toggle other rooms into or out of the group.

Your library and play history live on the phone (`library.json` in the app's Documents folder).

### Known gaps (being tested on the real speakers)

- YouTube Music search and browse inside the app: Google may block third-party access to its Sonos music API.
- Saving a YouTube Music playlist while it plays: Sonos reports a playlist as "the queue", so the original playlist ID has to be recovered another way.

## Run it

1. Install **Xcode 16 or newer** from the Mac App Store.
2. Open `SonosDriver.xcodeproj`.
3. Select the **SonosDriver** target → *Signing & Capabilities* → choose your Team (a free Apple ID works; the app then needs re-installing every 7 days). Change the bundle ID if Xcode asks.
4. Plug in your iPhone (enable Developer Mode on it), pick it as the run destination, press ▶.
5. On first launch, allow **Local Network** access. If you said no, turn it on in iOS Settings → Sonos Driver.

The iOS Simulator can also reach your speakers when the Mac is on the same network.

## How it works

Sonos speakers expose UPnP/SOAP services on port 1400:

| Need | Service / action |
|---|---|
| Rooms and groups | `ZoneGroupTopology#GetZoneGroupState` |
| Play / pause / skip | `AVTransport#Play`, `Pause`, `Next`, `Previous` (sent to the group coordinator) |
| Now playing | `AVTransport#GetTransportInfo`, `GetPositionInfo`, `GetMediaInfo` |
| Volume | `GroupRenderingControl#SetGroupVolume`, `SetGroupMute` |
| Import Sonos Favorites | `ContentDirectory#Browse` on `FV:2` |
| TuneIn station by ID | `SetAVTransportURI x-sonosapi-stream:s12345?sid=…` |
| Play a favorite | streams: `SetAVTransportURI`; playlists: `AddURIToQueue` then play the queue |
| Grouping | `SetAVTransportURI x-rincon:<coordinator>`, `BecomeCoordinatorOfStandaloneGroup` |

Code layout:

- `SonosDriver/Sonos/` – SOAP client, XML/DIDL parsing, Bonjour discovery, commands
- `SonosDriver/Store/` – `AppModel` (state, polling every 2 s), `Listen` + `TuneIn` (stations/playlists, TuneIn search), `LibraryStore` (favorites, history, suggestions)
- `SonosDriver/Views/` – SwiftUI screens

The project uses Xcode 16 folder-synced groups, so new files dropped into `SonosDriver/` are picked up automatically.

## TODO

Kept current with every change: done items come off, new ones go on.

1. Spotify/Apple Music: integrate other popular sources.
2. Deal with large numbers of sources in the UI filter; it won't scale.
3. Make sure this works on someone else's Sonos system, not just mine.
4. Improve Suggestions; why these?  Weather, time of day, location, device?
5. Lock Screen: consider a push server to smoothly update.
6. Explore: section for novel channels not in Favorites
7. Landscape mode on a phone
8. iPad: portrait and landscape
9. Audible Import: can we do better?
10. Soul Jazz, Anjuna: show playlist and track names in the title
11. Youtube Music: can I import favorites from there somehow?
12. Widgets: see if paid dev account can do better for play/lag/widget start.
13. Larger widget that enables room selection?
14. Siri and Shortcuts: "Hey Siri, play jazz in the kitchen," plus a Shortcut for a morning routine.
15. Alarms and sleep timer: wake up to a Channel and fade out at night.
16. Grouping presets: save room groups like "Downstairs" or "Whole house" and pick one with a single tap.
17. Apple Watch / CarPlay: quick play and pause from the wrist, or hand off on arriving home.
18. Backup and sync: Favorites in iCloud so they survive a reinstall and show up on the iPad.
19. Error states: clear messages for speakers offline, an expired session, or a phone that isn't on home Wi-Fi.
20. Look at app groups with paid accounts to join widgets to main app more smoothly.
21. Report a bug functionality/feedback somewhere.

## How Audible is different

Audible books don't work like the other sources:

- **Not in the speakers' favorites.** The Sonos favorites list on the speakers leaves Audible books out (only Sonos's cloud keeps them), so "Add New From Sonos Favorites" can't import them.
- **Added when played.** While SonosDriver is open, any Audible book playing in the Sonos app is saved as a favorite Channel automatically, with a short "Added" message. A book you remove stays removed.
- **Always Audiobooks.** Books go in the Audiobooks genre unless you pick another one.
- **Played directly.** Books start straight away instead of going through the queue, and Audible keeps your place, so a book picks up where you left off.

## How genres are picked

In order: the genre you set (long-press a channel); for TuneIn stations, TuneIn's own genre for the station; for channels from services with no genres of their own (YouTube Music, SoundCloud, Sonos Radio, and any added later; radio stations instead count the genre of each song's artist while they play, and once one genre has at least 5 songs and 40% of them it becomes the station's genre, re-decided as more songs are heard), the genre most of its artists share (looked up once, the first time it plays, through Apple's public iTunes Search API, then MusicBrainz, then Wikidata when Apple doesn't know the artist; they only receive artist names; a single track also uses the artist before the dash in its title, like "Sam Feldt - Winterdromen"); otherwise keywords in the name or description (whole words; if they point to more than one genre, Mixed); otherwise Mixed.

## Lock Screen and Dynamic Island

While something plays, the app shows a Live Activity with the same controls as the Now Playing bar: channel and track skip, play/pause, mute, and volume - / +, plus buttons at the top right: repeat (playlists only, lit when on), refresh (re-reads the speakers now) and open the app. It's built by the SonosDriverWidgets extension (code shared with the app is in `Shared/`).

It updates while the app is open, after you press one of its buttons (iOS wakes the app briefly to run it), and whenever iOS gives the app background refresh time (iOS picks when; often every 15 minutes to a few hours). Changes made elsewhere, such as a new track in a playlist or the Sonos app, show up at the next of those, or when you tap refresh. Live updates while the app is asleep would need a push server. It works with a free Personal Team; no App Group or paid account is needed.

## Home Screen widget

A Now Playing widget in small and medium sizes: cover art, what's playing, the room, play/pause, track skip and repeat for playlists, and (medium) next/previous Channel plus the Lock Screen's refresh and open-the-app buttons at the top right, and volume: mute, − and + (5 at a time) around a level bar, since widgets can't hold a slider. Long-press it and choose Edit Widget to pin it to a room. Left empty, it sticks to the group it showed last, even when paused, and only switches when another group starts playing (for example, when you start something in another room from the app). It can't see which room the app has selected, so picking a different room in the app without playing anything there doesn't move it.

There's no App Group on a free Personal Team, so the widget can't read the app's data. It finds the speakers itself and asks them what's playing, and its play/pause, skip and repeat buttons go straight to the speaker. Next/previous Channel need your library, so those wake the app like the Lock Screen buttons do. Play and pause go straight to the speaker from the widget. Only the app can start the Lock Screen controls, so after starting music from the widget they appear the next time the app runs. (Routing play through the app to start them opened the app instead and didn't play, so that was dropped.) iOS refreshes the widget after you tap a button, when the app sees something new playing, and otherwise about every 15 minutes or more.

### Button feedback

On the Lock Screen and the widget, play/pause, repeat, mute and volume change their look the moment you tap them. About 8 seconds later they're checked against the speakers and corrected if needed (speakers can take a few seconds to report a change). Skips can't be predicted, so those update once the speakers answer.

## Ideas for next versions

- Home Screen widget and Siri / Shortcuts actions ("Play Jazz in the Kitchen")
- Your own collections and tags on top of Sonos favorites
- Time-of-day suggestions (morning radio, evening playlist)
- Alarms and sleep timer

## Put it on your iPhone

```
./deploy.sh
```

Pulls the latest from GitHub, builds for your connected (cable or Wi-Fi) iPhone, installs it and launches it. Pass a device name to pick one (`./deploy.sh "Dean's iPhone"`), or `--list` to see devices.
