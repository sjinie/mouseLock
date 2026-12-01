<div align="center">

<img src="docs/images/app-icon.png" width="112" height="112" alt="MouseLock icon" />

# MouseLock

**Windowed-mode cursor lock and Windows-like mouse feel for macOS gaming.**

**English** · [한국어](README.ko.md)

[![Release](https://img.shields.io/github/v/release/sjinie/mouseLock?style=flat-square&color=38bdf8)](https://github.com/sjinie/mouseLock/releases/latest)
![Platform](https://img.shields.io/badge/macOS-13%2B%20%2F%2026%2B%20(Apple%20Silicon)-1e293b?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-5%20%C2%B7%20Zero%20Dependencies-f05138?style=flat-square)
![Polling](https://img.shields.io/badge/Polling%20Rate-125Hz%20%E2%80%93%208000Hz-0ea5e9?style=flat-square)

[Download Latest Release (DMG)](https://github.com/sjinie/mouseLock/releases/latest) · [Changelog](CHANGELOG.md) · [Signing & Release Guide](docs/RELEASE.md)

</div>

---

If you play **League of Legends** (or other games) in windowed mode on **macOS 26+**, you have probably had the cursor slip past the window edge mid-fight, click your desktop, and yank focus out of the game. And even when the cursor stays put, macOS pointer scaling never quite feels like Windows.

MouseLock fixes both without touching your mouse hardware DPI or macOS global pointer settings. It sits quietly in the menu bar, keeps your cursor inside the game window, pauses automatically when you `⌘Tab` out to look up runes, and matches Windows pointer speed and acceleration—even on 1000Hz–8000Hz gaming mice.

## Screenshots

> The app UI is currently in Korean. English localization is planned, and the screenshots below show the actual macOS app (`v2.0.0`).

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-sensitivity.png" alt="Sensitivity & Acceleration tab" /><br />
      <sub><b>Sensitivity & Acceleration</b> — DPI ratio, Windows 1–11 steps, Windows 11 EPP curve</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-confinement.png" alt="Cursor Confinement tab" /><br />
      <sub><b>Cursor Confinement</b> — Edge insets, auto-suspend on app switch, Hold-to-Peek, warp rate</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-profiles.png" alt="Game Profiles tab" /><br />
      <sub><b>Game Profiles</b> — Built-in League of Legends GameClient preset & custom app profiles</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-diagnostics.png" alt="General & Diagnostics tab" /><br />
      <sub><b>General & Diagnostics</b> — Launch at Login, Accessibility status, code signing & live Hz</sub>
    </td>
  </tr>
</table>

## What It Solves

### 1. Alt-Tab / `⌘Tab` without re-locking every time
Checking OP.GG, runes, or Discord between waves shouldn't kill your lock session. Whenever you switch apps, open Spotlight or Mission Control, change Spaces, or minimize the game, MouseLock immediately releases the cursor and enters **Suspended** mode. The moment you click or `⌘Tab` back into the game, cursor confinement resumes on its own.

Need to grab something outside the game window without even switching apps? Hold **Right Option** (configurable to `Fn` or `⌃⌥`) to temporarily unlock the cursor, then let go to snap right back in.

### 2. High-polling mice (1000Hz–8000Hz) without edge jitter
Calling `CGWarpMouseCursorPosition` on every event on the main thread works poorly at 1000Hz+—WindowServer lags behind, warps race with queued HID packets, and the cursor visibly jumps around window borders.

MouseLock runs its `CGEventTap` on a dedicated `.userInteractive` thread with zero AppKit or window-list IPC on the input path. In the default **Decoupled** mode, it disconnects hardware cursor drift via `CGAssociateMouseAndMouseCursorPosition(false)`, processes events at your mouse's full polling rate, coalesces visual warps to 120 / 240 / 360 Hz, and flushes immediately before clicks and scrolls. If you ever prefer coupled cursor handling, a **Coupled (Compat)** fallback is one dropdown away.

### 3. Windows mouse feel on macOS (CursorSense-style)
Set your mouse's actual DPI, the DPI you used on Windows, and your Windows pointer speed (`1/11`–`11/11`). Turn on **Enhance Pointer Precision** to use the Windows 11 5-point `SmoothMouseXCurve` / `SmoothMouseYCurve` approximation with Windows display scale compensation.

Unlike fixed-tick curve ports that feel sluggish at 1000Hz–8000Hz, MouseLock normalizes packet velocity by `CGEventTimestamp` (`dt` with an 8ms EMA) back to the 125Hz reference tick so flicks accelerate the same way regardless of polling rate. You can also choose whether sensitivity pauses in other apps or stays active across all of macOS.

### 4. Game profiles built around real macOS quirks
- Ships with a **League of Legends** profile targeting `com.riotgames.LeagueofLegends.GameClient` (minimum `640×480`), so Riot Client and lobby windows don't hijack your cursor while in-match windows auto-lock.
- Configurable **edge insets** (`0 pt`, `1 pt`, `2 pt`, `28 pt` top for titlebars, or custom) keep in-game camera edge-panning working without accidentally hitting macOS resize borders.
- Runs as a menu bar utility (`.accessory`) so MouseLock stays out of your Dock and `⌘Tab` switcher while playing.

## Quick Start

1. **Install**: Download `MouseLock-2.0.0-arm64.dmg` from [Releases](https://github.com/sjinie/mouseLock/releases/latest) and drag `MouseLock.app` to **Applications**.
   > **Gatekeeper note**: Current prebuilt DMGs are signed with a local X.509 code signing certificate (`MouseLock Code Signing`, Hardened Runtime) rather than a paid Apple Developer ID. If macOS warns on first launch, open **System Settings → Privacy & Security → Open Anyway**, or build and sign locally yourself.
2. **Grant Accessibility**: On first launch, MouseLock opens Settings with a permission banner. Enable `MouseLock` in **System Settings → Privacy & Security → Accessibility**.
3. **Match your Windows settings**: Enter your actual DPI, target Windows DPI, speed step (`6/11` default), and whether you use Enhance Pointer Precision.
4. **Play**: Launch a profiled game (like League of Legends) to auto-lock, or focus any game window, put your cursor inside it, and press **`⌃⌥L`**.

## Controls & Shortcuts

| Control | Action |
| :--- | :--- |
| **`⌃⌥L`** | Toggle manual lock (or global sensitivity when window lock is turned off) |
| **Hold `Right Option`** | Temporarily free the cursor without leaving the game (`Fn` / `⌃⌥` / `Off` configurable) |
| **`⌘Tab` / Spotlight / Mission Control** | Auto-suspend lock while outside the game; auto-resume on return |
| **Menu bar → 3초 후 활성화** | 3-second delayed activation if `⌃⌥L` conflicts with another app |
| **Menu bar → 완전히 해제** | End the current lock session completely |

## Building from Source

Requires Apple Silicon (macOS 13+) and Xcode Command Line Tools. Zero external packages.

```bash
# Run unit tests (motion, 125-8000Hz normalization, state machine, preferences migration)
./test.sh

# (Optional, once) Create a local X.509 code signing certificate so Accessibility permissions survive rebuilds
./scripts/setup-cert.sh

# Build and sign build/MouseLock.app
./build.sh

# Package signed DMG, ZIP, and SHA256SUMS.txt into build/release/
./scripts/release.sh
```

For local keychain trust setup, Apple `Developer ID Application` signing, `xcrun notarytool` notarization, and GitHub Actions release secrets, see [docs/RELEASE.md](docs/RELEASE.md).

<details>
<summary><b>Architecture & Design Docs</b></summary>

- [GLOSSARY.md](GLOSSARY.md) — Core terms for the input engine, session states, and distribution pipeline
- [ADR-0001](docs/adr/0001-high-polling-event-tap-architecture.md) — Dedicated high-polling event-tap thread, warp coalescing, and polling-rate-normalized acceleration
- [ADR-0002](docs/adr/0002-auto-suspend-session-and-game-profiles.md) — Auto-suspend/auto-resume state machine and game profiles
- [ADR-0003](docs/adr/0003-signing-packaging-and-distribution.md) — Code signing, Hardened Runtime, notarization, and release packaging
- [CHANGELOG.md](CHANGELOG.md) — Version history

</details>
