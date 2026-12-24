# Preview only. MODE = before | after | nike
for i in 1 2 3; do command -v xcodegen >/dev/null && break; brew install xcodegen >/dev/null && break; sleep 10; done
if [ "$MODE" = before ]; then git fetch -q --depth 1 origin main; git checkout -q FETCH_HEAD -- ios/WatchWidget ios/WatchShared ios/Shared; git checkout -q FETCH_HEAD -- ios/Watch 2>/dev/null; rm -f ios/WatchWidget/Variants.swift; sed -i "" "s/if phase != .signedIn { WidgetCenter/if true { WidgetCenter/; s/            phase = .demo/            WidgetCenter.shared.invalidateConfigurationRecommendations(); phase = .demo/" ios/Watch/DWBarWatchApp.swift; fi
python3 - <<'P'
p='ios/Shared/WidgetFeed.swift'; s=open(p).read()
s=s.replace('''        let store = CloudStore.shared
        guard Auth''','''        let store = CloudStore.shared
        switch try? String(contentsOf: CloudStore.container!.appendingPathComponent("force.txt"), encoding: .utf8) {
        case "signedout": return .signedOut
        case "waiting": return .waiting(nil)
        case "hang": if network { try? await Task.sleep(nanoseconds: 600_000_000_000) }
        default: break
        }
        guard Auth''',1); open(p,'w').write(s)
P
RT=$(xcrun simctl list runtimes | grep "^watchOS" | tail -1 | sed 's/.* - //')
D=$(xcrun simctl create w com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-10-46mm "$RT")
xcrun simctl boot "$D"; DATA=$(xcrun simctl getenv "$D" HOME)
(xcrun simctl bootstatus "$D" -b >/dev/null) & B=$!
(cd ios && xcodegen generate >/dev/null && xcodebuild build-for-testing -project DWBar.xcodeproj -scheme WatchUI -configuration Debug -derivedDataPath dd -destination 'generic/platform=watchOS Simulator' CODE_SIGN_IDENTITY=- > build.log 2>&1) || { grep -E "error:" ios/build.log | sort -u; tail -5 ios/build.log; exit 1; }
wait $B; DATA=$(xcrun simctl getenv "$D" HOME); date
W=ios/dd/Build/Products/Debug-watchsimulator/DWBarWatch.app; ID=app.dwbar.ios.watchkitapp
xcrun simctl spawn "$D" defaults write -g AppleLanguages -array zh-Hant; xcrun simctl spawn "$D" defaults write -g AppleLocale zh_TW
xcrun simctl install "$D" "$W"
xcrun simctl launch "$D" $ID -dwgallery ai -dwdemo YES; sleep 18
G=$(xcrun simctl get_app_container "$D" $ID groups | awk '{print $2}' | head -1); (cd "$G/logos" && sips -g pixelWidth *.png | grep -B1 pixel)
xcrun simctl launch --terminate-running-process "$D" $ID -dwdemo YES; sleep 14
mkdir -p /tmp/ui; chmod 777 /tmp/ui
k=0
state() { # name force spec
  printf "%s" "$2" > "$G/force.txt"
  xcrun simctl shutdown "$D"; python3 scripts/faces.py "$DATA" "$3"
  xcrun simctl boot "$D"; xcrun simctl bootstatus "$D" -b >/dev/null; sleep ${WAIT:-22}
  k=$((k+1)); xcrun simctl io "$D" screenshot "/tmp/ui/$(printf %02d $k)-$1.png" >/dev/null 2>&1; }
A='電量最低|最快用完|ThinkPad|Claude'
if [ "$MODE" = nike ]; then
  echo "Health and Fitness|Nike Hybrid" > /tmp/ui-face.txt
  (cd ios && xcodebuild test-without-building -project DWBar.xcodeproj -scheme WatchUI -derivedDataPath dd -destination "id=$D" > /tmp/test.log 2>&1); grep -E "GROUP|error:|Test Case|label:.*[Nn]ike" /tmp/test.log | cut -c1-200 | tail -40
  for f in "$DATA"/Library/NanoTimeKit/CollectionStores/GlobalStores/LibraryFaces/Faces/*/face.json; do echo "== face"; cat "$f"; echo; done
  plutil -p "$DATA"/Library/NanoTimeKit/CollectionStores/GlobalStores/LibraryFaces/manifest.plist
  open -a Simulator --args -CurrentDeviceUDID "$D"; sleep 12
  for m in Device Features Debug I/O; do echo "MENU $m"; osascript -e "tell application \"System Events\" to tell process \"Simulator\" to get name of every menu item of menu 1 of menu bar item \"$m\" of menu bar 1" 2>&1; done
else
  I='{"face":"infograph","slots":{"top left":"電量最低的裝置","top right":"最快用完的 AI","bottom left":"ThinkPad","bottom right":"Claude"}}'
  S='{"face":"shiba","slots":{"top":"電量最低的裝置","center":"Claude","bottom":"電量＋AI"}}'
  state info-demo demo "$I"; state shiba-demo demo "$S"
  if [ "$MODE" = after ]; then
    state var1 demo '{"face":"infograph","slots":{"top left":"VA","top right":"VB","bottom left":"VC","bottom right":"VD"}}'
    state var2 demo '{"face":"infograph","slots":{"top left":"VE","top right":"VF","bottom left":"VG","bottom right":"VH"}}'
    grep -o "nothing" /dev/null
  fi
  state info-signedout signedout "$I"; state shiba-signedout signedout "$S"
  xcrun simctl spawn "$D" log show --last 9m --style compact --info --debug --predicate 'subsystem == "com.apple.chrono"' 2>/dev/null | grep -iE "archiv.*(fail|large)|too large" | cut -c1-360 | sort -u -k6 | head -20
fi
for f in /tmp/ui/*.png; do sips -s format jpeg -s formatOptions 85 "$f" --out "${f%.png}.jpg" >/dev/null; [ "$MODE" = nike ] && sips -Z 260 "${f%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${f%.png}")"; base64 -i "${f%.png}.jpg" | fold -w 1000; echo "IMG-END"; done
