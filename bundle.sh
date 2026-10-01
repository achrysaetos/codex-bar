#!/bin/sh
set -eu

cd "$(dirname "$0")"
swift build -c release

APP=CodexBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/CodexBar "$APP/Contents/MacOS/CodexBar"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.codexbar.CodexBar</string>
    <key>CFBundleName</key>
    <string>Codex Bar</string>
    <key>CFBundleExecutable</key>
    <string>CodexBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"

# `open` only reactivates a running copy, so quit it before launching the new build.
pkill -x CodexBar || true
while pgrep -x CodexBar >/dev/null; do sleep 0.1; done
rm -rf /Applications/CodexBar.app
cp -R "$APP" /Applications/
# LaunchServices can briefly still track the old copy and refuse with -600, so retry.
for attempt in 1 2 3 4 5; do
    open /Applications/CodexBar.app && break
    [ "$attempt" = 5 ] && exit 1
    sleep 1
done
echo "Installed and launched /Applications/CodexBar.app"
