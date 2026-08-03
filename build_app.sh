#!/bin/bash
# 构建 ToutEstLa.app —— 编译 release 二进制并打包为可分发的 .app
set -euo pipefail
cd "$(dirname "$0")"

echo "==> 编译 release 版本(Universal:arm64 + x86_64)…"
swift build -c release --arch arm64 --arch x86_64
BIN=".build/apple/Products/Release/ToutEstLa"

APP="ToutEstLa.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 图标(已生成则复用)
if [ ! -f "scripts/AppIcon.icns" ]; then
    echo "==> 生成应用图标…"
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
    <key>CFBundleShortVersionString</key><string>1.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>本地构建,仅供个人使用</string>
</dict>
</plist>
PLIST

echo "==> 签名(ad-hoc)…"
codesign --force --sign - "$APP"

echo "==> 完成: $(pwd)/$APP"
echo "    建议拖入 /Applications,并在 系统设置 → 隐私与安全性 → 完全磁盘访问权限 中勾选它。"
