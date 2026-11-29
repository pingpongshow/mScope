#!/bin/bash
# Builds mScope.app in this folder.  Usage: ./build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="mScope.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/mScope "$APP/Contents/MacOS/mScope"
cp Support/Info.plist "$APP/Contents/Info.plist"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $(pwd)/$APP"
if [ "${1:-}" = "--run" ]; then open "$APP"; fi
