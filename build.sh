#!/bin/bash
# Buduje LDev Arena DJ.app (release) i kopiuje na pulpit.
set -euo pipefail
cd "$(dirname "$0")"
APP_NAME="LDev Arena DJ"
BUILD=.build/release
OUT="dist/$APP_NAME.app"

swift build -c release --product LDevArenaDJ
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BUILD/LDevArenaDJ" "$OUT/Contents/MacOS/LDevArenaDJ"

if [ ! -f dist/AppIcon.icns ]; then
  rm -rf dist/AppIcon.iconset
  swift tools/make_icon.swift dist/AppIcon.iconset
  iconutil -c icns dist/AppIcon.iconset -o dist/AppIcon.icns
fi
cp dist/AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"

VERSION="1.0.$(date +%Y%m%d%H%M)"
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>pl.ldev.arenadj</string>
  <key>CFBundleExecutable</key><string>LDevArenaDJ</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$OUT"
codesign --verify --verbose=1 "$OUT"

if [ "${NO_INSTALL:-0}" = "1" ]; then
  echo "Gotowe (bez kopiowania na Biurko): $OUT"
  exit 0
fi
DEST="$HOME/Desktop/$APP_NAME.app"
rm -rf "$DEST"
cp -R "$OUT" "$DEST"
echo "Gotowe: $DEST"
