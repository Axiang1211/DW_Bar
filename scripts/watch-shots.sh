set -e
APP=$(ls -d ios/dd/Build/Products/Debug-watchsimulator/*.app | head -1); echo "$APP"
RT=$(xcrun simctl list runtimes | grep "^watchOS" | tail -1 | sed 's/.* - //')
ID=app.dwbar.ios.watchkitapp
emit() { sips -s format jpeg -s formatOptions 85 "$1" --out "${1%.png}.jpg" >/dev/null; echo "IMG-BEGIN $(basename "${1%.png}")"; base64 -i "${1%.png}.jpg" | fold -w 1000; echo "IMG-END"; }
run() { # device label
  DEV=$(xcrun simctl create "$2" "com.apple.CoreSimulator.SimDeviceType.$1" "$RT"); xcrun simctl bootstatus "$DEV" -b >/dev/null
  xcrun simctl install "$DEV" "$APP"
  shot() { xcrun simctl terminate "$DEV" $ID 2>/dev/null || true; n=$1; shift
    xcrun simctl launch "$DEV" $ID -AppleLanguages "(zh-Hant)" -AppleLocale zh_TW "$@" >/dev/null; sleep "${WAIT:-6}"
    xcrun simctl io "$DEV" screenshot "/tmp/$LABEL-$n.png" >/dev/null 2>&1; emit "/tmp/$LABEL-$n.png"; }
  LABEL=$2
  WAIT=25 shot warm -dwgallery circles
  WAIT=12 shot connect
  for p in overview battery ai; do shot "$p" -dwdemo YES -dwpage $p; done
  for g in circles battery ai both; do shot "face-$g" -dwgallery $g; done
  xcrun simctl shutdown "$DEV"
}
run Apple-Watch-Series-10-46mm w46
run Apple-Watch-SE-40mm-2nd-generation w40 || run Apple-Watch-Series-6-40mm w40
