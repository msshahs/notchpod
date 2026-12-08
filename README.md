<p align="center"><img src="docs/screenshots/icon.png" width="128" height="128" alt="Notchpod icon"></p>

# Notchpod

Notchpod turns the notch on your MacBook into a small live island. Hover, click or swipe down on the notch and it
opens with your music, a file shelf, your calendar and a timer. Move away and it tucks back in.

<p align="center"><img src="docs/screenshots/island.png" width="820" alt="The open island with music, shelf, calendar and timer"></p>

**Download:** [notchpod.pages.dev](https://notchpod.pages.dev) ·
[Releases](https://github.com/msshahs/notchpod/releases) ·
`brew install --cask msshahs/tap/notchpod`

## Features

- **Widgets:** Music, Shelf, Calendar, Timer (with your own presets), Calculator and Clipboard history. Pick up to five
  and their order.
- **Live activities** beside the notch: artwork and bars while music plays, a running timer, or your next event.
- **Pop-ups** for volume, charging and battery, Bluetooth devices, Focus and song changes.
- **Shelf and Pocket:** drop files on the notch to keep them, AirDrop them or convert images. Shake while dragging
  for a floating Pocket.
- **Clipboard history** (opt-in, Control-Option-V). Items marked as passwords or secrets are never saved.
- **AI agents** (opt-in): follow Claude Code and Codex sessions beside the notch, approve or deny a command, and get
  a nudge when a task finishes. Settings › AI Agents › Connect adds the hooks for you (a backup is saved first); Claude
  Code users can instead install the plugin: `/plugin marketplace add msshahs/notchpod`, then `/plugin install notchpod@notchpod`.
  The hooks run a small bundled helper, `notchpod-agent`.
- **Downloads, notes and mirror** (opt-in): a download's progress beside the notch, a quick plain-text note, and a
  camera mirror that runs only while you look at it.
- Works without a notch (a pill at the top of the screen), on several displays, and goes quiet in full screen.
- Per-app exceptions, black or glass looks, six accent colours, an animated tour and searchable Settings.
- **Themes** (opt-in): Aurora, Graphite, Dot glyph and Christmas looks (Christmas Complete brings Santa's sleigh) that
  react when you hover; Live, Calm or Off motion.

<p align="center">
  <img src="docs/screenshots/compact.png" width="410" alt="Album artwork and bars beside the notch">
  <img src="docs/screenshots/airpods.png" width="410" alt="An AirPods pop-up beside the notch">
</p>

### Two builds

| | App Store | Download (this repo's releases) |
|---|---|---|
| Music and Spotify song info | yes | yes |
| Music controls and seek | yes | yes |
| Spotify controls | no | yes |
| Any app's Now Playing (browsers, podcasts) | YouTube tab titles in Safari and Chrome, opt-in | yes, via [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) |

Both are sandboxed and have no network access.

## Privacy

Notchpod has no network entitlement, so it can't connect to anything. There are no accounts, analytics or crash
reporters. Permissions (Bluetooth, Calendars, the camera, the microphone, a Downloads folder, controlling Music) are
requested only when you turn the feature on. The one thing that reaches the internet is optional song recognition: when
you press "What's playing?", Apple's ShazamKit matches a short sound signature (not the sound itself).
`scripts/verify-privacy.sh` checks this on every build. See [PRIVACY.md](PRIVACY.md).

Every event source is push-based, with no polling: at rest Notchpod uses 0.00 % CPU and causes no wake-ups, including
while music plays (measured with `scripts/energy-check.sh`).

## Requirements

macOS 26 or later on Apple silicon. A notch is optional.

## Building

You need Xcode 27 (Swift 6.4). The project is a Swift package plus a few scripts; there is no Xcode project.

```sh
git clone https://github.com/msshahs/notchpod.git
cd notchpod
swift test                          # unit tests for NotchpodCore
scripts/make-app.sh                 # App Store build: build/Notchpod.app
BUILD=website scripts/make-app.sh   # download build: adds the Now Playing adapter and Spotify control (needs cmake)
open build/Notchpod.app
```

`make-app.sh` signs with the first Developer ID certificate in your Keychain, or ad-hoc if there is none
(`SIGN_ID=-` forces ad-hoc).

| Script | What it does |
|---|---|
| `scripts/verify-privacy.sh` | Checks the signed app: sandbox, exact entitlements, no network code, no polling |
| `scripts/energy-check.sh 60` | Measures idle CPU, wake-ups and memory for 60 seconds |
| `scripts/show-log.sh 10` | Shows what the running app logged in the last 10 minutes |
| `scripts/make-icon.sh` | Renders the app icon from `Resources/AppIcon.svg` |
| `scripts/release.sh` | Signed, notarized DMG (maintainers; needs a Developer ID) |

## Project layout

```
Sources/NotchpodCore/   geometry, gestures, layout, clipboard rules, timers (no UI, unit-tested)
Sources/Notchpod/       the menu bar app: notch panel, widgets, pop-ups, settings, tour
Sources/notchpod-agent/ the helper that Claude Code and Codex hooks run to reach the app
Vendor/                 mediaremote-adapter (BSD-3-Clause), download build only
Tests/                  Swift Testing
```

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT. See [LICENSE](LICENSE). Third-party code and its licences are listed in [THIRD_PARTY.md](THIRD_PARTY.md).
