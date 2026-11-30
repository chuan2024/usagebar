#!/bin/bash
# Build -> assemble UsageBar.app (data script bundled into Resources to avoid a Documents-folder permission prompt)
# -> ad-hoc code signing -> install to ~/Applications.
# No developer certificate is used; after a rebuild macOS may ask for Keychain access again.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.1.0}"
BUNDLE_ID="io.github.chuan2024.usagebar"
swift build -c release
APP="build/UsageBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/UsageBar "$APP/Contents/MacOS/UsageBar"
cp scripts/ai-usage-data "$APP/Contents/Resources/ai-usage-data"
chmod +x "$APP/Contents/Resources/ai-usage-data"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleName</key><string>UsageBar</string>
  <key>CFBundleExecutable</key><string>UsageBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
DEST="$HOME/Applications/UsageBar.app"
mkdir -p "$HOME/Applications"
pkill -x UsageBar 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "Installed ${DEST} (v${VERSION})"
