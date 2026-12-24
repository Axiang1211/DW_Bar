set -x
for i in 1 2 3; do command -v xcodegen >/dev/null && break; brew install xcodegen >/dev/null && break; sleep 10; done
set +x
RT=$(xcrun simctl list runtimes | grep "^watchOS" | tail -1 | sed 's/.* - //')
D=$(xcrun simctl create w com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-10-46mm "$RT")
(xcrun simctl bootstatus "$D" -b >/dev/null) & B=$!
(cd ios && xcodegen generate >/dev/null && xcodebuild build-for-testing -project DWBar.xcodeproj -scheme WatchUI -configuration Debug -derivedDataPath dd -destination 'generic/platform=watchOS Simulator' CODE_SIGN_IDENTITY=- > build.log 2>&1) || { grep -E "error:" ios/build.log; tail -30 ios/build.log; exit 1; }
wait $B; date
W=ios/dd/Build/Products/Debug-watchsimulator/DWBarWatch.app; ID=app.dwbar.ios.watchkitapp
xcrun simctl install "$D" "$W"
xcrun simctl launch "$D" $ID -AppleLanguages "(zh-Hant)" -dwgallery ai -dwdemo YES; sleep 20
xcrun simctl launch --terminate-running-process "$D" $ID -AppleLanguages "(zh-Hant)" -dwdemo YES; sleep 8
G=$(xcrun simctl get_app_container "$D" $ID groups | awk '{print $2}' | head -1); ls -la "$G" "$G/logos"
mkdir -p /tmp/ui; chmod 777 /tmp/ui
(cd ios && xcodebuild test-without-building -project DWBar.xcodeproj -scheme WatchUI -derivedDataPath dd -destination "id=$D" > /tmp/test.log 2>&1); grep -vE "^\s*$" /tmp/test.log | cut -c1-260 | tail -330
DATA=$(xcrun simctl getenv "$D" HOME); echo "HOME $DATA"
find "$DATA/Library" -ipath "*nanotimekit*" | head -60
find "$DATA/Library" -ipath "*chrono*" | grep -i dwbar | head -20
for f in $(find "$DATA/Library" -ipath "*nanotimekit*" -type f \( -name "*.json" -o -name "*.plist" \) | head -14); do echo "== $f"; plutil -p "$f" 2>/dev/null | head -60 || head -c 1500 "$f"; done
for f in /tmp/ui/*.png; do sips -Z 260 -s format jpeg -s formatOptions 70 "$f" --out "${f%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${f%.png}")"; base64 -i "${f%.png}.jpg" | fold -w 1000; echo "IMG-END"; done
