#!/bin/zsh
# Verifies Notchpod's privacy guarantees on the signed bundle (adapted from Daisywheel's copy of LocalConvert's
# Scripts/verify-privacy.sh, MIT; see THIRD_PARTY.md):
#   1. Signature valid, hardened runtime, App Sandbox on, exactly these 10 entitlements:
#      sandbox, Bluetooth, camera (Mirror), microphone (song recognition, opt-in), calendars, Apple Events (hardened runtime), Music scripting targets, user-selected files,
#      app-scope bookmarks, and ONE temporary exception: Apple Events to Safari + Chrome ("Browser music", opt-in).
#      The scripting targets must be Music's playback + library.read groups only.
#   2. No network entitlement; no CFNetwork; Network.framework only for NWPathMonitor (hotspot indicator, no
#      connections); no URLSession/socket/DNS symbols imported.
#   3. No bundled frameworks, dylibs or XPC services; exactly one helper tool, Contents/Helpers/notchpod-agent,
#      signed with App Sandbox and no other entitlement, no network symbols.
#   4. No mediaremote-adapter: it loads the private MediaRemote framework, so it is compiled in only with -DWEBSITE.
#   5. No private IOBluetooth battery selectors (AirPods battery is website build only, -DWEBSITE).
# Usage: scripts/verify-privacy.sh [path/to/Notchpod.app]
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Notchpod.app}"
BIN="$APP/Contents/MacOS/Notchpod"
fail=0
pass() { print -P "%F{green}PASS%f $1"; }
bad()  { print -P "%F{red}FAIL%f $1"; fail=1; }

echo "Architectures: $(lipo -archs "$BIN")"
codesign --verify --deep --strict "$APP" 2>/dev/null && pass "code signature valid (deep, strict)" || bad "code signature invalid"
SIGNING="$(codesign -dvvv "$APP" 2>&1 || true)"
FLAGS="$(sed -nE 's/^CodeDirectory.*flags=([^ ]+).*/\1/p' <<<"$SIGNING" | head -n1)"
[[ "$FLAGS" == *runtime* ]] && pass "hardened runtime ($FLAGS)" || bad "hardened runtime missing ($FLAGS)"

