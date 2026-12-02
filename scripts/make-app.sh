#!/bin/zsh
# Builds Notchpod (release by default, arm64), assembles build/Notchpod.app and signs it with the
# hardened runtime + sandbox entitlements. Local use only: no notarization, no timestamp server.
# SIGN_ID="-" forces ad-hoc. Default: the first "Developer ID Application" identity in the Keychain.
# BUILD=website signs with Resources/Notchpod-website.entitlements (adds Spotify control); default: App Store set.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

CONFIG=${CONFIG:-release}   # CONFIG=debug adds the test hooks (-autoOpenClose, -measureFrames, -probe)
FLAGS=(); [[ "${BUILD:-}" == website ]] && FLAGS=(-Xswiftc -DWEBSITE)   # compiles the adapter code in; App Store builds have none
swift build -c "$CONFIG" --arch arm64 $FLAGS
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)/Notchpod"
APP=${APP:-build/Notchpod.app}
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN" "$APP/Contents/MacOS/Notchpod"
cp "$(dirname "$BIN")/notchpod-agent" "$APP/Contents/Helpers/notchpod-agent"   # what agents' hooks run
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
cp THIRD_PARTY.md "$APP/Contents/Resources/"   # shown in Settings › About › Licences
# The App Store build has no adapter, so its copy leaves the adapter's notice out.
[[ "${BUILD:-}" == website ]] || perl -0pe 's/\n---\n\n## mediaremote-adapter.*/\n/s' THIRD_PARTY.md | grep -v mediaremote > "$APP/Contents/Resources/THIRD_PARTY.md"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # drawn by scripts/make-icon.sh
ENT=Resources/Notchpod.entitlements; [[ "${BUILD:-}" == website ]] && ENT=Resources/Notchpod-website.entitlements

ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -n1)}"
[[ -n "$ID" ]] || ID="-"
if [[ "${BUILD:-}" == website ]]; then
  # System-wide Now Playing (browsers, YouTube Music, podcasts): mediaremote-adapter (BSD-3, Vendor/). The framework is
  # loaded by /usr/bin/perl, never linked into Notchpod. Not in the App Store build.
  cmake -S Vendor/mediaremote-adapter -B build/mediaremote-adapter -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build build/mediaremote-adapter --target MediaRemoteAdapter >/dev/null
  cp -R build/mediaremote-adapter/MediaRemoteAdapter.framework "$APP/Contents/Resources/"
  cp Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl "$APP/Contents/Resources/"
  codesign --force --options runtime --timestamp=none --sign "$ID" "$APP/Contents/Resources/MediaRemoteAdapter.framework"
fi
# --timestamp=none: a secure timestamp needs Apple's server; release.sh adds it with notarization.
# The helper first (its own identity app.notchpod.agent, App Sandbox only), then the app around it.
codesign --force --options runtime --timestamp=none --identifier app.notchpod.agent --entitlements Resources/agent.entitlements --sign "$ID" "$APP/Contents/Helpers/notchpod-agent"
codesign --force --options runtime --timestamp=none --entitlements "$ENT" --sign "$ID" "$APP"
codesign --verify --deep --strict "$APP"
echo "built + signed (${ID%%\(*}): $PWD/$APP"
