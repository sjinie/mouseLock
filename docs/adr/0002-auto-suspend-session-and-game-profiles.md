# ADR-0002: Auto-Suspend/Auto-Resume Session Lifecycle & Game Profiles

- **Status**: Accepted
- **Date**: 2026-11-30

## Context

Previously, switching away from a game (`⌘Tab` to look up League of Legends runes, OP.GG, or Discord) immediately called `Pointer.stop(...)`, destroying the lock session and forcing the user to manually press `⌃⌥L` every time they returned to the game.

## Decision

1. **Decouple Session Intent from Active Confinement**: Model the lifecycle as a pure, unit-testable state machine (`SessionController`) with six states:
   - `Idle`
   - `SensitivityOnly`
   - `Armed(profile)`
   - `Locked(target)`
   - `Suspended(target, reason)`
   - `TempUnlocked(target)`
2. **Automatic Suspend & Instant Resume**:
   - When the user switches apps (`NSWorkspace.didActivateApplicationNotification` / `didDeactivateApplicationNotification`), opens a system overlay (Spotlight / Mission Control / App Switcher detected via high-layer window watcher), switches Spaces (`activeSpaceDidChangeNotification`), or minimizes the target window (`AXObserver`), transition `Locked` → `Suspended`, freeing the cursor immediately while retaining the target.
   - When the target app/window returns to the foreground and overlays clear, automatically transition `Suspended` → `Locked` and resync the cursor inside the game window.
   - Allow configuring whether Windows pointer sensitivity pauses during `Suspended` (game-only feel) or stays active globally while browsing.
3. **Hold-to-Peek Temporary Unlock**: Support an optional modifier key (e.g., Right Option) observed via `.flagsChanged` in the event tap to transition `Locked` ↔ `TempUnlocked` seamlessly without leaving the game.
4. **Game Profiles & Riot Client Separation**:
   - Match registered games by `bundleIdentifier` / process name plus minimum window dimensions (`>= 640×480`, `layer == 0`) so splash screens, patchers, and Riot Client lobby windows do not hijack the cursor.
   - Ship a built-in League of Legends GameClient preset (`com.riotgames.LeagueofLegends.GameClient`) with sensible windowed edge insets (`top: 28` for titlebar or `2` for borderless, `2pt` sides) while allowing users to add any macOS game or use manual `⌃⌥L` quick-lock.

## Consequences

- Gamers can freely `⌘Tab` to browsers/Discord to check runes or builds and immediately return to confined gameplay with zero hotkey friction.
- All state transitions live in a pure value-typed controller testable via `./test.sh` without requiring GUI or Accessibility permissions in unit tests.
