#!/bin/bash
# Temporary: App Store pictures on simulators only (no windows, no signing). Printed as base64.
set -uo pipefail
T="$RUNNER_TEMP/dwshots"; rm -rf "$T"; mkdir -p "$T/out"; OUT="$T/out"; ID=app.dwbar.ios
best=""; bestv=""
for app in /Applications/Xcode*.app; do case "$app" in *[Bb]eta*) continue;; esac
  v="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null)" || continue
  if [ -z "$bestv" ] || [ "$(printf '%s\n%s\n' "$bestv" "$v" | sort -V | tail -1)" = "$v" ]; then best="$app"; bestv="$v"; fi; done
export DEVELOPER_DIR="$best/Contents/Developer"; xcodebuild -version
command -v xcodegen >/dev/null || { echo "xcodegen missing"; exit 1; }
(cd ios && xcodegen generate >/dev/null) || exit 1
(cd ios && xcodebuild -project DWBar.xcodeproj -scheme DWBar -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$T/dd" CODE_SIGN_IDENTITY=- build > "$T/build.log" 2>&1) || { grep -E "error:" "$T/build.log" | sort -u | head -40; tail -15 "$T/build.log"; exit 1; }
APP="$T/dd/Build/Products/Debug-iphonesimulator/DWBar.app"; WAPP="$T/dd/Build/Products/Debug-watchsimulator/DWBarWatch.app"; ls -d "$APP" "$WAPP"
DEVS=(); cleanup() { for d in "${DEVS[@]}"; do xcrun simctl shutdown "$d" 2>/dev/null; xcrun simctl delete "$d"; done; rm -rf "$T"; }; trap cleanup EXIT
pick() { # name pattern, platform → type runtime (newest runtime, last matching type)
  xcrun simctl list runtimes -j | python3 -c '
import json,sys,re
r=[x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["platform"]==sys.argv[2]]
r.sort(key=lambda x:[int(n) for n in x["version"].split(".")],reverse=True)
for x in r:
    d=[y for y in x["supportedDeviceTypes"] if re.search(sys.argv[1],y["name"])]
    d.sort(key=lambda y:[int(n) for n in re.findall(r"\d+",y["name"])])
    if d: print(d[-1]["identifier"],x["identifier"]); break' "$1" "$2"; }
fresh() { read -r type runtime < <(pick "$1" "$2"); echo "== $1: $type $runtime"; device=$(xcrun simctl create "DW Bar shots" "$type" "$runtime"); DEVS+=("$device")
  xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" -b >/dev/null
  xcrun simctl status_bar "$device" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName '' --batteryState discharging --batteryLevel 100 2>/dev/null || true
  xcrun simctl install "$device" "$3"; }
loc() { case $1 in en) echo en_US;; zh-Hans) echo zh_CN;; *) echo zh_TW;; esac; }
go() { xcrun simctl launch --terminate-running-process "$device" "$BID" -AppleLanguages "($lang)" -AppleLocale "$(loc "$lang")" -dwstore YES "$@" >/dev/null; }
snap() { xcrun simctl io "$device" screenshot ${2:+--display=$2} "$OUT/$1.png" >/dev/null 2>&1; }
emit() { for f in "$OUT"/$1; do [ -f "$f" ] || continue; n=$(basename "$f" .png)
  if [ "${2:-}" = png ]; then g="$f"; else g="$T/$n.jpg"; sips -s format jpeg -s formatOptions 92 "$f" --out "$g" >/dev/null; fi
  echo "PIC $(basename "$g")"; base64 -b 3000 -i "$g" | sed 's/^/B64 /'; echo "END $n"; done; rm -f "$OUT"/*.png "$T"/*.jpg; }
BID=$ID
pages() { # prefix, extra arguments
  P=$1; shift
  for ap in light dark; do xcrun simctl ui "$device" appearance $ap; sleep 1
    for p in overview devices widgets; do go -dwtab $p "$@"; sleep 4; snap "$P-$lang-$ap-$p"; done
    go -dwtab overview -dwdetail claude "$@"; sleep 5; snap "$P-$lang-$ap-detail"
  done; }
# iPhone, large
fresh '^iPhone \d+ Pro Max$' iOS "$APP"
lang=zh-Hant; go; sleep 15
for lang in zh-Hant en zh-Hans; do
  for ap in light dark; do xcrun simctl ui "$device" appearance $ap; sleep 1; D="$(xcrun simctl get_app_container "$device" $ID data)/Documents"; rm -f "$D"/*
    go -dwrender YES; for _ in $(seq 30); do [ -f "$D/render.txt" ] && break; sleep 1; done
    echo "== $lang $ap"; ls -la "$D" | head -20; cat "$D/render.txt"; echo
    for f in "$D"/*.png; do [ -f "$f" ] && cp "$f" "$OUT/w-$lang-$(basename "$f")"; done; done
  emit "w-*.png" png
done
echo ALLDONE; exit 0
xcrun simctl shutdown "$device"
# iPad 13", landscape
fresh '^iPad Pro 13' iOS "$APP"
lang=zh-Hant; go; sleep 15; xcrun devicectl device orientation set --device "$device" landscapeLeft 2>&1 | tail -1; sleep 3
for lang in zh-Hant en zh-Hans; do pages pad -dwpad YES; emit "pad-*.png"; done
xcrun simctl shutdown "$device"
# Apple Watch 46 mm
fresh 'Series 1\d \(46mm\)' watchOS "$WAPP"; BID=$ID.watchkitapp
lang=zh-Hant; go -dwdemo YES; sleep 25
for lang in zh-Hant en zh-Hans; do for p in overview battery ai; do go -dwdemo YES -dwpage $p; sleep 8; snap "watch-$lang-$p"; done; emit "watch-*.png" png; done
xcrun simctl shutdown "$device"
# iPhone Duo: outer display, then the open size through Xcode's resize tool
BID=$ID; fresh 'Duo' iOS "$APP"
lang=zh-Hant; go; sleep 15
open_() { xcrun devicectl device appResize start --device "$device" --preferred-size "$1" > "$T/r.txt" 2>&1 & rp=$!; for _ in $(seq 30); do grep -q 'Session active' "$T/r.txt" && break; sleep 0.3; done; }
close_() { kill -INT $rp 2>/dev/null; wait $rp 2>/dev/null; sleep 1; }
blank() { sips -Z 300 -s format jpeg "$OUT/$1.png" --out "$T/b.jpg" >/dev/null 2>&1; [ "$(stat -f %z "$T/b.jpg" 2>/dev/null || echo 0)" -lt 5000 ]; }
for lang in zh-Hant en zh-Hans; do
  for x in light:overview dark:devices light:widgets; do xcrun simctl ui "$device" appearance ${x%:*}; go -dwtab ${x#*:}; sleep 5; snap "duo-$lang-${x#*:}" primary; done
  for x in dark:overview light:devices dark:widgets; do xcrun simctl ui "$device" appearance ${x%:*}
    for _ in 1 2 3 4; do go -dwtab ${x#*:}; sleep 1.5; open_ 951x669; sleep 5; snap "duoopen-$lang-${x#*:}" resizable; close_; blank "duoopen-$lang-${x#*:}" || break; done; done
  emit "duo*.png"
done
echo ALLDONE
