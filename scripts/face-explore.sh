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
(cd ios && xcodebuild test-without-building -project DWBar.xcodeproj -scheme WatchUI -derivedDataPath dd -destination "id=$D" > /tmp/test.log 2>&1); grep -vE "^\s*$" /tmp/test.log | cut -c1-260 | tail -700
DATA=$(xcrun simctl getenv "$D" HOME); echo "HOME $DATA"
N="$DATA/Library/NanoTimeKit"
find "$N/CollectionStores/GlobalStores/LibraryFaces" -type f | while read -r f; do echo "== ${f#$N}"; plutil -p "$f" 2>/dev/null | head -150 || head -c 300 "$f"; done
find "$N/ComplicationCollectionStores" -type f -path "*dwbar*" | head -30 | while read -r f; do echo "== ${f#$N}"; plutil -p "$f" 2>/dev/null | cut -c1-300 | head -60 || head -c 300 "$f"; done
echo "== chrono"; find "$DATA" -type f 2>/dev/null | grep -i chrono | grep -i dw | head -40 | sed "s#$DATA##"
echo "== log"; xcrun simctl spawn "$D" log show --last 12m --style compact --predicate 'process == "DWBarWatchWidget" OR (eventMessage CONTAINS "dwbar" AND (eventMessage CONTAINS[c] "fail" OR eventMessage CONTAINS[c] "error"))' 2>/dev/null | grep -iE "archiv|too large|fail|error" | cut -c1-420 | sort -u -k5 | head -60
for f in /tmp/ui/*.png; do sips -Z 260 -s format jpeg -s formatOptions 70 "$f" --out "${f%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${f%.png}")"; base64 -i "${f%.png}.jpg" | fold -w 1000; echo "IMG-END"; done
