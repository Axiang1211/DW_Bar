#!/bin/bash
# The Mac App Store provisioning profile, made by the Xcode account on the Mac mini: export an
# empty app with the same bundle ID and take the profile Xcode put into it (as DeskD does).
# Usage: mas-profile.sh <output file>. Work files stay in a temporary folder of their own.
set -euo pipefail
team=F3GFHJP3CN
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d "${RUNNER_TEMP:-/private/tmp}/dwbar-profile.XXXX")"
command -v xcodegen >/dev/null || { echo '::error::xcodegen is not installed'; exit 1; }
cd "$work"
cat > App.swift <<'S'
import SwiftUI
@main struct Stub: App { var body: some Scene { WindowGroup { Text("DW Bar") } } }
S
cat > project.yml <<Y
name: Stub
targets:
  Stub:
    type: application
    platform: macOS
    deploymentTarget: "13.0"
    sources: [App.swift]
    entitlements: { path: Stub.entitlements, properties: { com.apple.security.app-sandbox: true } }
    settings:
      PRODUCT_BUNDLE_IDENTIFIER: app.dwbar.ios
      DEVELOPMENT_TEAM: $team
      CODE_SIGN_STYLE: Automatic
      GENERATE_INFOPLIST_FILE: YES
      MARKETING_VERSION: 0.0.1
      CURRENT_PROJECT_VERSION: 1
      INFOPLIST_KEY_LSApplicationCategoryType: public.app-category.utilities
Y
cat > export.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>teamID</key><string>$team</string><key>signingStyle</key><string>automatic</string></dict></plist>
P
xcodegen generate --quiet
# Archived unsigned: automatic development signing would need a registered Mac. The export signs it.
xcodebuild archive -quiet -project Stub.xcodeproj -scheme Stub -configuration Release -destination 'generic/platform=macOS' -archivePath stub.xcarchive CODE_SIGNING_ALLOWED=NO
codesign --force --sign - --entitlements Stub.entitlements stub.xcarchive/Products/Applications/Stub.app
xcodebuild -exportArchive -quiet -archivePath stub.xcarchive -exportOptionsPlist export.plist -exportPath export -allowProvisioningUpdates
pkgutil --expand-full "$(ls export/*.pkg | head -1)" expanded
profile="$(find expanded -name embedded.provisionprofile | head -1)"
[ -n "$profile" ] || { echo '::error::the exported app has no provisioning profile'; exit 1; }
cp "$profile" "$out"
echo "Profile: $(security cms -D -i "$out" 2>/dev/null | plutil -extract Name raw -o - -)"
