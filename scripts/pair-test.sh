set -e
sed -i '' 's#https://dwbar.app.dreamsworld.top")!#http://127.0.0.1:8799")!#' ios/Shared/Model.swift
python3 - <<'P'
p='ios/project.yml'; s=open(p).read()
s=s.replace('        CFBundleDisplayName: DW Bar\n        CFBundleDevelopmentRegion','        CFBundleDisplayName: DW Bar\n        NSAppTransportSecurity: {NSAllowsArbitraryLoads: true}\n        CFBundleDevelopmentRegion'); open(p,'w').write(s)
p='ios/App/DWBarApp.swift'; s=open(p).read()
s=s.replace('        PhoneLink.shared.start()\n','''        if let j = ProcessInfo.processInfo.environment["DW_SESSION"], let t = try? JSONDecoder().decode(TokenResponse.self, from: Data(j.utf8)) {
            Auth.shared.save(Session(t, method: "google"))
        }
        PhoneLink.shared.start()
''',1); open(p,'w').write(s)
P
WRT=$(xcrun simctl list runtimes | grep "^watchOS" | tail -1 | sed 's/.* - //'); PRT=$(xcrun simctl list runtimes | grep "^iOS" | tail -1 | sed 's/.* - //')
xcrun simctl list pairs; xcrun simctl list runtimes; xcrun simctl list devicetypes | grep iPhone | head -14
D=$(xcrun simctl create w com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-10-46mm "$WRT")
P=""
for t in $(xcrun simctl list devicetypes | grep "iPhone" | sed 's/.*(\(com[^)]*\))/\1/' | head -14); do
  for r in $(xcrun simctl list runtimes | grep "^iOS" | sed 's/.* - //' | tail -r); do
    X=$(xcrun simctl create p "$t" "$r" 2>/dev/null) || continue
    if xcrun simctl pair "$D" "$X" 2>/tmp/e; then P=$X; echo "paired $t $r"; break 2; fi
    echo "$t $r: $(tail -1 /tmp/e)"; xcrun simctl delete "$X"
  done
done
[ -n "$P" ] || exit 1
(xcrun simctl bootstatus "$P" -b >/dev/null) & B1=$!
(xcrun simctl bootstatus "$D" -b >/dev/null) & B2=$!
for n in 1 2 3; do command -v xcodegen >/dev/null && break; brew install xcodegen >/dev/null && break; sleep 15; done
(cd ios && xcodegen generate)
node scripts/devserver.mjs > /tmp/server.log 2>&1 & 
(cd ios; xcodebuild -project DWBar.xcodeproj -scheme DWBar -configuration Debug -derivedDataPath dd -destination 'generic/platform=iOS Simulator' CODE_SIGN_IDENTITY=- build > build.log 2>&1) || { grep -E "error:" ios/build.log; tail -30 ios/build.log; exit 1; }
IOS=ios/dd/Build/Products/Debug-iphonesimulator/DWBar.app; find $IOS -name "*.app" -o -name "*.appex"
W=ios/dd/Build/Products/Debug-watchsimulator/DWBarWatch.app
wait $B1 $B2
xcrun simctl install "$P" "$IOS"; xcrun simctl install "$D" "$W"; sleep 15
xcrun simctl list pairs
emit() { xcrun simctl io "$1" screenshot "/tmp/$2.png" >/dev/null 2>&1; sips -Z 1000 -s format jpeg -s formatOptions 80 "/tmp/$2.png" --out "/tmp/$2.jpg" >/dev/null; echo "IMG-BEGIN $2"; base64 -i "/tmp/$2.jpg" | fold -w 1000; echo "IMG-END"; }
SIMCTL_CHILD_DW_SESSION="$(cat /tmp/phone.json)" xcrun simctl launch "$P" app.dwbar.ios -AppleLanguages "(zh-Hant)"; sleep 12; emit "$P" phone
L() { xcrun simctl launch --terminate-running-process "$D" app.dwbar.ios.watchkitapp -AppleLanguages "(zh-Hant)" "$@"; }
date -u; L; for i in $(seq 1 80); do grep "GET /api/state 200" /tmp/server.log | grep -qv iphone-0001 && break; sleep 5; done; date -u; sleep 8; emit "$D" pair-overview
L -dwpage battery; sleep 20; emit "$D" pair-battery
L -dwpage ai; sleep 15; emit "$D" pair-ai
xcrun simctl launch --terminate-running-process "$P" app.dwbar.ios -AppleLanguages "(zh-Hant)"; sleep 20; emit "$P" phone2
echo "== server"; cat /tmp/server.log | cut -c1-230
for x in "$P app.dwbar.ios" "$D app.dwbar.ios.watchkitapp"; do set -- $x; G=$(xcrun simctl get_app_container "$1" "$2" groups | awk '{print $2}' | head -1); echo "== $2 $G"; cat "$G"/logs/*.log || true; ls "$G" || true; done
