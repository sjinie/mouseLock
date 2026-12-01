# AGENTS.md

## Project Overview & Purpose

**MouseLock** is a lightweight native macOS Swift application (Apple Silicon, built with `AppKit`, `SwiftUI`, `Carbon`, and CoreGraphics `CGEventTap`).

### Core Goals

1. **Reliable Windowed-Mode Cursor Confinement (Primary Goal)**:
   - On **macOS 26+** (and macOS 13+), playing games such as **League of Legends** in windowed mode often fails to confine the cursor reliably, allowing the pointer to leave the game window, click outside, and steal window focus.
   - MouseLock's primary purpose is to keep the cursor strictly trapped inside the target game window and prevent stray clicks/drags from stealing focus or bleeding onto overlapping windows.
2. **Windows-Equivalent Mouse Feel & Sensitivity (CursorSense-like)**:
   - Provide Windows-style pointer sensitivity and acceleration feel on macOS without modifying macOS global pointer settings or mouse hardware DPI:
     - DPI scaling (`currentDPI` → `targetDPI`)
     - Windows 1–11 pointer speed steps
     - Optional Windows 11 "Enhance Pointer Precision" 5-point curve approximation and Windows display scale compensation
     - Retina backing-scale normalization and sub-pixel remainder preservation

### Repository Layout & Verification

- `Sources/Motion.swift`: Pure pointer math (`Tuning`, `Motion`, `confined`, `RelativeMovement`)
- `Sources/Pointer.swift`: `CGEventTap` input interception, window tracking (`WindowInfo`), multi-monitor projection (`Display`), and click/drag isolation (`ButtonSequences`)
- `Sources/App.swift`: `@main MouseLockApp`, SwiftUI `SettingsView`, `UserDefaults` persistence, menu bar (`NSStatusItem`), and global hotkey (`⌃⌥L`)
- `Tests/Checks.swift`: Standalone unit assertions
- Build: `./build.sh` (outputs signed `build/MouseLock.app`)
- Test: `./test.sh` (compiles and runs `build/checks`)

## Paseo Orchestration & Subagent Workflow

When developing features, fixing bugs, researching macOS APIs, reviewing changes, or writing documentation in this repository, use the **Paseo** MCP orchestration workflow (`/paseo` skill):

1. **Discover Profiles Dynamically**: Before spawning any delegated subagent, call `list_profiles` and read every profile's `notes`. Never guess provider/model IDs or hardcode stale launch settings.
2. **Materialize Profile Settings**: Because `create_agent` has no `profile` parameter, map the chosen profile explicitly:
   - `provider`: `<profile.provider>/<profile.model>`
   - `settings.modeId`: `profile.modeId`
   - `settings.thinkingOptionId`: `profile.thinkingOptionId`
   - `settings.systemPrompt`: `profile.systemPrompt`
   - `settings.features`: `profile.options` (when present)
3. **Role-Based Delegation**:
   - **Orchestrator (Lead)**: Handle small/straightforward tasks directly; own requirement analysis, architecture, task breakdown, integration, and final verification. Parallelize only independent tasks with clear ownership (at most two concurrent workers).
   - **Worker**: Delegate substantial code implementation, feature development, refactoring, and complex fixes.
   - **Reviewer**: Delegate independent, adversarial verification of consequential code changes, regressions, concurrency/event-tap risks, and complex logic.
   - **Research**: Delegate deep technical research (e.g., macOS 26+ CoreGraphics/Quartz/CGEventTap behavior, League of Legends windowed-mode input quirks, CursorSense/Windows pointer math).
   - **Utility**: Delegate narrowly scoped, deterministic, mechanical execution tasks.
   - **Document**: Delegate writing, restructuring, and polishing human-readable documentation (README, ADRs, Korean technical prose).
4. **Wait Reactively**: Keep `notifyOnFinish: true` (default) on subagents and wait for completion notifications rather than polling.

## Agent skills

### Issue tracker

Issues and specs are tracked in GitHub Issues (`sjinie/mouseLock`) via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.
