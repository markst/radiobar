# RadioBar

A macOS menu bar player for internet radio. Stations are a grid of thumbnails; click one to play, click again to stop. Ships with PBS 106.7FM, Triple R 102.7FM, Skylab Radio, NTS 1 and NTS 2, and you can add any stream URL.

<img width="512" height="451" alt="image" src="https://github.com/user-attachments/assets/7a1ead4e-3358-4098-8fef-d734e07d0fd3" />

## Using it

- **Add:** the dashed **+** tile. Name and stream URL are required; artwork URL is optional (a coloured initials tile is used otherwise).
- **Edit or remove:** right-click a tile.
- **Now playing** comes from the stream's in-band metadata (ICY `StreamTitle` / ID3). PBS alternates a "Join today!" promo with `NOW: <show>`, so its station carries a `titlePattern` that keeps only the show name.
- **AirPlay:** the header button routes only RadioBar's audio to an AirPlay speaker; the rest of the Mac keeps playing locally. (Not yet tested against hardware.)
- Media keys and Now Playing in Control Center work.
- Stations are saved as `stations.json` in the app's Application Support folder (inside its sandbox container). The defaults seed the first launch only.

## Default stations

Defaults live in [`RadioBar/Resources/DefaultStations.json`](RadioBar/Resources/DefaultStations.json): name, stream URL, artwork URL and an optional `titlePattern` (a regex whose first group is the text to show as now playing; titles that don't match are ignored).

PBS is played over Shoutcast rather than HLS: AVFoundation surfaces ICY titles, but not the ID3 tags StreamTheWorld puts in the leading HLS timestamp tag.

## Build

Needs macOS 14+, Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone --recurse-submodules <this repo>   # or: git submodule update --init
xcodegen generate
xcodebuild -project RadioBar.xcodeproj -scheme RadioBar -configuration Release -derivedDataPath build build
open build/Build/Products/Release/RadioBar.app
xcodebuild -project RadioBar.xcodeproj -scheme RadioBar -derivedDataPath build test
```

Local builds are signed ad hoc. Releases on the [Releases](../../releases) page are universal (Apple silicon and Intel), signed with a Developer ID and notarized, so they open without extra steps. To cut one, store a notarytool profile once (`xcrun notarytool store-credentials radiobar --apple-id <id> --team-id <team>`) and run `scripts/release.sh`; it builds, signs, notarizes, staples and writes `build/dist/RadioBar-<version>.zip`.

## Layout

```
Config/            Info.plist, entitlements
RadioBar/          Xcode 16 synchronized folder
  App/             RadioBarApp (MenuBarExtra)
  Models/          Station, StationStore
  Services/        RadioPlayer (wraps MediaPlayController)
  Views/           ContentView, StationTile, StationEditor, AirPlayButton
  Resources/       DefaultStations.json
RadioBarTests/
external/streamplayer-kmp   submodule
```

Dependencies (`FileManager`, `UserDefaults`, the player) are injected, so the store and player can be exercised in tests.

## Playback

Playback uses the Swift package in [`external/streamplayer-kmp`](https://github.com/markst/streamplayer-kmp) (`MediaPlayController`), tracked on `feature/static-integration`. That branch adds macOS support, URL-based Now Playing artwork with an injectable `ArtworkResolving`, Now Playing for live streams, and live-radio handling (skip and scrub hidden for live items).

Station names, logos and streams belong to their stations. This is an independent project.
