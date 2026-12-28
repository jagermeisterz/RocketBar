#!/bin/zsh
# Membuat "RocketBar Installer.app" (berisi RocketBar di dalamnya) lalu membungkusnya jadi DMG.
set -e
cd "$(dirname "$0")"

APP="RocketBar by Himawan.app"
INST="RocketBar Installer.app"
DIST="dist"

# 1) pastikan aplikasi utama terbaru (tanpa menimpa versi terpasang/berjalan)
./build.sh >/dev/null

# 2) susun installer
rm -rf "$DIST/$INST" && mkdir -p "$DIST/$INST/Contents/MacOS" "$DIST/$INST/Contents/Resources/payload"
cat > "$DIST/$INST/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>RocketBar Installer</string>
  <key>CFBundleDisplayName</key><string>RocketBar Installer</string>
  <key>CFBundleIdentifier</key><string>id.hiasan.touchbar.installer</string>
  <key>CFBundleExecutable</key><string>RocketBarInstaller</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>© Himawan, end of 2026</string>
</dict>
</plist>
PLIST
swiftc -O -target arm64-apple-macos12.0 Installer/installer.swift -o "$DIST/$INST/Contents/MacOS/RocketBarInstaller" -framework Cocoa
cp Icon/AppIcon.icns "$DIST/$INST/Contents/Resources/AppIcon.icns"
ditto "$APP" "$DIST/$INST/Contents/Resources/payload/$APP"
codesign --force --deep -s - "$DIST/$INST" 2>/dev/null

# 3) bungkus jadi DMG
STAGE="$(mktemp -d)"
ditto "$DIST/$INST" "$STAGE/$INST"
cp Icon/AppIcon.icns "$STAGE/.VolumeIcon.icns"   # ikon roket saat DMG dibuka (volume)
SetFile -a C "$STAGE" 2>/dev/null || true
rm -f "$DIST/RocketBar-Installer.dmg"
hdiutil create -volname "RocketBar Installer" -srcfolder "$STAGE" -ov -format UDZO "$DIST/RocketBar-Installer.dmg" >/dev/null
rm -rf "$STAGE"
# ikon roket juga untuk file .dmg itu sendiri di Finder
swift -e 'import Cocoa; let a = CommandLine.arguments; _ = NSWorkspace.shared.setIcon(NSImage(contentsOfFile: a[1]), forFile: a[2], options: [])' Icon/AppIcon.icns "$DIST/RocketBar-Installer.dmg" 2>/dev/null || true
echo "Selesai: $(pwd)/$DIST/RocketBar-Installer.dmg"
