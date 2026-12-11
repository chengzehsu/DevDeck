#!/bin/bash
# 建置、打包成 DevDeck.app（ad-hoc 簽章，不需 Xcode）並安裝到 /Applications
# 加 --no-install 只打包不安裝
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --disable-sandbox --cache-path "$TMPDIR/spm"

VERSION="$(cat VERSION)"
APP=build/DevDeck.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/DevDeck "$APP/Contents/MacOS/DevDeck"
# 拿掉除錯符號：裡面會帶建置者電腦的路徑
strip -S "$APP/Contents/MacOS/DevDeck"
.build/release/DevDeck --iconset build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.devdeck</string>
<key>CFBundleName</key><string>DevDeck</string>
<key>CFBundleExecutable</key><string>DevDeck</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PL
cp tools/devdeck-quota.sh "$APP/Contents/Resources/devdeck-quota.sh"
codesign --force --sign - "$APP"
[ "${1:-}" = "--no-install" ] && exit 0

DEST=/Applications/DevDeck.app
pkill -x DevDeck 2>/dev/null || true
sleep 0.5
rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "已安裝：$DEST"
