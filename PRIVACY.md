# Privacy

Notchpod doesn't collect any data.

- It has no network entitlement, so macOS blocks it from connecting to anything.
- One opt-in exception, song recognition ("What's playing?", off by default): when you press the button, the
  microphone listens for up to 12 seconds and Apple's ShazamKit turns the sound into a signature on your Mac. Only that
  signature goes to Apple to find the song; the sound itself isn't shared, and a signature can't be turned back into
  sound (Apple's ShazamKit documentation). Apple sees the request like any other (for example its IP address).
  Nothing is recorded or saved.
- Whether the microphone or a camera is in use (and which app uses the microphone), whether the connection is a
  Personal Hotspot, accessory battery levels and the AirPods/Beats model are read on your Mac to show them beside the
  notch. The website download also reads the AirPods' left, right and case battery levels that macOS keeps.
- There are no accounts, analytics, crash reporters or ads.
- Song info, calendar events, Bluetooth device names, download names, agent sessions and clipboard history are read
  on your Mac to show them in the island, and never leave it. Clipboard history (off by default), the Shelf and your
  notes are stored in `~/Library/Containers/app.notchpod.Notchpod` and nowhere else.
- With a theme other than Classic, the pointer's position is read while it is at the island, so decorations react
  to hover. Mouse movement only, no Accessibility permission, nothing stored.
- The camera mirror (off by default) shows the camera only while the Mirror card is on screen. Nothing is recorded.
- The `notchpod-agent` helper passes agent events to the app on your Mac only. With `--private` it leaves out file
  names and commands.

Full policy: https://notchpod.pages.dev/privacy/
