#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --arch arm64 --arch x86_64 --product GoogleExtension
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)"
PROVIDER_APP="$PWD/build/GoogleExtension.app"
rm -rf "$PROVIDER_APP"
mkdir -p "$PROVIDER_APP/Contents/MacOS" "$PROVIDER_APP/Contents/Resources"
cp "$BIN_DIR/GoogleExtension" "$PROVIDER_APP/Contents/MacOS/GoogleExtension"
"$BIN_DIR/GoogleExtension" --manifest > "$PROVIDER_APP/Contents/Resources/extension-manifest.json"
cp -R Sources/GoogleProvider/Resources/. "$PROVIDER_APP/Contents/Resources/"
cp Sources/PixelBudsBar/Resources/Placeholder-Case.svg "$PROVIDER_APP/Contents/Resources/"
cat > "$PROVIDER_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.pixelbuds.google</string>
<key>CFBundleExecutable</key><string>GoogleExtension</string>
<key>CFBundleName</key><string>Google Extension</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0.2</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --sign "$CODESIGN_IDENTITY" "$PROVIDER_APP"
else
    echo "Ad-hoc Google extension for local development and offline seed migration."
    codesign --force --sign - "$PROVIDER_APP"
fi
codesign --verify --strict "$PROVIDER_APP"
echo "Built $PROVIDER_APP"
