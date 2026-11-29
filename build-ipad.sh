#!/bin/bash
# Builds the iPad app for the simulator.  Usage: ./build-ipad.sh [--run] ["Simulator name"]
# For a real iPad: run `xcodegen`, open mScope.xcodeproj, pick your team under Signing, and run.
set -euo pipefail
cd "$(dirname "$0")"
RUN=0; [ "${1:-}" = "--run" ] && { RUN=1; shift; }
SIM="${1:-iPad Pro 11-inch (M4)}"
UDID=$(xcrun simctl list devices available | grep -F "$SIM (" | tail -1 | grep -oE '[0-9A-F-]{36}')
[ -n "$UDID" ] || { echo "No simulator named '$SIM' (see: xcrun simctl list devices available)"; exit 1; }
xcodegen generate --quiet
xcodebuild -project mScope.xcodeproj -scheme mScope-iPad -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath .build/ipad build -quiet
APP=".build/ipad/Build/Products/Debug-iphonesimulator/mScope.app"
echo "Built $(pwd)/$APP"
if [ $RUN = 1 ]; then
  xcrun simctl boot "$UDID" 2>/dev/null || true
  open -a Simulator
  xcrun simctl install "$UDID" "$APP"
  xcrun simctl launch "$UDID" local.mscope.ipad
fi
