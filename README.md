<div align="center">
  <br />
    <img src="./web/public/atoll-loop.svg" alt="A pixel-art desktop on the Beach scene: a folder is dragged across the water, its island sinks and a new one grows under it" width="672" />
  <h1>Atoll</h1>
  <p>A live wallpaper for macOS that grows islands under your desktop icons.</p>
  <p>
    <a href="https://atoll.dhrv.pw">Website</a>
    ·
    <a href="https://github.com/0xdhrv/atoll-wallpaper/releases/latest/download/Atoll.dmg">Download</a>
    ·
    <a href="https://github.com/0xdhrv/atoll-wallpaper/releases">Releases</a>
  </p>
  <p>
    <a href="https://github.com/0xdhrv/atoll-wallpaper/stargazers"><img src="https://shieldcn.dev/github/stars/0xdhrv/atoll-wallpaper.svg?variant=secondary" alt="GitHub stars" /></a>
    <a href="https://github.com/0xdhrv/atoll-wallpaper/blob/main/LICENSE"><img src="https://shieldcn.dev/github/license/0xdhrv/atoll-wallpaper.svg?variant=secondary" alt="License: MIT" /></a>
    <a href="https://github.com/0xdhrv/atoll-wallpaper/commits"><img src="https://shieldcn.dev/github/commits/0xdhrv/atoll-wallpaper.svg?variant=secondary" alt="Last commit" /></a>
    <a href="https://buymeacoffee.com/0xdhrv"><img alt="Buy Me a Coffee" src="https://shieldcn.dev/badge/buymecoffee-FFDD04.svg?size=default&amp;theme=neutral&amp;logo=buymeacoffee" /></a>
  </p>
  <br />
</div>

Atoll reads where your desktop icons sit and draws land under them. Each icon gets an island;
move one and the land sinks, grows and drifts to follow it. Icons that sit close share a coast.
It's a menu bar app for Macs with Apple silicon on macOS 14 Sonoma and later, written in Swift
with Metal. No account, no telemetry, no network calls.

- **Sixteen scenes:** Beach, Maldives, Arctic, Koi Pond, Cat Nap, Desert, Sky and more. Each
  has its own visitors: a kayak, seals, koi, a kite flier, tumbleweeds, a cat.
- **Time of day:** light follows the clock, your Mac's appearance, or stays at day.
- **Under the cursor:** ripples and splashes over open water or ground. Clicks always go
  through to Finder.
- **Make it yours:** coast distance, winding and pixel-art size per scene, named islands for
  lone folders, and shuffle on a timer.
- **Every display:** one wallpaper per screen, and an optional mirror to the system wallpaper.
- **Share:** export the current scene as an image or a short video.
- **Readable labels:** every scene keeps 4.5:1 contrast under Finder's white labels.

