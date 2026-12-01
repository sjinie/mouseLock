# Changelog

All notable changes to MouseLock are documented in this file.

## [2.0.0] - 2026-12-01

### Added
- **Seamless auto-suspend & auto-resume**: Switching apps (`⌘Tab` to browse runes/OP.GG or Discord), opening Spotlight/Mission Control, switching Spaces, or minimizing the game now suspends confinement cleanly and automatically resumes when returning to the game window.
- **Hold-to-Peek temporary unlock**: Hold Right Option (default), Fn, or Control+Option to free the cursor momentarily without leaving the game, with fresh foreground and overlay verification on release.
- **Suspended sensitivity mode**: Choose whether Windows pointer scaling pauses in other apps or remains globally active during suspend.
- **Game Profiles & auto-lock**: Built-in League of Legends GameClient preset (`com.riotgames.LeagueofLegends.GameClient`, excluding Riot Client/lobby windows), plus UI to add running apps or `.app` bundles with per-game edge insets, minimum window size, and custom sensitivity.
- **High-polling diagnostics & menu-bar utility UX**: Dedicated `.accessory` menu-bar mode (stays out of Dock and `⌘Tab` during gameplay), 4-tab native SwiftUI settings window, real-time mouse polling rate (Hz) / warp rate / signing status diagnostics, Launch at Login (`SMAppService.mainApp`), first-launch Accessibility onboarding, and multi-resolution `AppIcon.icns`.
- **Code signing & commercial release pipeline**: Local X.509 Code Signing certificate setup (`scripts/setup-cert.sh`) for stable Accessibility TCC persistence across rebuilds, Hardened Runtime signing (`build.sh`), DMG/ZIP/notarization packager (`scripts/release.sh`), GitHub Actions release workflow (`.github/workflows/release.yml`), and release guide (`docs/RELEASE.md`).

### Changed
- **Dedicated high-polling event-tap architecture**: Moved `CGEventTap` to a dedicated `.userInteractive` `CFRunLoop` thread reading lock-protected immutable snapshots (`EngineSnapshot`), removing main-thread contention and blocking `CGWindowListCopyWindowInfo` calls from the input callback.
- **Decoupled Zero-Escape cursor control & warp coalescing**: Decouples OS hardware cursor advancement while confined and coalesces `CGWarpMouseCursorPosition` to 120/240/360 Hz (with immediate flush on clicks/scrolls) plus a coupled throttled compatibility mode.
- **Bundle identifier migration**: Updated bundle identifier from `local.mouselock.pointer` to `com.sjinie.mouselock` with automatic cross-domain migration of v1 pointer settings.

### Fixed
- **Cursor jumping/teleporting at window borders on 1000Hz–8000Hz mice**: Eliminated per-event `CGWarpMouseCursorPosition` flooding and the `dx == 0 && dy == 0` snap-back overwrite that caused visible edge bouncing.
- **Under-acceleration at high polling rates**: Normalized Windows 11 Enhance Pointer Precision (`SmoothMouseXCurve`/`SmoothMouseYCurve`) by packet timestamp interval (`dt`, 8ms EMA) so 125Hz–8000Hz mice produce consistent acceleration travel.
- **Tap timeout & window replacement resilience**: Added automatic `tapDisabledByTimeout` recovery with rolling circuit breaker, checked cursor re-association retry, non-freezing blocked drags, and same-PID game window replacement handling.

## [1.0.0] - 2026-11-25

### Added
- Initial MouseLock release with Windows 1–11 pointer speed scaling, DPI conversion, Windows 11 acceleration approximation, basic cursor confinement (`⌃⌥L`), and standalone unit checks.
