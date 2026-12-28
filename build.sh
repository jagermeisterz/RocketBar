#!/bin/zsh
# Build "RocketBar by Himawan.app" dari main.swift
set -e
cd "$(dirname "$0")"
APP="RocketBar by Himawan.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>RocketBar by Himawan</string>
  <key>CFBundleDisplayName</key><string>RocketBar by Himawan</string>
  <key>CFBundleIdentifier</key><string>id.hiasan.touchbar</string>
  <key>CFBundleExecutable</key><string>HiasanTouchBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHumanReadableCopyright</key><string>© Himawan, end of 2026</string>
  <key>NSAudioCaptureUsageDescription</key><string>RocketBar listens to your system audio so the Neon Equalizer can dance to your music. Nothing is recorded or saved.</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
swiftc -O -target arm64-apple-macos12.0 main.swift Sprites.swift -o "$APP/Contents/MacOS/HiasanTouchBar" -framework Cocoa
mkdir -p "$APP/Contents/Resources" && cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force -s - "$APP"
echo "Selesai: $(pwd)/$APP"
# Perbarui versi terpasang (yang dibuka otomatis saat login) lalu jalankan ulang.
if [ -d "/Applications/$APP" ]; then
  pkill -x HiasanTouchBar || true
  rm -rf "/Applications/$APP" && ditto "$APP" "/Applications/$APP"
  open "/Applications/$APP"
  echo "Terpasang ulang di /Applications"
fi
