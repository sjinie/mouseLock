#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
notarize=false
skip_tests=false
require_developer_id=false
notary_profile="${MOUSELOCK_NOTARY_PROFILE:-mouselock-notary}"
while (($#)); do
  case "$1" in
    --notarize) notarize=true; shift ;;
    --notary-profile) [[ $# -ge 2 ]] || { echo "--notary-profile requires a value" >&2; exit 2; }; notary_profile="$2"; shift 2 ;;
    --skip-tests) skip_tests=true; shift ;;
    --require-developer-id) require_developer_id=true; shift ;;
    -h|--help) echo "Usage: $0 [--notarize] [--notary-profile <profile>] [--skip-tests] [--require-developer-id]"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done
if [[ "$skip_tests" != true ]]; then ./test.sh; fi
./build.sh
app=build/MouseLock.app
identity="$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
if [[ "$require_developer_id" == true && "$identity" != Developer\ ID\ Application:* ]]; then
  echo "A Developer ID Application signature is required; found '${identity:-none}'." >&2; exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
release_dir=build/release
staging="$(mktemp -d "${TMPDIR:-/tmp}/mouselock-release.XXXXXX")"
trap 'rm -rf "$staging"' EXIT INT TERM
rm -rf "$release_dir"
mkdir -p "$release_dir" "$staging/image"
ditto "$app" "$staging/image/MouseLock.app"
ln -s /Applications "$staging/image/Applications"
dmg="$release_dir/MouseLock-${version}-arm64.dmg"
zip="$release_dir/MouseLock-${version}-arm64.zip"
hdiutil create -volname MouseLock -srcfolder "$staging/image" -ov -format UDZO "$dmg" >/dev/null
if [[ -n "$identity" ]]; then
  dmg_sign_flags=(--force --sign "$identity")
  if [[ "$identity" == Developer\ ID\ Application:* ]]; then dmg_sign_flags+=(--timestamp); fi
  codesign "${dmg_sign_flags[@]}" "$dmg"
  codesign --verify --verbose=2 "$dmg"
fi
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
notary_status="Not requested"
if [[ "$notarize" == true ]]; then
  notary_args=(submit "$dmg" --wait)
  if [[ -n "${APPLE_ID:-}" || -n "${APPLE_TEAM_ID:-}" || -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]] || {
      echo "Set APPLE_ID, APPLE_TEAM_ID, and APPLE_APP_SPECIFIC_PASSWORD together." >&2; exit 2;
    }
    notary_args+=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
  else
    notary_args+=(--keychain-profile "$notary_profile")
  fi
  xcrun notarytool "${notary_args[@]}"
  xcrun stapler staple "$dmg"
  spctl --assess --type open --context context:primary-signature -vvv "$dmg"
  notary_status="Submitted, accepted, and stapled"
fi
(
  cd "$release_dir"
  shasum -a 256 "$(basename "$dmg")" "$(basename "$zip")" > SHA256SUMS.txt
)
size_dmg="$(du -h "$dmg" | awk '{print $1}')"
size_zip="$(du -h "$zip" | awk '{print $1}')"
printf '\nMouseLock %s release\n%-38s %8s\n%-38s %8s\n%-38s %s\n%-38s %s\n' \
  "$version" "$(basename "$dmg")" "$size_dmg" "$(basename "$zip")" "$size_zip" \
  "Signing identity" "${identity:-ad-hoc}" "Notarization" "$notary_status"
printf 'Checksums: %s/SHA256SUMS.txt\n' "$release_dir"
