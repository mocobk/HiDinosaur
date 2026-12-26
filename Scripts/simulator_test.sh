#!/bin/bash
# Supply two available simulator UDIDs. No real camera or photo library is used.
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${1:?iPhone simulator UDID}
pad=${2:?iPad simulator UDID}
dir=ios-e2e-output
mkdir -p "$dir"
project=iOS/HiDinosaurIOS.xcodeproj
app=iOS/build/Debug-iphonesimulator/HiDinosaur.app
bundle=com.hidinosaur.island.ios
xcodebuild -project "$project" -target HiDinosaurIOS -configuration Debug -sdk iphonesimulator build CODE_SIGNING_ALLOWED=NO > "$dir/build.log"
for pair in "iphone/$phone" "ipad/$pad"; do
    device=${pair#*/}
    name=${pair%/*}
    xcrun simctl bootstatus "$device" -b
    xcrun simctl install "$device" "$app"
    container=$(xcrun simctl get_app_container "$device" "$bundle" data)
    report="$container/Documents/ios-autotest-output/ios-autotest-report.json"
    if [[ -f "$report" ]]; then mv "$report" "$dir/$name-last.json"; fi
    xcrun simctl launch --terminate-running-process "$device" "$bundle" --autotest
    for step in {1..70}; do
        if [[ -s "$report" ]]; then break; fi
        sleep 1
    done
    cp "$report" "$dir/ios-autotest-$name-report.json"
    python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["device"],r["passed"],r["failed"]); assert r["passed"] == 38 and r["failed"] == 0' "$report"
    xcrun simctl terminate "$device" "$bundle"
done
for pair in "iphone/$phone" "ipad/$pad"; do
    device=${pair#*/}
    name=${pair%/*}
    mkdir -p "$dir/$name"
    xcodebuild -project "$project" -scheme HiDinosaurIOS -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/ui -parallel-testing-enabled NO test CODE_SIGNING_ALLOWED=NO > "$dir/$name.log"
    grep 'Test Case .* passed (' "$dir/$name.log"
    sed -n 's/^SCREENSHOT_PATH: //p' "$dir/$name.log" | while read -r screen; do cp "$screen" "$dir/$name/"; done
done
python3 - <<'PY'
import json,pathlib,re
folder=pathlib.Path('ios-e2e-output')
checks={}
for d in ['iphone','ipad']:
    log=(folder/f'{d}.log').read_text()
    passed=re.findall(r"Test Case '.*? (test\w+)\]' passed",log)
    assert len(passed)==8 and '** TEST SUCCEEDED **' in log
    checks[d]=passed
(folder/'ios-uitest-report.json').write_text(json.dumps(dict(failed=0,devices=list(checks),passed=checks),indent=2))
PY
swift run -c release hidinosaur-ios-e2e "$dir"
