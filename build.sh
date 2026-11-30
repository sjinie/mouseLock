#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/MouseLock.app
mkdir -p "$app/Contents/MacOS" build/module-cache
swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -module-cache-path build/module-cache Sources/*.swift -o "$app/Contents/MacOS/MouseLock"
cp Info.plist "$app/Contents/"
codesign --force --sign "${MOUSELOCK_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
