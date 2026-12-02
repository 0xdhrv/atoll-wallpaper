# Atoll

A live wallpaper for macOS that draws its terrain from where your desktop icons sit. Each icon gets an island; move an icon and the land grows, sinks and drifts to follow it. Sixteen scenes (Beach, Maldives, Arctic, Koi Pond, Cat Nap and more), a day/night cycle, ripples under the cursor, and the odd visitor.

Menu bar app for Macs with Apple silicon, macOS 14 Sonoma and later. Swift 6, SwiftUI, AppKit and Metal. No account, no telemetry, no network calls.

Try it in the browser at [atoll.dhrv.pw](https://atoll.dhrv.pw).

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask 0xdhrv/tap/atoll
```

Or download `Atoll.dmg` from the [latest release](../../releases/latest), open it and drag Atoll to Applications. Releases are signed with a Developer ID and notarized by Apple, so they open without a Gatekeeper warning.

On first launch Atoll asks to control Finder. That is how it reads where your icons are and what they are called; it never opens your files. If you said no, allow it in System Settings › Privacy & Security › Automation › Atoll › Finder.

## How it works

1. `FinderReader` asks Finder for the desktop's items and their positions with raw Apple Events, on a private queue with a 2 second budget.
2. `DesktopWatcher` triggers a new read on FSEvents, mouse-up, volume mounts, Finder relaunch, wake and unlock, with a 10 second poll as a backstop.
3. Pure functions in `AtollCore` turn the reply into icon rectangles per display, diff them against the last layout and derive terrain parameters.
4. `TerrainScene` bakes the land on the GPU and `HostRenderer` draws it into a borderless desktop-level window on each display, crossfading between layouts.

Clicks always go through to Finder: the wallpaper windows ignore mouse events.

## Build from source

Needs Xcode 26 or later (the app icon is an Icon Composer document) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
xcodebuild -project Atoll.xcodeproj -scheme Atoll -configuration Debug -derivedDataPath .build/xcode build
```

```bash
open .build/xcode/Build/Products/Debug/Atoll.app
```

`Atoll.xcodeproj` is generated from `project.yml` and not checked in: change `project.yml`, then run `xcodegen generate` again.

Local builds are ad-hoc signed. macOS ties the Finder permission to the signature, so a rebuilt app may ask again.

### Tests

The logic in `Atoll/Core` is a SwiftPM target with fixture-driven tests that need no app build:

```bash
swift test
```

### Rendering fixtures

Debug builds can render every scene for a recorded Finder reply, without touching Finder or the desktop:

```bash
.build/xcode/Build/Products/Debug/Atoll.app/Contents/MacOS/Atoll \
  --render AtollTests/Fixtures/running-example-moved.json /tmp/atoll-renders [beach meadow] [--named] [--outlines]
```

`--welcome` shows the onboarding window again without resetting setup.

## Layout

| Path               | What                                                                                                                                                                                     |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Atoll/App/`       | App entry, `AppModel`, settings and theme stores, the Debug-only fixture renderer.                                                                                                       |
| `Atoll/Core/`      | Pure types and functions: `parseFinderReply`, `iconRects`, `assignToScreens`, `layoutHash`, `diffLayouts`, `terrainParams`, `syncState`, animator, visitors. SwiftPM target `AtollCore`. |
| `Atoll/Desktop/`   | `FinderReader`, `DesktopWatcher`, `CursorTracker`.                                                                                                                                       |
| `Atoll/Hosts/`     | Desktop-level borderless windows, one per display UUID.                                                                                                                                  |
| `Atoll/Render/`    | `TerrainScene`, `HostRenderer` (frame policy, crossfades), `Exporter` (share image and video). Shaders in `Shaders/Terrain.msl`.                                                         |
| `Atoll/Themes/`    | One JSON file per scene. A scene whose plate is below 4.5:1 contrast against white (Finder's label colour) is refused at load.                                                           |
| `Atoll/UI/`        | Menu, Settings panes (General, Scenes, Advanced, About), onboarding.                                                                                                                     |
| `Atoll/Resources/` | `AppIcon.icon` (Icon Composer), `Info.plist`, entitlements, the disk image background.                                                                                                   |
| `AtollTests/`      | Tests and recorded Finder replies in `Fixtures/`.                                                                                                                                        |
| `scripts/`         | `release.sh` (sign, notarize, pack) and `make-dmg.sh`.                                                                                                                                   |
| `web/`             | The website: Astro on Cloudflare Workers. See [web/README.md](web/README.md).                                                                                                            |

## Adding a scene

Copy a file in `Atoll/Themes/`, give it a new `id` and `name`, and change the colours. Plate colours must keep 4.5:1 contrast against white, or Atoll refuses the scene at load and logs which one. Render it with `--render ... <your-id>` to check it before opening a pull request.

## Release

`scripts/release.sh` runs the tests, builds Release with a Developer ID identity and the hardened runtime, notarizes and staples the app, packs it into `dist/Atoll.dmg`, then signs, notarizes and staples the disk image too. It writes `dist/Atoll.dmg.sha256` next to it.

One-time setup:

1. A "Developer ID Application" certificate in your login keychain.
2. A notarytool profile with an [app-specific password](https://support.apple.com/102654):

   ```bash
   xcrun notarytool store-credentials atoll-notary --apple-id <apple-id> --team-id <team-id> --password <app-specific-password>
   ```

Then:

```bash
ATOLL_TEAM_ID=<team-id> ATOLL_VERSION=1.0.0 scripts/release.sh
```

`ATOLL_BUILD` overrides the build number (default: the commit count). `scripts/make-dmg.sh [Atoll.app] [out.dmg]` builds just the disk image. Finder lays out its window, so the first run asks to let your terminal control Finder.

Homebrew: after publishing the GitHub release, `scripts/update-cask.sh path/to/homebrew-tap` writes `Casks/atoll.rb` into a checkout of [0xdhrv/homebrew-tap](https://github.com/0xdhrv/homebrew-tap) with the new version and checksum. It refuses to write a cask whose published download doesn't match `dist/Atoll.dmg`. Commit and push the tap, and `brew upgrade` picks it up.

## Notes

- Shaders compile at launch from `Terrain.msl`, copied as a resource, so building needs no Metal Toolchain download.
- Plate colours are darker than the scene names suggest ("off-white sand", "white cloud"): Finder's label text is white, and the 4.5:1 rule wins.
- On the Scenes tab, 1–9 apply the numbered scene.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Dhruv Suthar
