#!/bin/bash
# Builds an ad-hoc signed Release app and packs it into build/Deskmates-<version>.dmg.
# No Apple account needed. Set DMG_LAYOUT=0 to skip the Finder window layout step
# (that step asks macOS for permission to control Finder the first time).
# VERSION=1.2.0 BUILD=42 override MARKETING_VERSION / CURRENT_PROJECT_VERSION (CI releases).
# Sparkle compares BUILD, so every release needs a higher one.
set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED=build/DerivedData
APP="$DERIVED/Build/Products/Release/Deskmates.app"
HELPER="$APP/Contents/Helpers/deskmates-hook"

OVERRIDES=()
[ -n "${VERSION:-}" ] && OVERRIDES+=("MARKETING_VERSION=$VERSION")
[ -n "${BUILD:-}" ] && OVERRIDES+=("CURRENT_PROJECT_VERSION=$BUILD")
ARCHS_FLAG="platform=macOS,arch=$(uname -m)"
[ "${UNIVERSAL:-0}" = "1" ] && ARCHS_FLAG="generic/platform=macOS"

echo "==> Release build"
xcodebuild -project Deskmates.xcodeproj -scheme Deskmates -configuration Release \
  -derivedDataPath "$DERIVED" -destination "$ARCHS_FLAG" -quiet build ${OVERRIDES[@]+"${OVERRIDES[@]}"}

is_adhoc() { codesign -dv "$1" 2>&1 | grep -q "Signature=adhoc"; }

echo "==> Checking signatures"
if ! is_adhoc "$HELPER" || ! is_adhoc "$APP" || ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
  echo "    re-signing ad-hoc (helper first, then app)"
  codesign --force --options runtime --identifier app.deskmates.hook -s - "$HELPER"
  # Keep the entitlements: without disable-library-validation Sparkle.framework will not load.
  codesign --force --options runtime --entitlements App/Deskmates.entitlements -s - "$APP"
fi
codesign --verify --deep --strict "$APP"
codesign -dv "$HELPER" 2>&1 | grep -E "^(Identifier|Signature)" | sed 's/^/    helper: /'
codesign -dv "$APP" 2>&1 | grep -E "^(Identifier|Signature|TeamIdentifier)" | sed 's/^/    app:    /'

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/Deskmates-$VERSION.dmg"
STAGE=build/dmg-stage
RW=build/Deskmates-rw.dmg
VOL="Deskmates"

echo "==> Staging"
rm -rf "$STAGE" "$RW" "$DMG"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Deskmates.app"
ln -s /Applications "$STAGE/Applications"
swift scripts/make_dmg_background.swift build/dmg-background >/dev/null
tiffutil -cathidpicheck build/dmg-background/background.png build/dmg-background/background@2x.png \
  -out "$STAGE/.background/background.tiff" 2>/dev/null

echo "==> Creating disk image"
hdiutil detach "/Volumes/$VOL" -quiet 2>/dev/null || true
hdiutil create -quiet -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format UDRW -size 80m "$RW"

if [ "${DMG_LAYOUT:-1}" != "0" ]; then
  echo "==> Window layout (Finder)"
  hdiutil attach -quiet -readwrite -noverify -noautoopen "$RW"
  if osascript <<OSA
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Deskmates.app" of container window to {160, 190}
    set position of item "Applications" of container window to {480, 190}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  then echo "    layout saved"
  else echo "    Finder layout skipped (no permission?). The DMG still works, just without the background."
  fi
  sync
  hdiutil detach -quiet "/Volumes/$VOL" || hdiutil detach -force -quiet "/Volumes/$VOL"
fi

hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW"
echo "==> $DMG ($(du -h "$DMG" | cut -f1))"
