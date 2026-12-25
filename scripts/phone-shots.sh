# Preview only: the DeepSeek sign-in on an iPhone simulator, against stand-in servers on localhost.
for i in 1 2 3; do command -v xcodegen >/dev/null && break; brew install xcodegen >/dev/null && break; sleep 15; done
python3 - <<'P'
def sub(p,*prs):
    s=open(p).read()
    for a,b in prs:
        assert a in s,(p,a); s=s.replace(a,b,1)
    open(p,'w').write(s)
sub('ios/Shared/Model.swift',('https://dwbar.app.dreamsworld.top")!','http://127.0.0.1:8799")!'))
sub('ios/Shared/PhoneAI.swift',('https://api.deepseek.com/user/balance','http://127.0.0.1:8798/user/balance'))
sub('ios/App/DWBarApp.swift',('        PhoneLink.shared.start()\n','''        if let j = ProcessInfo.processInfo.environment["DW_SESSION"], let t = try? JSONDecoder().decode(TokenResponse.self, from: Data(j.utf8)) {
            Auth.shared.save(Session(t, method: "google"))
        }
        PhoneLink.shared.start()
'''),('            ContentView()\n                .environmentObject(model)','            Group { if CommandLine.arguments.contains("-dwgallery") { WidgetGallery() } else { ContentView() } }\n                .environmentObject(model)'))
s=open('ios/project.yml').read()
s=s.replace('        CFBundleDisplayName: DW Bar\n        CFBundleDevelopmentRegion','        CFBundleDisplayName: DW Bar\n        NSAppTransportSecurity: {NSAllowsArbitraryLoads: true}\n        CFBundleDevelopmentRegion')
s=s.replace('      - App\n      - Shared\n','      - App\n      - Shared\n      - path: PreviewWidget\n',1)
s+='''  PhoneUITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [PhoneUITests]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: app.dwbar.ios.phoneuitests
        GENERATE_INFOPLIST_FILE: YES
        TEST_TARGET_NAME: DWBar
    dependencies:
      - target: DWBar
schemes:
  PhoneUI:
    build:
      targets: {DWBar: all, PhoneUITests: [test]}
    test:
      targets: [PhoneUITests]
'''
open('ios/project.yml','w').write(s)
P
mkdir ios/PreviewWidget; cp ios/Widget/*.swift ios/PreviewWidget/; sed -i '' 's/^@main$//' ios/PreviewWidget/DWBarWidget.swift
mkdir -p /tmp/ui; chmod 777 /tmp/ui
RT=$(xcrun simctl list runtimes | grep "^iOS" | tail -1 | sed 's/.* - //')
D=""; for t in iPhone-17-Pro iPhone-16-Pro iPhone-18-Pro iPhone-15; do D=$(xcrun simctl create p com.apple.CoreSimulator.SimDeviceType.$t "$RT" 2>/dev/null) && { echo "$t $RT"; break; }; done
xcrun simctl boot "$D"; (xcrun simctl bootstatus "$D" -b >/dev/null) & B=$!
node scripts/devserver.mjs > /tmp/server.log 2>&1 &
node scripts/deepseek-mock.mjs > /tmp/ds.log 2>&1 &
(cd ios && xcodegen generate >/dev/null && xcodebuild build-for-testing -project DWBar.xcodeproj -scheme PhoneUI -configuration Debug -derivedDataPath dd -destination "id=$D" CODE_SIGN_IDENTITY=- > build.log 2>&1) || { grep -E "error:" ios/build.log | sort -u; tail -5 ios/build.log; exit 1; }
wait $B
xcrun simctl status_bar "$D" override --time 9:41 --batteryState charged --batteryLevel 100 2>/dev/null
(cd ios && xcodebuild test-without-building -project DWBar.xcodeproj -scheme PhoneUI -derivedDataPath dd -destination "id=$D" > /tmp/test.log 2>&1); R=$?
grep -E "error:|Test Case|passed|failed" /tmp/test.log | cut -c1-300
echo "== deepseek"; cat /tmp/ds.log; echo "== server"; cut -c1-300 /tmp/server.log | tail -20; echo "balance in uploads: $(grep -c balance /tmp/server.log)"
G=$(xcrun simctl get_app_container "$D" app.dwbar.ios groups | awk '{print $2}' | head -1); echo "== log"; cat "$G"/logs/app.log; echo "key in log: $(grep -c 'sk-' "$G"/logs/app.log)"
for f in /tmp/ui/*.png; do sips -Z 1100 -s format jpeg -s formatOptions 82 "$f" --out "${f%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${f%.png}")"; base64 -i "${f%.png}.jpg" | fold -w 1000; echo "IMG-END"; done
exit $R