Try it in the browser at [atoll.dhrv.pw](https://atoll.dhrv.pw).

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask 0xdhrv/tap/atoll
```

Or download [`Atoll.dmg`](https://github.com/0xdhrv/atoll-wallpaper/releases/latest/download/Atoll.dmg),
open it and drag Atoll to Applications. Releases are signed with a Developer ID and notarized
by Apple, so they open without a Gatekeeper warning.

On first launch Atoll asks to control Finder. That is how it reads where your icons are and
what they are called; it never opens your files. If you said no, allow it in System Settings ›
Privacy & Security › Automation › Atoll › Finder.

## How it works

1. `FinderReader` asks Finder for the desktop's items and their positions with raw Apple
   Events, on a private queue with a 2 second budget.
2. `DesktopWatcher` triggers a new read on FSEvents, mouse-up, volume mounts, Finder relaunch,
   wake and unlock, with a 10 second poll as a backstop.
3. Pure functions in `AtollCore` turn the reply into icon rectangles per display, diff them
   against the last layout and derive terrain parameters.
4. `TerrainScene` bakes the land on the GPU and `HostRenderer` draws it into a borderless
   desktop-level window on each display, crossfading between layouts.

The wallpaper windows ignore mouse events, so the desktop works as it always does.

## Development

Building needs Xcode 26 or later (the app icon is an Icon Composer document) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
xcodebuild -project Atoll.xcodeproj -scheme Atoll -configuration Debug -derivedDataPath .build/xcode build
open .build/xcode/Build/Products/Debug/Atoll.app
```

`Atoll.xcodeproj` is generated from `project.yml` and not checked in: change `project.yml`, then
run `xcodegen generate` again. Local builds are ad-hoc signed, and macOS ties the Finder
permission to the signature, so a rebuilt app may ask again.

The logic in `Atoll/Core` is a SwiftPM target with fixture-driven tests that need no app build:

```bash
swift test
```

Debug builds can render every scene for a recorded Finder reply, without touching Finder or the
desktop. `--welcome` shows the onboarding window again without resetting setup.

```bash
.build/xcode/Build/Products/Debug/Atoll.app/Contents/MacOS/Atoll \
  --render AtollTests/Fixtures/running-example-moved.json /tmp/atoll-renders [beach meadow] [--named] [--outlines]
```

| Path               | Purpose                                                                       |
| ------------------ | ----------------------------------------------------------------------------- |
| `Atoll/App/`       | App entry, `AppModel`, settings and theme stores, the Debug fixture renderer. |
| `Atoll/Core/`      | Pure types and functions, the `AtollCore` SwiftPM target.                     |
| `Atoll/Desktop/`   | `FinderReader`, `DesktopWatcher`, `CursorTracker`.                            |
| `Atoll/Hosts/`     | Desktop-level borderless windows, one per display.                            |
| `Atoll/Render/`    | `TerrainScene`, `HostRenderer`, `Exporter`, and `Shaders/Terrain.msl`.        |
| `Atoll/Themes/`    | One JSON file per scene.                                                      |
| `Atoll/Skills/`    | The scene design guide that agents read over MCP.                             |
| `Atoll/UI/`        | Menu, Settings panes and onboarding.                                          |
| `Atoll/Resources/` | `AppIcon.icon`, `Info.plist`, entitlements, the disk image background.        |
| `AtollTests/`      | Tests and recorded Finder replies in `Fixtures/`.                             |
| `scripts/`         | `release.sh`, `make-dmg.sh` and `update-cask.sh`.                             |
| `web/`             | The website, Astro on Cloudflare Workers. See [web/README.md](web/README.md). |

The animation at the top of this file is drawn by `node web/scripts/readme-svg.mjs` from the
website's terrain code.

### Adding a scene

Copy a file in `Atoll/Themes/`, give it a new `id` and `name`, and change the colours. Plate
colours must keep 4.5:1 contrast against white, or Atoll refuses the scene at load and logs
which one. Render it with `--render ... <your-id>` to check it before opening a pull request.

### Driving Atoll from an AI agent (MCP)

Turn on **Settings › Advanced › Allow MCP connections**. Atoll then answers the Model Context
Protocol at `http://127.0.0.1:47823/mcp`, on this Mac only (web pages are refused). Agents can
switch scenes, change any setting, preview drafts and save new scenes.

```bash
claude mcp add --transport http atoll http://127.0.0.1:47823/mcp
```

Clients that start a stdio server (Claude Desktop) run Atoll's own binary as a bridge to the
running app; **Copy Config for Claude Desktop** in the same pane gives the JSON.

| Tool                    | Does                                                                |
| ----------------------- | ------------------------------------------------------------------- |
| `get_status`            | On/off, sync status, active scene, app-wide settings                |
| `get_design_guide`      | How to design a good scene: colours, night, scenery, what to check  |
| `list_scenes`           | Every scene, built in or the user's                                 |
| `get_scene`             | A scene's definition, slider values and ranges, share link          |
| `select_scene`          | Shows a scene, or a random one                                      |
| `update_scene_settings` | One scene's sliders (brightness, distance, pixel art…)              |
| `update_app_settings`   | Light, visitors, isometric view, mirroring, random rotation…        |
| `preview_scene`         | PNG of a scene or draft (day, night, isometric, close-up) and notes |
| `create_scene`          | Validates and saves a scene to Application Support › Atoll › Themes |
| `delete_scene`          | Moves one of the user's scenes to the Trash                         |

The guide is a skill, [`Atoll/Skills/design-atoll-scene/SKILL.md`](Atoll/Skills/design-atoll-scene/SKILL.md).
Atoll serves it as a tool, a prompt, a resource and through the MCP skills extension, so agents
that support any of them can use it. Previews come back with design notes: colours that are too
close, too strong or misplaced, each with a hex value to try. The limits are in
`Atoll/Core/SceneReview.swift`, and every built-in scene passes them.

To try the read-only tools (guide, previews) from a debug build without touching your desktop,
pipe JSON-RPC lines into `Atoll --mcp-local`.

Previews draw grey squares for icons and never filenames. `defaults write app.atoll.Atoll mcpPort <port>`
moves the endpoint.

## Release

`scripts/release.sh` runs the tests, builds Release with a Developer ID identity and the
hardened runtime, notarizes and staples the app, packs it into `dist/Atoll.dmg`, then signs,
notarizes and staples the disk image too. It writes `dist/Atoll.dmg.sha256` next to it.

It needs a "Developer ID Application" certificate in your login keychain and a notarytool
profile with an [app-specific password](https://support.apple.com/102654):

```bash
xcrun notarytool store-credentials atoll-notary --apple-id <apple-id> --team-id <team-id>
```

```bash
ATOLL_TEAM_ID=<team-id> ATOLL_VERSION=1.0.0 scripts/release.sh
```

`ATOLL_BUILD` overrides the build number (default: the commit count).
`scripts/make-dmg.sh [Atoll.app] [out.dmg]` builds just the disk image; Finder lays out its
window, so the first run asks to let your terminal control Finder.

After publishing the GitHub release, `scripts/update-cask.sh path/to/homebrew-tap` writes
`Casks/atoll.rb` into a checkout of [0xdhrv/homebrew-tap](https://github.com/0xdhrv/homebrew-tap)
with the new version and checksum. It refuses to write a cask whose published download doesn't
match `dist/Atoll.dmg`.

## Credits

Inspired by [Deskland](https://deskland.app), seen in
[this post by @u7madx](https://x.com/u7madx/status/2127372093205668333).

Made by [Dhruv](https://dhrv.pw) ([@0xdhrv](https://x.com/0xdhrv)).

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Report security
problems privately, as described in [SECURITY.md](SECURITY.md).

Code is available under the [MIT License](LICENSE).
