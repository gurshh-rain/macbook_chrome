#!/bin/bash
# Builds build/Chrome.app. Pass --install to copy it to /Applications and open it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product PadSlider
# Assemble and sign outside the project: macOS tags files in synced folders such as
# Desktop with Finder metadata, which codesign rejects.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Chrome.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/PadSlider" "$APP/Contents/MacOS/Chrome"
cp Resources/AppIcon.icns Resources/MenuIcon.png Resources/MenuIcon@2x.png LICENSE THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>local.padslider</string>
    <key>CFBundleName</key><string>Chrome</string>
    <key>CFBundleExecutable</key><string>Chrome</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.5.2</string>
    <key>CFBundleVersion</key><string>10</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSDesktopFolderUsageDescription</key><string>Lets the diff slider show code changes in projects on your Desktop.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Lets the diff slider show code changes in projects in your Documents.</string>
    <key>NSAppleEventsUsageDescription</key><string>Lets the trackpad slider read and change where you are in a song or video.</string>
</dict></plist>
PLIST
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
# Update the app in place. Recreating it can leave ghost copies in Spotlight.
mkdir -p build/Chrome.app
rsync -a --delete "$APP/" build/Chrome.app/
echo "Built build/Chrome.app"

if [[ "${1:-}" == "--install" ]]; then
    DEST=/Applications/Chrome.app
    if [[ -e "$DEST" ]] && [[ "$(defaults read "$DEST/Contents/Info" CFBundleIdentifier)" != "local.padslider" ]]; then
        echo "$DEST is a different app; not replacing it." >&2
        exit 1
    fi
    # Exact name match: Google Chrome's process is called "Google Chrome".
    pkill -x Chrome && sleep 1 || true
    mkdir -p "$DEST"
    rsync -a --delete "$APP/" "$DEST/"
    open /Applications/Chrome.app
    echo "Installed and opened /Applications/Chrome.app"
fi
