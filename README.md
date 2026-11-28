<p align="center">
  <img src="docs/images/app-icon.png" alt="RadioBar app icon" width="128" height="128">
</p>

<h1 align="center">RadioBar</h1>

<p align="center">
  A macOS menu bar player for internet radio.<br>
  <sub>Independent project, not affiliated with any station.</sub>
</p>

<p align="center">
  <a href="https://github.com/markst/radiobar/releases/latest"><img src="https://img.shields.io/badge/Download%20for%20macOS-latest%20release-E8472B?logo=apple" alt="Download the latest macOS release"></a>
</p>

> **Work in progress.** Built for personal use and not widely tested. Releases are Developer ID signed and notarized; local builds are ad hoc signed.

## Why this exists

I wanted my favourite stations (PBS, Triple R, Skylab, NTS) one click away in the menu bar, with what's on right now, without keeping a browser tab open, and with the option to send just this app's audio to a speaker while the rest of the Mac keeps playing locally.

Stations are a grid of thumbnails: click one to play, click again to stop. Any stream URL can be added.

<p align="center">
  <img width="512" height="451" alt="RadioBar in the menu bar: a grid of station thumbnails with one playing" src="https://github.com/user-attachments/assets/7a1ead4e-3358-4098-8fef-d734e07d0fd3" />
  <br>
  <sub>The popover: station thumbnails, the current show, volume and AirPlay.</sub>
</p>

## Features

- **Add stations** with the dashed **+** tile: name and stream URL, plus an optional artwork URL. Right-click a tile to edit or remove it.
- **Play a link:** with the popover open, press **⌘V** on a copied SoundCloud, Mixcloud or NTS episode link to play it straight away, without adding a station. It plays like any other tile, with a progress bar, seek and pause, and works with AirPlay. **Save to grid** in the header keeps it; the **+** form can also add one as a tile. Links resolve through the [stream-resolver](https://nts-stream-resolver.vercel.app) service each time they play, because the signed stream URLs expire after a few hours.
- **Now playing** from the stream's in-band metadata (ICY `StreamTitle` / ID3), also shown in Control Center.
- **AirPlay** the app's own audio to a speaker; the rest of the Mac keeps playing locally. (Not yet tested against hardware.)
- **Identify song:** the Shazam button at the bottom-left of the popover listens to RadioBar's own output (a Core Audio process tap, so other apps' audio never leaks in) and shows the match with artwork, an Apple Music link and **Add to Shazam**. Needs the ShazamKit App Service enabled for the App ID, and the System Audio Recording permission on first use.
- **Media keys** and Now Playing artwork, with skip and scrub hidden for live streams.
- **Defaults** for PBS 106.7FM, Triple R 102.7FM, Skylab Radio, NTS 1 and NTS 2. They seed the first launch only, so you can remove them.

Stations are saved as `stations.json` in the app's Application Support folder (inside its sandbox container).

## What's in the repo

| Path | What it is |
|---|---|
| `RadioBar/` | The app, an Xcode 16 synchronized folder: `App/`, `Models/`, `Services/`, `Views/`, `Resources/`. |
| `RadioBarTests/` | Unit tests for now-playing parsing, bundled defaults and station persistence. |
| `Config/` | `Info.plist` and entitlements. |
| `scripts/` | `release.sh` (build, sign, notarize, staple) and `make-icon.swift` (renders the app icon). |
| `external/streamplayer-kmp` | Git submodule: the playback package. |

Identifier: `dev.markturnip.radiobar`.

## Building

Prerequisites: macOS 14+, Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone --recurse-submodules https://github.com/markst/radiobar   # or: git submodule update --init
xcodegen generate
xcodebuild -project RadioBar.xcodeproj -scheme RadioBar -configuration Release -derivedDataPath build build
open build/Build/Products/Release/RadioBar.app

# tests
xcodebuild -project RadioBar.xcodeproj -scheme RadioBar -derivedDataPath build test
```

To cut a release, store a notarytool profile once (`xcrun notarytool store-credentials radiobar --apple-id <id> --team-id <team>`) and run `scripts/release.sh`. It builds a universal app, signs it with a Developer ID, notarizes, staples and writes `build/dist/RadioBar-<version>.zip`.

## How it works

- **Links** go through `ResolverClient` (`RadioBar/Services/ResolverClient.swift`), which calls `https://nts-stream-resolver.vercel.app/api/resolve` and expects `stream_url` plus optional `title`, `artist`, `artwork_url`, `duration` and `expires_at`. Without the metadata fields it still plays, using the link's host as the name.
- **Playback** uses [`streamplayer-kmp`](https://github.com/markst/streamplayer-kmp) (`MediaPlayController`), tracked on `feature/static-integration`. That branch adds macOS support, URL-based Now Playing artwork with an injectable `ArtworkResolving`, Now Playing for live streams, and live-radio handling.
- **Station data** lives in [`DefaultStations.json`](RadioBar/Resources/DefaultStations.json): name, stream URL, artwork URL and an optional `titlePattern`, a regex whose first group is the text to show as now playing. Titles that don't match are ignored; PBS uses this to drop its rotating "Join today!" promo and keep `NOW: <show>`.
- **PBS over Shoutcast, not HLS:** AVFoundation surfaces ICY titles, but not the ID3 tags StreamTheWorld puts in the leading HLS timestamp tag.
- **AirPlay** is an `AVRoutePickerView` bound to the app's own `AVPlayer`, so only RadioBar's audio is routed.
- **Dependency injection:** `FileManager`, `UserDefaults` and the player are injected, so the store and player can be exercised in tests.

Station names, logos and streams belong to their stations.

## License

No licence has been chosen yet.
