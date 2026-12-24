# Preview only. MODE = before | after | nike
for i in 1 2 3; do command -v xcodegen >/dev/null && break; brew install xcodegen >/dev/null && break; sleep 10; done
if [ "$MODE" = before ]; then git fetch -q --depth 1 origin main; git checkout -q FETCH_HEAD -- ios/WatchWidget ios/WatchShared ios/Shared; git checkout -q FETCH_HEAD -- ios/Watch 2>/dev/null; sed -i "" "s/if phase != .signedIn { WidgetCenter/if true { WidgetCenter/; s/            phase = .demo/            WidgetCenter.shared.invalidateConfigurationRecommendations(); phase = .demo/" ios/Watch/DWBarWatchApp.swift; fi
echo "JOB $MODE $STATE"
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
xcrun simctl list devicetypes | grep -i "watch" | sed "s/.*SimDeviceType.//" | tr "\n" " "
D=""
if [ "$TYPE" = small ]; then
  for t in $(xcrun simctl list devicetypes | grep -E "\((40|41|42)mm\)" | sed 's/.*(com/com/; s/)$//' | tail -r); do D=$(xcrun simctl create w "$t" "$RT" 2>/dev/null) && { echo "SMALL $t"; case "$t" in *40mm*|*42mm*) break;; esac; }; done
else D=$(xcrun simctl create w com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-10-46mm "$RT"); fi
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
for i in $(seq 1 25); do n=$(ls -d "$DATA"/Library/NanoTimeKit/ComplicationCollectionStores/GlobalStores/WidgetComplications/ComplicationDescriptors/app.dwbar.ios.watchkitapp/* 2>/dev/null | wc -l); [ "$n" -gt 8 ] && break; sleep 3; done; echo "choices $n"
I='{"face":"infograph","slots":{"top left":"電量最低的裝置","top right":"最快用完的 AI","bottom left":"ThinkPad","bottom right":"Claude"}}'
I2='{"face":"infograph","slots":{"top left":"iPhone","top right":"Apple Watch","bottom left":"Antigravity","bottom right":"Codex"}}'
S='{"face":"shiba","slots":{"top":"電量最低的裝置","center":"Claude","bottom":"電量＋AI"}}'
S2='{"face":"shiba","slots":{"top":"最快用完的 AI","center":"iPhone","bottom":"電量最低的裝置"}}'
S3='{"face":"shiba","slots":{"top":"iPad","center":"Codex","bottom":"Claude"}}'
if [ "$MODE" = editor ]; then echo "Data Rich|Infograph" > /tmp/ui-face.txt; (cd ios && xcodebuild test-without-building -project DWBar.xcodeproj -scheme WatchUI -derivedDataPath dd -destination "id=$D" > /tmp/test.log 2>&1); grep -E "error:|Test Case" /tmp/test.log | cut -c1-200; STATE=none; fi
F=$STATE; [ "$F" = demo ] || WAIT=14
[ "$F" = none ] || { state info $F "$I"; state shiba $F "$S"; }
if [ "$F" = demo ]; then state info2 $F "$I2"; state shiba2 $F "$S2"; state shiba3 $F "$S3"
fi
for f in $(ls ~/Library/Logs/DiagnosticReports/DWBarWatch*.ips 2>/dev/null | head -2); do echo "== crash $f"; python3 - "$f" <<'P'
import sys,json
t=open(sys.argv[1]).read().split('\n',1)[1]; j=json.loads(t)
print(j.get('exception'),j.get('termination'),j.get('asi'))
im=j['usedImages']
for th in j['threads']:
    if th.get('triggered'):
        for f in th['frames'][:24]: print(im[f['imageIndex']].get('name'),f.get('symbol'),f.get('sourceFile'),f.get('sourceLine'))
P
done
for f in /tmp/ui/*.png; do sips -s format jpeg -s formatOptions 85 "$f" --out "${f%.png}.jpg" >/dev/null; [ "$MODE" = nike ] && sips -Z 260 "${f%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${f%.png}")"; base64 -i "${f%.png}.jpg" | fold -w 1000; echo "IMG-END"; done
