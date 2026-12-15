# Sonos Driver

**Stable: 3.2** (Dec 14, 2026; tag `v3.2`): filters with several picks per row (Genre, Source, Kind), and Mixcloud. Earlier stables: 3.1 (Dec 13, the same app as `stable-3.07`), and the tags `stable-1.16`, `stable-1.77`, `stable-2.25`, `stable-2.94` and `stable-3.07`. Version numbers: MAJOR.MINOR changes only on a stable release; the build number is the commit count on main.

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

## Changing the error messages

All of the error wording lives in [SonosDriver/Messages.txt](SonosDriver/Messages.txt). Edit the text under a `[name]`, push, and deploy. The notes at the top of that file explain the rest.

## TODO

The to-do list and the working notes are kept in a separate private repo.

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
