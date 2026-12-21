#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Select an installed iPhone rather than relying on Xcode's marketing names.
device=${SIMULATOR_ID:-$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if ".iOS-" not in runtime or int(runtime.split(".iOS-")[1].split("-")[0]) < 17:
        continue
    for item in devices[runtime]:
        if item["name"].startswith("iPhone"):
            print(item["udid"])
            sys.exit(0)
sys.exit("Install an iOS 17+ iPhone simulator in Xcode.")
')}
xcodebuild -project ios/MilkTap.xcodeproj -scheme MilkTap -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO test
