#!/bin/bash
set -e
cd "$(dirname "$0")"
APP="Localhost Stop.app"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -parse-as-library LocalhostStop.swift -o "$APP/Contents/MacOS/localhost-stop"
# Bundle the signs and app icon
mkdir -p "$APP/Contents/Resources"
cp art/stop.svg art/force.svg art/menubar.svg art/AppIcon.icns "$APP/Contents/Resources/"
# Bundle the font and its license
cp fonts/*.ttf fonts/OFL.txt "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>localhost-stop</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>me.thomasvrichardson.localhoststop</string>
  <key>CFBundleName</key><string>Localhost Stop</string>
  <key>CFBundleDisplayName</key><string>Localhost Stop</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# Sign it for this Mac, which Open at login needs
xattr -cr "$APP"
codesign --force --sign - "$APP"
touch "$APP"   # so Finder notices a new icon
# Quit the old copy so the new one opens
pkill -x localhost-stop 2>/dev/null && sleep 1 || true
open "$APP"
echo "Built. Look for // in your menu bar."
