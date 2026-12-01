# ADR-0001: Dedicated High-Polling Event-Tap Architecture & Polling-Rate-Normalized Acceleration

- **Status**: Accepted
- **Date**: 2026-11-30

## Context

Users running 1000Hz+ gaming mice reported cursor jumping/teleporting when pushing the pointer against confined window borders, alongside weaker-than-expected Windows "Enhance Pointer Precision" acceleration at high polling rates.

Investigation of `Sources/Pointer.swift` and `Sources/Motion.swift` identified five compounding causes:
1. Calling `CGWarpMouseCursorPosition(position)` on nearly every event at 1000Hz–8000Hz floods WindowServer with Mach IPC and races with in-flight HID packets.
2. Zero-delta packets (`dx == 0 && dy == 0`) overwrote MouseLock's software-integrated `position` with stale `event.location`, teleporting the cursor.
3. Hardware mouse–cursor association remained coupled (`true`), letting WindowServer render the cursor briefly outside the window on fast flicks before corrective warps landed.
4. The `CGEventTap` ran on `CFRunLoopGetMain()` alongside SwiftUI UI updates and executed blocking `CGWindowListCopyWindowInfo` IPC synchronously inside `mouseDown` callbacks.
5. `Motion.delta` fed raw per-packet counts directly into the Windows 11 `SmoothMouseXCurve` without `dt` normalization, under-accelerating 1000Hz–8000Hz mice by 8×–64×.

## Decision

1. **Dedicated High-Priority Event-Tap Thread**: Run the `CGEventTap` `CFMachPort` source on a dedicated `Thread` (`qualityOfService = .userInteractive`) with its own `CFRunLoop`. Forbid AppKit, SwiftUI, `AXUIElement`, and `CGWindowListCopyWindowInfo` calls inside the tap callback.
2. **Immutable Snapshot Sharing**: Publish an immutable `EngineSnapshot` (mode, regions, target window ID/bounds, pre-computed overlapping window rects above target, tuning, edge insets, warp interval, hold-unlock modifier) from the main/watcher side and read it inside the tap callback via `OSAllocatedUnfairLock`.
3. **Zero-Escape Cursor Control + Warp Coalescing**:
   - Remove the `dx == 0 && dy == 0` snap-back overwrite completely.
   - Support **Decoupled Zero-Escape Mode** (default): call `CGAssociateMouseAndMouseCursorPosition(false)` while actively confined/scaled, rewrite `event.location` and `mouseEventDeltaX/Y` on every event at full polling rate, and coalesce `CGWarpMouseCursorPosition(position)` to a configurable ceiling (default 240Hz / ~4.16ms) with immediate warp flush before any click (`mouseDown`/`mouseUp`) or scroll event.
   - Provide **Coupled Throttled Compat Mode** as a selectable fallback in settings.
   - Enforce an unconditional restoration invariant: `CGAssociateMouseAndMouseCursorPosition(true)` is invoked on suspend, temp-unlock, tap timeout circuit-breaker, user disable, sleep, screen change, and process termination (`atexit`/cleanup).
4. **Timeout Auto-Recovery + Circuit Breaker**: Re-enable the tap immediately on `kCGEventTapDisabledByTimeout`, resetting motion/remainder state; if timeouts trigger ≥3 times within 2 seconds, suspend cleanly and restore cursor association.
5. **Polling-Rate-Normalized Windows 11 EPP Curve**: Measure packet `dt` from `CGEventTimestamp` (clamped to `[0.125ms, 50ms]`), smooth instantaneous velocity with an 8ms EMA, normalize velocity to the 125Hz reference tick before evaluating `SmoothMouseXCurve`/`SmoothMouseYCurve`, and apply the resulting gain to the packet's actual delta.

## Consequences

- Eliminates WindowServer warp flooding, zero-delta teleportation, border escape flicker, and main-thread stalls at 1000Hz–8000Hz.
- Restores consistent Windows 11 acceleration feel across 125Hz, 500Hz, 1000Hz, 2000Hz, 4000Hz, and 8000Hz mice.
- Requires strict thread-safety discipline around `EngineSnapshot` and guaranteed cursor re-association on every non-locked transition.
