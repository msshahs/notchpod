# Changelog

## [1.1.0]

- Pocket: Convert no longer freezes the app (the folder permission is asked once, without blocking, and images convert
  in the background); Esc closes the Pocket; AirDrop opens above it; Keep says so when a file can't be kept.
- Camera (Mirror): asks for camera access when it needs to, checks access each time the island opens, and retries the
  camera if it didn't start.
- Up to five widgets on the open island; a more compact Music card.
- Calculator widget: basic operations, keyboard input while the pointer is on the island, copy the result.
- Notes: the first click puts the cursor in the note, and the island gives the keyboard back as soon as the pointer
  leaves, the island closes or you switch apps.
- Timer: your own start buttons (Settings › Calendar & Timer) and a choice of end sound, or none.
- Gestures: song swipes Natural or Reversed.

## [1.0.0] – first public release

- The island: opens from the notch on hover, click or a two-finger swipe; a pill on screens without a notch.
- Widgets: Music, Shelf, Calendar, Timer, Clipboard history, AI agents, Downloads, quick notes (send one to Apple Notes) and a camera mirror.
- Live activities beside the notch, and pop-ups for volume, battery, Bluetooth, Focus and song changes.
- AI agents: follow Claude Code and Codex sessions and approve or deny a command from the notch.
- Pocket, per-app exceptions, quiet in full screen, several displays, black and glass looks.
- Themes (opt-in): everyday looks (Aurora, Graphite, Dot glyph) and Christmas looks, including Christmas Complete,
  that react to hover; Live, Calm or Off motion in Settings › Themes.
- iPhone-style motion: a small overshoot as the island grows, content that sharpens in from a blur, a squash before a
  swap, a two-step close. Reduce Motion: fades only.
- Two live activities at once: the second sits in a small round bubble beside the pill.
- Accessory battery: Magic Mouse, Keyboard, Trackpad and game controllers, with a 10 % warning.
- Microphone and camera in use, iPhone hotspot, an unlock pop-up and a stopwatch.
- Song recognition with ShazamKit (opt-in; the microphone is asked for on first use).
- AirPods and Beats pop-ups show the model; the website download also shows the AirPods' battery.
- Clipboard history opens with ⌃⌥V. Settings › Displays and Settings › Full Screen. A getting-started tour.
- Sandboxed, no network access, nothing polled at rest.
