#!/bin/bash
# Build, sign and pack the Mac App Store version on the Mac mini. Uploads nothing.
# Usage (from the repository root, after npm ci): BUILD_NUMBER=<n> src-tauri/appstore/build.sh
# BUILD_NUMBER has to be higher than the last Mac build in App Store Connect.
# Result: target/appstore/DW-Bar-appstore.pkg
set -euo pipefail
: "${BUILD_NUMBER:?set BUILD_NUMBER}"
cd "$(dirname "$0")/../.."
identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Distribution: .*\)"/\1/p' | head -1)"
installer="$(security find-identity -v | sed -n 's/.*"\(3rd Party Mac Developer Installer: .*\)"/\1/p' | head -1)"
[ -n "$identity" ] && [ -n "$installer" ] || { echo '::error::the App Store certificates are not in the keychain'; exit 1; }
src-tauri/appstore/mas-profile.sh src-tauri/appstore/embedded.provisionprofile

# Only in the store version: its languages, and "no encryption of its own" (HTTPS only), as in the iPhone app.
cp src-tauri/Info.plist "${TMPDIR:-/tmp}/dwbar-info.plist"
trap 'cp "${TMPDIR:-/tmp}/dwbar-info.plist" src-tauri/Info.plist' EXIT
plutil -replace CFBundleLocalizations -json '["zh-Hant","zh-Hans","en"]' src-tauri/Info.plist
plutil -replace ITSAppUsesNonExemptEncryption -bool false src-tauri/Info.plist

APPLE_SIGNING_IDENTITY="$identity" npx tauri build --target universal-apple-darwin --bundles app \
  --config src-tauri/tauri.appstore.json --config "{\"bundle\":{\"macOS\":{\"bundleVersion\":\"$BUILD_NUMBER\"}}}" \
  -- --no-default-features --features appstore --target-dir "$PWD/target"

app="target/universal-apple-darwin/release/bundle/macos/DW Bar.app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - | grep -q '"com.apple.security.app-sandbox":true'
test -f "$app/Contents/embedded.provisionprofile"
lipo -archs "$app/Contents/MacOS/dw-bar"
for k in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion LSApplicationCategoryType; do echo "$k $(plutil -extract $k raw -o - "$app/Contents/Info.plist")"; done
mkdir -p target/appstore
productbuild --component "$app" /Applications --sign "$installer" target/appstore/DW-Bar-appstore.pkg
pkgutil --check-signature target/appstore/DW-Bar-appstore.pkg | head -3
