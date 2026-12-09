#!/bin/bash
# Build MPDBar.app and mpdbar-probe from source.
#   scripts/bundle.sh                  build into build/ (host architecture)
#   scripts/bundle.sh --install        also copy the app to /Applications (or ~/Applications) and launch it
#   UNIVERSAL=1 scripts/bundle.sh      universal binaries (arm64 + x86_64), as releases do
#   CODESIGN_IDENTITY="Developer ID Application: ..." scripts/bundle.sh   sign for notarization
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_ID="${CODESIGN_IDENTITY:--}"
SIGN_FLAGS=(--force -s "$SIGN_ID")
if [[ "$SIGN_ID" != "-" ]]; then
  SIGN_FLAGS+=(--options runtime --timestamp)
fi

ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi
# macOS ships bash 3.2, where an empty array under `set -u` is an error: expand it guarded.
swiftb() { swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} "$@"; }

swiftb --product MPDBar
swiftb --product mpdbar-probe
BIN="$(swiftb --show-bin-path)"

APP="build/MPDBar.app"
ICONSET="build/AppIcon.iconset"
rm -rf "$APP" "$ICONSET"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/MPDBar" "$APP/Contents/MacOS/MPDBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/mpdbar-probe" build/mpdbar-probe

build/mpdbar-probe render-iconset "$ICONSET" >/dev/null
/usr/bin/iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

xattr -cr "$APP" build/mpdbar-probe 2>/dev/null || true
codesign "${SIGN_FLAGS[@]}" "$APP" >/dev/null
codesign "${SIGN_FLAGS[@]}" build/mpdbar-probe >/dev/null
echo "Built $APP and build/mpdbar-probe ($(lipo -archs "$APP/Contents/MacOS/MPDBar"))"

if [[ "${1:-}" == "--install" ]]; then
  if [[ -w "/Applications" && ( ! -e "/Applications/MPDBar.app" || -w "/Applications/MPDBar.app" ) ]]; then
    DEST="/Applications/MPDBar.app"
  else
    mkdir -p "$HOME/Applications"
    DEST="$HOME/Applications/MPDBar.app"
  fi
  osascript -e 'quit app "MPDBar"' >/dev/null 2>&1 || true
  pkill -x MPDBar 2>/dev/null || true
  rm -rf "$DEST"
  cp -RX "$APP" "$DEST"
  xattr -cr "$DEST" 2>/dev/null || true
  codesign "${SIGN_FLAGS[@]}" "$DEST" >/dev/null
  LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  [[ -x "$LSREG" ]] && "$LSREG" -f "$DEST" >/dev/null 2>&1 || true
  open "$DEST"
  echo "Installed to $DEST"
fi
