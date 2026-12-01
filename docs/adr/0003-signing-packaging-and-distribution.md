# ADR-0003: Code Signing, Hardened Runtime, Notarization & Commercial Release Pipeline

- **Status**: Accepted
- **Date**: 2026-11-30

## Context

MouseLock previously used ad-hoc code signing (`codesign --sign -`). Ad-hoc binaries pin macOS TCC Accessibility grants to the binary's `cdhash`, invalidating Accessibility permission on every rebuild and failing Gatekeeper on other Macs. Furthermore, `SMAppService.mainApp` (Launch at Login) requires a code-signed bundle.

Inspection of the local build host confirmed `0 valid identities found` in the login keychain and `xcrun notarytool 1.1.4` available.

## Decision

1. **Production Bundle Metadata & Entitlements**:
   - Use reverse-DNS bundle identifier `com.sjinie.mouselock` (with automatic migration of legacy `pointerPreferences` `UserDefaults`).
   - Package a crisp multi-resolution `Resources/AppIcon.icns` generated reproducibly via `scripts/generate-icon.swift` + `iconutil`.
   - Maintain `Entitlements.plist` without App Sandbox (global `.defaultTap` `CGEventTap` and `AXObserver` cannot run sandboxed; distributed directly outside the Mac App Store).
2. **Two-Tier Certificate Strategy**:
   - **Local Development / Personal Builds**: Provide `scripts/setup-cert.sh` to issue a real RSA-4096 X.509 Code Signing certificate (`MouseLock Code Signing`) with `codeSigning` EKU into the user's Login Keychain so `codesign` produces a stable Designated Requirement and Accessibility TCC survives rebuilds.
   - **Public Commercial Releases**: Support Apple `Developer ID Application` signing with `--options runtime --timestamp --entitlements Entitlements.plist`, automated notarization (`xcrun notarytool submit --wait`), stapling (`xcrun stapler staple`), Gatekeeper assessment (`spctl --assess`), drag-and-drop DMG creation (`hdiutil`), ZIP archive, and `SHA256SUMS.txt`.
3. **Smart Auto-Detection & CI/CD**:
   - `build.sh` resolves signing identity in order: `MOUSELOCK_SIGN_IDENTITY` → `Developer ID Application:` → `Apple Development:` → `MouseLock Code Signing` → ad-hoc `-` (with warning).
   - `scripts/release.sh` runs tests, builds, verifies strict signature, creates DMG + ZIP + SHA-256 manifest, and optionally notarizes/staples (`--notarize`).
   - `.github/workflows/release.yml` automates signed, notarized GitHub Releases on version tags using repository secrets.

## Consequences

- Local builds immediately gain a genuine X.509 code signing certificate and stable TCC persistence without waiting for paid Apple Developer credentials.
- Once an Apple Developer ID certificate and notarization credentials are configured (locally or in GitHub Secrets), the exact same pipeline produces Gatekeeper-ready, notarized commercial `.dmg` releases.