ENT="$(codesign -d --entitlements :- "$APP" 2>/dev/null)"
JSON="$(plutil -convert json -o - - <<<"$ENT")"
echo "--- entitlements ---"; echo "$JSON" | tr ',{}' '\n\n\n' | sed '/^$/d; s/^/  /'; echo "--------------------"
KEYS="$(echo "$JSON" | grep -oE '"[^"]+":' | tr -d '":' | sort | tr '\n' ' ')"
TOP="$(plutil -convert json -o - - <<<"$ENT" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" ".join(sorted(d)))')"
EXPECTED="com.apple.security.app-sandbox com.apple.security.automation.apple-events com.apple.security.device.audio-input com.apple.security.device.bluetooth com.apple.security.device.camera com.apple.security.files.bookmarks.app-scope com.apple.security.files.user-selected.read-write com.apple.security.personal-information.calendars com.apple.security.scripting-targets com.apple.security.temporary-exception.apple-events"
[[ "$TOP" == "$EXPECTED" ]] && pass "exactly the 10 expected entitlements (device.camera: Mirror, device.audio-input: song recognition; both opt-in)" || bad "entitlements differ from the expected set: $TOP"
EXC="$(plutil -convert json -o - - <<<"$ENT" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["com.apple.security.temporary-exception.apple-events"]))')"
[[ "$EXC" == '["com.apple.Safari", "com.google.Chrome"]' ]] && pass "REPORT: one temporary exception, Apple Events to Safari + Chrome only (Browser music, opt-in)" || bad "temporary exception differs: $EXC"
TARGETS="$(plutil -convert json -o - - <<<"$ENT" | python3 -c 'import json,sys; d=json.load(sys.stdin)["com.apple.security.scripting-targets"]; print(json.dumps(d, sort_keys=True))')"
[[ "$TARGETS" == '{"com.apple.Music": ["com.apple.Music.playback", "com.apple.Music.library.read"]}' ]] && pass "Apple Events limited to Music playback + library.read" || bad "scripting targets differ: $TARGETS"
grep -q "network" <<<"$ENT" && bad "a network entitlement is present" || pass "no network entitlement (sandbox blocks all networking)"
grep -qE "get-task-allow|com.apple.security.cs\.|temporary-exception\.(files|mach|iokit|shared|sbpl)" <<<"$ENT" && bad "debug / runtime-exception / other temporary-exception entitlement present" || pass "no get-task-allow, cs.* or other temporary exceptions"

# Network.framework is allowed for one thing only: NWPathMonitor / NWPath (is the connection a Personal Hotspot?).
# Any other Network symbol (connections, listeners, browsers, endpoints) fails.
NETOTHER="$(nm -u "$BIN" 2>/dev/null | grep -E '\$s7Network|_nw_' | grep -vE '\$s7Network(13NWPathMonitor|6NWPath)' || true)"
if otool -L "$BIN" | grep -Eq "/CFNetwork.framework|Sparkle|Firebase|Sentry"; then
  bad "networking / telemetry framework linked:"; otool -L "$BIN" | grep -E "CFNetwork|Sparkle|Firebase|Sentry"
elif [[ -n "$NETOTHER" ]]; then
  bad "Network.framework used beyond the path monitor:"; echo "$NETOTHER"
else
  pass "no CFNetwork/Sparkle/telemetry framework; Network.framework only for NWPathMonitor (reads the path type, opens no connection)"
fi
SYMBOLS="$(nm -u "$BIN" 2>/dev/null | grep -Ei "URLSession|NSURLConnection|nw_connection|nw_endpoint|_connect\$|_socket\$|_getaddrinfo|CFSocket|CFStreamCreatePairWithSocket|CFHTTP|WKWebView" || true)"
[[ -z "$SYMBOLS" ]] && pass "no URLSession / socket / DNS / web symbols imported" || { bad "network symbols imported:"; echo "$SYMBOLS"; }

EXTRA="$(find "$APP/Contents" \( -name "*.framework" -o -name "*.dylib" -o -name "*.xpc" -o -name "*.appex" \) | head || true)"
EXES="$(ls "$APP/Contents/MacOS" | grep -v '^Notchpod$' || true)$(ls "$APP/Contents/Helpers" 2>/dev/null | grep -v '^notchpod-agent$' || true)"
[[ -z "$EXTRA$EXES" ]] && pass "no bundled frameworks, dylibs, XPC services or other helpers" || { bad "bundled code found:"; echo "$EXTRA$EXES"; }
PRIV="$(strings -a "$BIN" | grep -Ei 'mediaremote|/usr/bin/perl' | head -3 || true; find "$APP/Contents" -name '*.pl')"
[[ -z "$PRIV" ]] && pass "no mediaremote-adapter code, script or perl launcher (private framework, website build only)" || { bad "adapter code in the App Store build:"; echo "$PRIV"; }
BATT="$(strings -a "$BIN" | grep -E 'batteryPercent(Left|Right|Case|Single)' | head -3 || true)"
[[ -z "$BATT" ]] && pass "no private IOBluetooth battery selectors (AirPods battery, website build only)" || { bad "private battery selectors in the App Store build:"; echo "$BATT"; }
HELPER="$APP/Contents/Helpers/notchpod-agent"
if [[ -f "$HELPER" ]]; then
  HENT="$(codesign -d --entitlements :- "$HELPER" 2>/dev/null | plutil -convert json -o - - | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin))))')"
  [[ "$HENT" == "com.apple.security.app-sandbox" ]] && pass "helper notchpod-agent: App Sandbox only" || bad "helper entitlements: $HENT"
  HSYM="$(nm -u "$HELPER" 2>/dev/null | grep -Ei "URLSession|NSURLConnection|nw_connection|_connect\$|_socket\$|_getaddrinfo|CFSocket" || true)"
  [[ -z "$HSYM" ]] && pass "helper imports no network symbols" || { bad "helper network symbols:"; echo "$HSYM"; }
else
  bad "helper notchpod-agent missing"
fi

# Energy rules, checked in the source (an energy-ok: comment allow-lists a line).
POLL="$(grep -rnE 'repeats: true|Timer\.publish|schedule\(.*repeating:|repeatForever|addGlobalMonitorForEvents|NSEvent\.mouseLocation|CGWindowListCopyWindowInfo|Process\(\)|NSTask|pairedDevices' Sources | grep -v 'energy-ok:' || true)"
[[ -z "$POLL" ]] && pass "no repeating timers, global monitors, mouse/window polling or child processes in Sources" || { bad "polling / timer pattern found:"; echo "$POLL"; }
# The website build's Now Playing adapter (mediaremote-adapter, run by /usr/bin/perl, never linked) is the one allowed
# reference, in NowPlayingSources.swift; check 3 above proves the App Store bundle carries no adapter.
PRIV="$(grep -rnE 'MediaRemote|SkyLight|CGS[A-Z][a-zA-Z]+\(|AXUIElement|CGEvent\.tapCreate|dlopen|NSClassFromString' Sources | grep -v '^Sources/Notchpod/NowPlayingSources.swift:' || true)"
[[ -z "$PRIV" ]] && pass "no private frameworks, Accessibility or event-tap calls in Sources (website-only adapter excepted)" || { bad "private / Accessibility API found:"; echo "$PRIV"; }

echo "--- linked libraries ---"; otool -L "$BIN" | tail -n +2 | awk '{print "  "$1}'
echo
(( fail == 0 )) && print -P "%F{green}All privacy checks passed.%f" || { print -P "%F{red}Privacy checks FAILED.%f"; exit 1; }
