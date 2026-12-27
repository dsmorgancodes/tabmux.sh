#!/bin/sh
# Builds build/tabmux.app. The release script and tests change it with TABMUX_* settings.
set -eu
cd "$(dirname "$0")/.."
. scripts/keychain.sh
. scripts/public-keys.env
app=${TABMUX_OUT:-build/tabmux.app}
version=${TABMUX_VERSION:-$(cat VERSION)}
id=${TABMUX_ID:-sh.tabmux.app}
feed=${TABMUX_FEED:-https://tabmux.sh/appcast.xml}
license_key=${TABMUX_LICENSE_KEY:-$LICENSE_PUBLIC_KEY}
architectures=${TABMUX_ARCHITECTURES:-}

# shellcheck disable=SC2086
swift build -c release --product TabmuxApp $architectures
# shellcheck disable=SC2086
built=$(swift build -c release --show-bin-path $architectures)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$built/TabmuxApp" "$app/Contents/MacOS/tabmux"
cp Resources/AppIcon.icns LICENSE.md "$app/Contents/Resources/"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
ditto "$built/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
# Only sandboxed apps need these.
rm -rf "$app/Contents/Frameworks/Sparkle.framework/XPCServices" \
  "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/tabmux" 2>/dev/null

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>tabmux</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleName</key><string>tabmux</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>$id</string>
    <key>CFBundleURLSchemes</key><array><string>${TABMUX_SCHEME:-tabmux}</string></array>
  </dict></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSHumanReadableCopyright</key><string>© 2026 NerdyPros</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUFeedURL</key><string>$feed</string>
  <key>SUPublicEDKey</key><string>$UPDATE_PUBLIC_KEY</string>
  <key>TabmuxLicenseKey</key><string>$license_key</string>
</dict>
</plist>
PLIST

# Every version is signed with the same certificate, so macOS keeps the permission.
unlock_keychain
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
for part in "$sparkle/Autoupdate" "$sparkle/Updater.app" "$app/Contents/Frameworks/Sparkle.framework" "$app"; do
  codesign --force --sign "$identity" --keychain "$keychain" "$part" 2>/dev/null
done
codesign --verify --deep --strict "$app"
echo "Built $app ($version)"
