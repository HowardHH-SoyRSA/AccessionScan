#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sim=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices = [d for os,ds in json.load(sys.stdin)["devices"].items() if ".iOS-" in os for d in ds if d["name"].startswith("iPhone")]
if not devices: sys.exit("No iPhone simulator runtime available")
device = next((d for d in devices if d["name"]=="iPhone 13 mini"),devices[-1])
print(device["name"],file=sys.stderr)
print(device["udid"])')
xcrun simctl bootstatus "$sim" -b
xcodebuild -quiet -project ios/AccessionScan.xcodeproj -scheme AccessionScan \
  -configuration Debug -destination "platform=iOS Simulator,id=$sim" -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
app=build/Build/Products/Debug-iphonesimulator/AccessionScan.app
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
xcrun simctl install "$sim" "$app"
file="$(xcrun simctl get_app_container "$sim" "$bundle" data)/Documents/smoke.txt"
if [[ -e "$file" ]]; then : > "$file"; fi
xcrun simctl launch --terminate-running-process "$sim" "$bundle" --verify-reader
for i in {1..75}; do
  if [[ -s "$file" ]]; then
    head -c 1500 "$file"
    grep -Fq 'PASS Cal-0 7061' "$file"
    exit
  fi
  sleep 1
done
echo "No response from the simulated iPhone"
exit 1
