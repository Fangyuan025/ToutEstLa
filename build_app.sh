#!/bin/bash
# Build ToutEstLa.app — compile the release binary and package a distributable .app
set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building release (universal: arm64 + x86_64)…"
swift build -c release --arch arm64 --arch x86_64
BIN=".build/apple/Products/Release/ToutEstLa"

APP="ToutEstLa.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# App icon (reused if already generated)
if [ ! -f "scripts/AppIcon.icns" ]; then
    echo "==> Generating app icon…"
    swift scripts/make_icon.swift scripts/AppIcon.iconset
    iconutil -c icns scripts/AppIcon.iconset -o scripts/AppIcon.icns
    rm -rf scripts/AppIcon.iconset
fi
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cp "$BIN" "$APP/Contents/MacOS/ToutEstLa"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ToutEstLa</string>
    <key>CFBundleIdentifier</key><string>com.stevenlin.toutestla</string>
    <key>CFBundleName</key><string>Tout est là</string>
    <key>CFBundleDisplayName</key><string>Tout est là</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.1.3</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>MIT License © 2026 Fangyuan Lin</string>
</dict>
</plist>
PLIST

# Signing note: a plain ad-hoc signature's designated requirement is the binary's
# CDHash, which changes with every rebuild — TCC (Full Disk Access etc.) would
# then treat each new build as an unknown app and drop the grant.
# Pinning the designated requirement to the bundle identifier keeps the grant
# valid across updates.
echo "==> Signing (ad-hoc, stable designated requirement)…"
codesign --force --sign - --identifier com.stevenlin.toutestla \
    --requirements '=designated => identifier "com.stevenlin.toutestla"' "$APP"

echo "==> Done: $(pwd)/$APP"
echo "    Drag it into /Applications and enable it under System Settings → Privacy & Security → Full Disk Access."
