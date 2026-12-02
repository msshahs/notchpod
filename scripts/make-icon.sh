#!/bin/zsh
# Renders the app icon from Resources/AppIcon.svg (128 px and up) and Resources/AppIcon-small.svg (16 and 32 px, simplified
# so it stays legible) with WebKit offscreen (scripts/svg-png.swift; no window is shown), writes Resources/AppIcon.icns
# (bundled by make-app.sh) plus docs/screens/AppIcon-1024.png, and the menu-bar glyph preview docs/screens/menubar-glyph@4x.png.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
TMP="$(mktemp -d)"; SET="$TMP/AppIcon.iconset"; mkdir -p "$SET"
swiftc -O scripts/svg-png.swift -o "$TMP/svg-png" 2>/dev/null
"$TMP/svg-png" "$PWD/Resources/AppIcon.svg" "$TMP/big.png" 1024 1024
"$TMP/svg-png" "$PWD/Resources/AppIcon-small.svg" "$TMP/small.png" 1024 1024
px() { sips -z "$2" "$2" "$1" --out "$3" >/dev/null; }
px "$TMP/small.png" 16 "$SET/icon_16x16.png";  px "$TMP/small.png" 32 "$SET/icon_16x16@2x.png"
px "$TMP/small.png" 32 "$SET/icon_32x32.png";  px "$TMP/small.png" 64 "$SET/icon_32x32@2x.png"
for pt in 128 256 512; do px "$TMP/big.png" $pt "$SET/icon_${pt}x${pt}.png"; px "$TMP/big.png" $((pt * 2)) "$SET/icon_${pt}x${pt}@2x.png"; done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
mkdir -p docs/screens && cp "$TMP/big.png" docs/screens/AppIcon-1024.png
cp "$SET/icon_16x16.png" docs/screens/AppIcon-16.png; cp "$SET/icon_32x32.png" docs/screens/AppIcon-32.png
swift run -q Notchpod --snapshots "$TMP" --icon >/dev/null && cp "$TMP/menubar-glyph@4x.png" docs/screens/
rm -rf "$TMP"
echo "wrote Resources/AppIcon.icns"
