#!/bin/bash
# Builds HueToolbar as a release .app bundle and installs it to /Applications.
set -euo pipefail

APP_NAME="HueToolbar"
DISPLAY_NAME="Hue Toolbar"
BUNDLE_ID="com.mihir.huetoolbar"
INSTALL_DIR="/Applications"
APP="${INSTALL_DIR}/${APP_NAME}.app"

cd "$(dirname "$0")"

echo "▸ Building release binary…"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/${APP_NAME}"

echo "▸ Assembling ${APP}…"
# If an old copy is running, stop it.
pkill -f "${APP_NAME}.app/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

cp "${BIN}" "${APP}/Contents/MacOS/${APP_NAME}"

# App icon (regenerate the .icns if it's missing).
if [ ! -f icon/AppIcon.icns ]; then
    swift generate_icon.swift icon/AppIcon.iconset
    iconutil -c icns icon/AppIcon.iconset -o icon/AppIcon.icns
fi
cp icon/AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"

cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string>Hue Toolbar</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Hue Toolbar connects to your Philips Hue bridge on the local network.</string>
</dict>
</plist>
PLIST

echo "▸ Ad-hoc code signing…"
codesign --force --deep --sign - "${APP}"

echo "✓ Installed: ${APP}"
echo "  Launch with:  open \"${APP}\""
