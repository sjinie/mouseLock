# MouseLock Domain Glossary

Canonical terms for MouseLock's input engine, session lifecycle, and distribution pipeline.

## Input & Confinement Terms

- **Confinement Session**: The user's logical intent to keep the pointer confined inside a target game window (and/or apply Windows-equivalent pointer scaling). Survives temporary app switches (`Suspended`) until explicitly ended (`Idle`) or the target process terminates.
- **Target Window**: The on-screen application window (`CGWindowID`, owning `pid_t`, `bounds`, optional `bundleIdentifier`) currently tracked for cursor confinement.
- **Confinement Region**: The clipped screen geometry (`[Display]`) obtained by intersecting the inset Target Window bounds with each physical display's bounds and backing scale.
- **Edge Inset (`EdgeInsets`)**: Per-edge inward margin (`top`, `left`, `bottom`, `right` in points) applied to the Target Window bounds so the cursor reaches in-game edge-pan zones (e.g., League of Legends camera pan) without touching macOS's outer resize border or window titlebar.
- **Cursor Disassociation**: Detaching hardware mouse movement from WindowServer's automatic cursor sprite movement via `CGAssociateMouseAndMouseCursorPosition(false)` so the OS cannot advance the cursor past the window border between event-tap callbacks. Must always be re-associated (`true`) on suspend, temp-unlock, tap disable, sleep, or exit.
- **Warp Coalescing**: Rate-limiting `CGWarpMouseCursorPosition` calls to display-refresh cadence (e.g., ≤120–240Hz) while still rewriting `event.location` and deltas at full mouse polling rate (1000Hz–8000Hz), with immediate flush on mouse button/scroll events.
- **Polling-Rate-Normalized Acceleration**: Evaluating the Windows 11 `SmoothMouseXCurve` / `SmoothMouseYCurve` against timestamp-normalized velocity (`dt` from `CGEventTimestamp`, smoothed via short EMA) so 1000Hz–8000Hz mice match the acceleration curve calibrated for ~125Hz Windows reports.
- **Engine Snapshot (`EngineSnapshot`)**: An immutable value snapshot of current mode, Confinement Regions, target window metadata, overlapping window rectangles, tuning parameters, and warp configuration shared from the watcher/main thread to the dedicated event-tap thread via `OSAllocatedUnfairLock`.
- **Tap Timeout Circuit Breaker**: Automatic recovery on `kCGEventTapDisabledByTimeout` via `CGEvent.tapEnable`, capped by a rolling threshold (e.g., 3 timeouts within 2 seconds) that cleanly suspends confinement and re-associates the cursor to prevent input deadlock.

## Session State Terms

- **`Idle`**: No active confinement or sensitivity override; `CGEventTap` torn down and cursor associated (`true`).
- **`SensitivityOnly`**: Global Windows-equivalent pointer scaling active across all displays without window confinement.
- **`Armed`**: Auto-lock watching for a registered `GameProfile` window to become frontmost.
- **`Locked`**: Target Window is frontmost and unobstructed; cursor confinement and pointer scaling are actively enforced.
- **`Suspended`**: Confinement temporarily paused because the user switched apps (`⌘Tab`), invoked a system overlay (Spotlight / Mission Control), switched Spaces, or minimized the game. Session intent is preserved for automatic resume upon returning to the game.
- **`TempUnlocked`**: Cursor temporarily freed while the user holds the configured Hold-to-Peek modifier key without leaving the game; resumes `Locked` immediately on key release.
- **Game Profile (`GameProfile`)**: Saved configuration matching a game by `bundleIdentifier` (or process name) with optional auto-lock, custom `EdgeInsets`, minimum window size filter (to ignore small launchers/splash screens), and optional sensitivity overrides.

## Signing & Distribution Terms

- **Local Trusted Code Signing Certificate**: A self-signed X.509 certificate with `codeSigning` Extended Key Usage stored in the developer's Login Keychain. Gives builds a stable Designated Requirement so macOS Accessibility TCC permissions survive rebuilds without a paid Apple Developer account.
- **Developer ID Distribution**: Commercial release signed with an Apple-issued `Developer ID Application` certificate, Hardened Runtime (`--options runtime --timestamp`), notarized via `xcrun notarytool`, stapled via `xcrun stapler`, and packaged as a drag-and-drop `.dmg` installer.
