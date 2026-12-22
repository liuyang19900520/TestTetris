#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p artifacts
xcodebuild -version
swift --version
xcrun simctl list devices available -j > artifacts/devices.json
device=$(python3 - <<'PY'
import json,os,re
ds=json.load(open('artifacts/devices.json'))['devices']
choices=[(tuple(map(int,re.findall(r'\d+',runtime))),d['name'].endswith(' Pro'),d['udid']) for runtime,devices in ds.items() if '.iOS-' in runtime for d in devices if d['name'].startswith('iPhone') and d.get('isAvailable',True)]
if os.environ.get('STARWELL_STOREFRONT') == '1':
    medium = {'iPhone 17 Pro', 'iPhone 16 Pro', 'iPhone 15 Pro', 'iPhone 14 Pro', 'iPhone 16', 'iPhone 15'}
    choices = [(tuple(map(int, re.findall(r'\d+', runtime))), d['name'], d['udid'])
               for runtime, devices in ds.items() for d in devices
               if '.iOS-' in runtime and d['name'] in medium and d.get('isAvailable', True)]
if not choices: raise SystemExit('No available iPhone simulator runtime for this job')
print(max(choices)[2])
PY
)
echo "Simulator $device"
if [[ -f Package.swift ]]; then
    swift test
    swift run -c release StarTrain smoke --steps 2048 --output artifacts/smoke
    test -s artifacts/smoke/summary.json
elif [[ -d Sources || -d iOS || -d Models ]]; then
    echo "Missing root Package.swift" >&2
    exit 1
elif [[ ${1:-} == --require-app ]]; then
    echo "No app to deliver" >&2
    exit 1
else
    echo "SPEC ONLY | Xcode and simulator discovery passed. No Swift app tests ran." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
    exit 0
fi
if [[ ! -e iOS/Starwell.xcodeproj/project.pbxproj ]]; then
    [[ ! -d iOS && ${1:-} != --require-app ]] || { echo "Missing iOS project" >&2; exit 1; }
    echo "SWIFT ONLY | iOS app not yet implemented." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
    exit 0
fi
args=(-project iOS/Starwell.xcodeproj -scheme Starwell -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$PWD/.derived" CODE_SIGNING_ALLOWED=NO)
out="$PWD/artifacts/Tests-$(date +%s).xcresult"
xcodebuild "${args[@]}" -configuration Debug -parallel-testing-enabled NO -resultBundlePath "$out" test
xcrun xcresulttool get test-results summary --path "$out" > artifacts/summary.json
python3 - <<'PY'
import json
s=json.load(open('artifacts/summary.json'))
if not s.get('passedTests') or s.get('failedTests') or s.get('skippedTests'): raise SystemExit("Require executed, passing tests without skips")
PY
xcodebuild "${args[@]}" -configuration Release build
app="$PWD/.derived/Build/Products/Release-iphonesimulator/Starwell.app"
test -d "$app"
if [[ -f Models/value-v1.json ]]; then
    cmp Models/value-v1.json "$app/value-v1.json"
    cmp Models/manifest.json "$app/manifest.json"
fi
ditto -c -k --keepParent "$app" artifacts/Starwell-Simulator.zip
echo "APP | Debug tests and Release simulator build passed." | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
