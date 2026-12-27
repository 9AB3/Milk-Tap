#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 ios/scripts/test_verify_archive.py -v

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
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  # On a clean hosted Mac let Simulator finish its first boot and system
  # migrations before XCTest starts its accessibility session.
  xcrun simctl bootstatus "$device" -b
fi
xcodebuild -project ios/MilkTap.xcodeproj -scheme MilkTap -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO test

# The CI runner is disposable. Only capture a fresh, isolated, synthetic history.
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  mkdir -p "$RUNNER_TEMP/milk-tap-screens"
  export SIMCTL_CHILD_MILK_TAP_UI_TEST="$(uuidgen)"
  export SIMCTL_CHILD_MILK_TAP_SCREENSHOTS=1
  export SIMCTL_CHILD_MILK_TAP_SCREEN=home
  xcrun simctl bootstatus "$device" -b
  xcrun simctl launch --terminate-running-process "$device" com.spectatore.MilkTap
  sleep 8
  for appearance in light dark; do
    xcrun simctl ui "$device" appearance "$appearance"
    sleep 5
    xcrun simctl io "$device" screenshot "$RUNNER_TEMP/milk-tap-screens/$appearance.png"
  done
  for appearance in light dark; do
    xcrun simctl ui "$device" appearance "$appearance"
    for scene in trends breakdown widgets; do
      export SIMCTL_CHILD_MILK_TAP_UI_TEST="$(uuidgen)"
      export SIMCTL_CHILD_MILK_TAP_SCREEN="$scene"
      xcrun simctl launch --terminate-running-process "$device" com.spectatore.MilkTap
      # These scenes build a two-month history before laying out Charts.
      sleep 10
      xcrun simctl io "$device" screenshot "$RUNNER_TEMP/milk-tap-screens/$appearance-$scene.png"
    done
  done
  export SIMCTL_CHILD_MILK_TAP_SCREEN=active
  export SIMCTL_CHILD_MILK_TAP_UI_TEST="$(uuidgen)"
  xcrun simctl launch --terminate-running-process "$device" com.spectatore.MilkTap
  sleep 15
  xcrun simctl io "$device" screenshot "$RUNNER_TEMP/milk-tap-screens/dark-active.png"
  # Sample the main secondary screens in dark appearance on the same device.
  export SIMCTL_CHILD_MILK_TAP_PARTNER_UI_TEST=1
  for scene in editor settings partner guide controls export restore privacy; do
    export SIMCTL_CHILD_MILK_TAP_UI_TEST="$(uuidgen)"
    export SIMCTL_CHILD_MILK_TAP_SCREEN="$scene"
    xcrun simctl launch --terminate-running-process "$device" com.spectatore.MilkTap
    sleep 5
    xcrun simctl io "$device" screenshot "$RUNNER_TEMP/milk-tap-screens/dark-$scene.png"
  done
fi
