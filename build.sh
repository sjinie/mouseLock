#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/MouseLock.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/module-cache
if [[ ! -f Resources/AppIcon.icns ]]; then
  swift -module-cache-path build/module-cache scripts/generate-icon.swift
fi
swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -module-cache-path build/module-cache \
  Sources/*.swift -framework AppKit -framework SwiftUI -framework Carbon \
  -framework ApplicationServices -framework ServiceManagement -framework Security \
  -o "$app/Contents/MacOS/MouseLock"
cp Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
identity="${MOUSELOCK_SIGN_IDENTITY:-}"
identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
if [[ -z "$identity" ]]; then
  identity="$(printf '%s\n' "$identities" | sed -nE 's/.*"(Developer ID Application:[^"]+)".*/\1/p' | head -n 1)"
fi
if [[ -z "$identity" ]]; then
  identity="$(printf '%s\n' "$identities" | sed -nE 's/.*"(Apple Development:[^"]+)".*/\1/p' | head -n 1)"
fi
if [[ -z "$identity" ]]; then
  identity="$(printf '%s\n' "$identities" | sed -nE 's/.*"(MouseLock Code Signing[^"]*)".*/\1/p' | head -n 1)"
fi
if [[ -z "$identity" ]]; then
  all_identities="$(security find-identity -p codesigning 2>/dev/null || true)"
  identity="$(printf '%s\n' "$all_identities" | sed -nE 's/.*"(MouseLock Code Signing[^"]*)".*/\1/p' | head -n 1)"
  if [[ -n "$identity" ]]; then
    echo "Note: signing with local certificate '$identity' (not yet marked Always Trust for Code Signing in Keychain Access)."
  fi
fi
if [[ -z "$identity" ]]; then
  identity=-
  echo "Warning: no trusted signing identity found; using ad-hoc signing. Run ./scripts/setup-cert.sh or set MOUSELOCK_SIGN_IDENTITY for stable signing."
fi
if [[ "$identity" == "-" ]]; then
  codesign --force --sign - "$app"
else
  flags=(--force --options runtime --entitlements Entitlements.plist --sign "$identity")
  if [[ "$identity" == Developer\ ID\ Application:* ]]; then flags+=(--timestamp); fi
  codesign "${flags[@]}" "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dvv "$app" 2>&1
