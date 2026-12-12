# Sonos Driver

**Stable: 1.16** (code commit `645c08d`, Dec 11, 2026). First good-enough version to daily drive.

This is a personal iOS app (SwiftUI, iOS 17+) that controls the Sonos speakers on your home Wi‑Fi directly, with no cloud account. It is built for more control of your favorites; loading them from the Sonos, automatically categorizing into genres, while making suggestions-of-favorites based on whatever data it can find.  

If you don't like a single flat list of favorites sorted by when you favorited them, this is probably worth a try.

## What It Does

- **Home screen**: Suggested Listens, New Channels, Recent Plays, Favorite Stations, Favorite Playlists. Show your existing favorites in large categories.
- **Suggested** learns from your history: what you play at this time of day, on weekdays vs weekends, weighted toward the last month.
- **Genres**: split your music into roughly 12 categories, so it's easier to look for what you want right now, and when you fast forward to the next channel, you get something from the same genre, not something utterly random.  Genres are guessed from a variety of sources, and you can manually update when those miss.
- **Lock Screen and Widgets** get the same controls without needing to open the app.
- **Backup** (Settings › Backup): Back Up to Files saves channels, genres, play history, presets and settings as one JSON file (pick iCloud Drive to keep it safe); Restore From Backup merges it back in without deleting anything, after a reinstall or on another iPhone or iPad.
- **Grouping presets**: in Rooms, group speakers, then Save as Preset with a name like "Downstairs" (from the group's own screen, or at the top of Rooms for the group you're controlling). Pressing Done after building a group makes it the one you control. Tap a preset at the top of Rooms to regroup; whatever is playing moves with it, and nothing starts if nothing was playing. Long-press a preset to rename or delete it. Presets can overlap ("Upstairs", "Downstairs", and "Everywhere" with both); switching between them pulls rooms in from wherever they are, and rooms outside the new preset are dropped from the group but otherwise left alone. The active preset is highlighted. Rooms has three parts: Presets (chips), Current Groups (rooms grouped right now), and Speakers (every speaker, always, including ones inside a group, so any of them can start a new group from its speaker icon). When the speakers you're controlling are exactly a preset's rooms, the app and Lock Screen call the group by the preset's name ("Downstairs" instead of "Kitchen + 2"). The Home Screen widget can't see presets (no App Group), so it keeps "Kitchen + 2". Presets save rooms only; Settings › Volume › Max volume when joining a group (a slider, default 40; all the way up means no limit) turns a newly joined speaker down if it's louder.
- **Max volume for this app** (Settings › Volume, default no limit): no speaker is set above it from the app or the Lock Screen, and anything louder (raised from the widget or the Sonos app) is turned down within about 30 seconds while the app is open. The join cap can't be above it. The widget can't see this setting (no App Group); the Sonos app's own per-room Volume Limit is the way to enforce it everywhere.

### Known Gaps

- YouTube Music limits some functionality to the official Sonos app; if you want to look for new favorites, go there, then click the plus button at the top right here to re-import updates.
- Sonos doesn't let anyone see Audible books in your favorites.  If you're already playing one, you can click the plus button at the top right to import the currently playing thing, which works for Audible.  

## Run it

1. Install **Xcode 16 or newer** from the Mac App Store.
2. Open `SonosDriver.xcodeproj`.
3. Select the **SonosDriver** target → *Signing & Capabilities* → choose your Team (a free Apple ID works; the app then needs re-installing every 7 days). Change the bundle ID if Xcode asks.
4. Plug in your iPhone (enable Developer Mode on it), pick it as the run destination, press ▶.
5. On first launch, allow **Local Network** access. If you said no, turn it on in iOS Settings → Sonos Driver.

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
10. Soul Jazz, Anjuna: show playlist and track names in the title. 1.34: the track is the title and the Channel is the subtitle in Now Playing, on the Lock Screen and in the widget, for Channels the app started. The widget gets the Channel name only once the app is on the paid team (App Group); until then it shows the service.
11. Youtube Music: can I import favorites from there somehow?
12. Widgets: see if paid dev account can do better for play/lag/widget start.
13. Larger widget that enables room selection?
14. Siri and Shortcuts: "Hey Siri, play jazz in the kitchen," plus a Shortcut for a morning routine.
15. Alarms and sleep timer: wake up to a Channel and fade out at night.
17. Apple Watch / CarPlay: quick play and pause from the wrist, or hand off on arriving home.
18. Backup and sync: automatic iCloud sync (needs a paid dev account for the iCloud capability). Manual backup to Files/iCloud Drive shipped in 1.29.
19. Error states: clear messages for speakers offline, an expired session, or a phone that isn't on home Wi-Fi.
20. Widgets: Look at app groups with paid accounts to join widgets to main app more smoothly. 1.31: the widget reads presets and Max volume from a shared store; it becomes truly shared once the app is signed with the paid team.
21. Feedback: Report a bug functionality/feedback somewhere.
22. YouTube Music: Add a shuffle for YouTube playlists.
23. Tests: widget and app "what's playing" text (playlist vs radio titles, junk station names), from captured speaker replies.
24. Tests: play recovery (the order of fallbacks when a play fails, and a new tap cancelling one still running).
25. Tests: Sonos Favorites import notes shown in Diagnostics.
26. Tests: reading speaker error codes (802, 714, ...) from failed replies.
27. Presets: "Save as Preset" is in the wrong spot.

## How genres are picked

- If you specify a genre, manual overrides are used first.
- If the source gave a genre, that's used next.
- If there's just nothing, it starts in Mixed.
- For things in Mixed, when they play the first time, it tries to understand the genre.
  - If it's a playlist and not just a single track or station, use the first five tracks.
  - For each individual track or station, use iTunes public API, then MusicBrainz, then Wikidata to assess possible genres.
  - If those all fail, try to guess from the description.
  - If that fails, just leave it in Mixed.

## Lock Screen and Widgets

 - This doesn't run a push server/public server.  So the lock screen and widgets may slip out-of-date; they each have a circular-arrow "refresh" button, if you click that, they'll update.

## Put it on your iPhone

```
./deploy.sh
```

Pulls the latest from GitHub, builds for your connected (cable or Wi-Fi) iPhone, installs it and launches it. Pass a device name to pick one (`./deploy.sh "Dean's iPhone"`), or `--list` to see devices.
