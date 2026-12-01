import AppKit
import ApplicationServices
import os

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
    let layer: Int
    let ownerName: String
    let name: String?

    init?(_ row: [String: Any]) {
        guard let id = row[kCGWindowNumber as String] as? UInt32,
              let pid = row[kCGWindowOwnerPID as String] as? Int32,
              let layer = row[kCGWindowLayer as String] as? Int,
              let values = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: values),
              (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        self.id = id
        self.pid = pid
        self.layer = layer
        ownerName = row[kCGWindowOwnerName as String] as? String ?? ""
        name = row[kCGWindowName as String] as? String
        self.bounds = bounds
    }

    static func visible() -> [WindowInfo] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (rows as? [[String: Any]] ?? []).compactMap(WindowInfo.init)
    }
}

struct Display: Equatable {
    let bounds: CGRect
    let scale: CGFloat

    static func project(_ point: CGPoint, onto regions: [Display]) -> CGPoint {
        // Keep subpixel progress inside a display, including across shared edges.
        if regions.contains(where: { $0.bounds.contains(point) }) { return point }
        var result = point, distance = CGFloat.infinity
        for region in regions {
            let candidate = confined(point, to: region.bounds, pixel: 1 / region.scale)
            let d = hypot(point.x - candidate.x, point.y - candidate.y)
            if d < distance { result = candidate; distance = d }
        }
        return result
    }

    static func confinedRegions(for bounds: CGRect, insets: EdgeInsets, on displays: [Display]) -> [Display] {
        let pixel = displays.map { 1 / $0.scale }.min() ?? 1
        let inset = insets.applied(to: bounds, reserving: pixel)
        return displays.compactMap { display in
            let clipped = display.bounds.intersection(inset)
            guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
            return Display(bounds: clipped, scale: display.scale)
        }
    }

    static func current() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return Display(bounds: CGDisplayBounds(id), scale: screen.backingScaleFactor)
        }
    }
}

struct ButtonSequences {
    private var blocked = Set<Int64>()

    static func hitsTarget(position: CGPoint, bounds: CGRect, regions: [Display],
                           routedWindowID: Int64, targetID: CGWindowID, overlappingRects: [CGRect]) -> Bool {
        bounds.contains(position) && regions.contains { $0.bounds.contains(position) }
            && (routedWindowID == 0 || routedWindowID == Int64(targetID))
            && !overlappingRects.contains { $0.contains(position) }
    }

    func blocksDrag(_ button: Int64) -> Bool { blocked.contains(button) }

    mutating func allow(_ type: CGEventType, button: Int64, hitTarget: Bool) -> Bool {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if hitTarget {
                blocked.remove(button)
            } else {
                blocked.insert(button)
            }
            return hitTarget
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if blocked.remove(button) != nil { return false }
            // Deliver the end of a drag that began inside, even at the edge.
            return true
        default:
            return hitTarget
        }
    }
}

struct EngineSnapshot: Equatable {
    let activeMode: EngineMode
    let regions: [Display]
    let targetID: CGWindowID?
    let targetBounds: CGRect
    let overlappingRects: [CGRect]
    let tuning: Tuning
    let confinementMode: ConfinementMode
    let warpIntervalNs: UInt64
    let holdUnlockModifier: HoldUnlockModifier
    let generation: UInt64
    var holdRevision: UInt64 = 0

    static let inactive = Self(activeMode: .inactive, regions: [], targetID: nil, targetBounds: .zero,
                               overlappingRects: [], tuning: Tuning(), confinementMode: .decoupledZeroEscape,
                               warpIntervalNs: 4_166_667, holdUnlockModifier: .none, generation: 0)
}

struct PointerDiagnostics {
    var measuredPollingHz = 0.0
    var warpRateHz = 0.0
    var timeoutRecoveryCount = 0
    var clampedEventCount: UInt64 = 0
    var cursorDisassociated = false
}

struct TapTimeouts {
    private var older: UInt64?
    private var latest: UInt64?

    mutating func record(at now: UInt64) -> Bool {
        let shouldTrip = older.map { now - $0 <= 2_000_000_000 } ?? false
        older = latest
        latest = now
        return shouldTrip
    }
}

struct DiagnosticSample {
    var values = PointerDiagnostics()
    var lastMovementNs: UInt64 = 0
    var lastWarpNs: UInt64 = 0
}

private let cursorRestoreInterval: TimeInterval = 0.05

@discardableResult
private func retryCursorRestoration(_ restore: () -> Bool) -> Bool {
    for attempt in 0..<3 {
        if attempt > 0 { Thread.sleep(forTimeInterval: cursorRestoreInterval) }
        if restore() { return true }
    }
    return false
}

// Lifecycle and callbacks belong to the main thread. The worker owns all tap state.
final class Pointer {
    private let snapshot = OSAllocatedUnfairLock(initialState: EngineSnapshot.inactive)
    private let samples = OSAllocatedUnfairLock(initialState: DiagnosticSample())
    private var worker: TapWorker?
    private var holdRevision: UInt64 = 0

    var onCircuitBreaker: () -> Void = {}
    var onHoldUnlockChanged: (Bool) -> Void = { _ in }
    var isRunning: Bool { worker != nil }

    init() {
        atexit { retryCursorRestoration { CGAssociateMouseAndMouseCursorPosition(1) == .success } }
    }

    deinit { stop() }

    var diagnostics: PointerDiagnostics {
        var sample = samples.withLock { $0 }
        let now = DispatchTime.now().uptimeNanoseconds
        if now - min(now, sample.lastMovementNs) > 100_000_000 { sample.values.measuredPollingHz = 0 }
        if now - min(now, sample.lastWarpNs) > 100_000_000 { sample.values.warpRateHz = 0 }
        return sample.values
    }

    @discardableResult
    func update(_ newSnapshot: EngineSnapshot) -> Bool {
        if newSnapshot.activeMode == .inactive {
            if worker != nil { stop() }
            return true
        }
        var newSnapshot = newSnapshot
        newSnapshot.holdRevision = holdRevision
        let changed = snapshot.withLock { [newSnapshot] current in
            guard current != newSnapshot else { return false }
            current = newSnapshot
            return true
        }
        if let worker {
            if changed { worker.refresh() }
            return true
        }
        guard newSnapshot.activeMode != .passthrough else { return true }
        let newWorker = TapWorker(snapshot: snapshot, samples: samples)
        newWorker.onCircuitBreaker = { [weak self, weak newWorker] in
            guard let self, let newWorker, self.worker === newWorker else { return }
            self.onCircuitBreaker()
        }
        newWorker.onHoldUnlockChanged = { [weak self, weak newWorker] held, revision in
            guard let self, let newWorker, self.worker === newWorker else { return }
            self.holdRevision = revision
            self.onHoldUnlockChanged(held)
        }
        guard newWorker.start() else { return false }
        worker = newWorker
        return true
    }

    func stop() {
        snapshot.withLock { $0 = .inactive }
        holdRevision = 0
        if let worker {
            self.worker = nil
            worker.stop()
        } else if samples.withLock({ $0.values.cursorDisassociated }) {
            let restored = retryCursorRestoration { CGAssociateMouseAndMouseCursorPosition(1) == .success }
            samples.withLock { $0.values.cursorDisassociated = !restored }
        }
    }
}

final class TapWorker {
    private let snapshot: OSAllocatedUnfairLock<EngineSnapshot>
    private let samples: OSAllocatedUnfairLock<DiagnosticSample>
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    // Set by the worker before signaling ready and immutable for the rest of its lifetime.
    private var loop: CFRunLoop?
    private var port: CFMachPort?
    private var warpTimer: CFRunLoopTimer?
    private var warpPending = false
    private var restoreTimer: CFRunLoopTimer?
    private var restorePending = false
    private let associateCursor: (boolean_t) -> CGError
    private let cursorLocation: () -> CGPoint?
    private let modifierFlags: () -> CGEventFlags
    private let warpCursor: (CGPoint) -> CGError

    var onCircuitBreaker: () -> Void = {}
    var onHoldUnlockChanged: (Bool, UInt64) -> Void = { _, _ in }

    private var motion = Motion()
    private var relative = RelativeMovement()
    private var buttons = ButtonSequences()
    private var polling = PollingRateEstimator()
    private var warps = PollingRateEstimator()
    private var sample: DiagnosticSample
    private var lastPublishedNs: UInt64 = 0
    private var generation: UInt64?
    private var position = CGPoint.zero
    private var warpedPosition = CGPoint.zero
    private var lastWarpNs: UInt64 = 0
    private var lastMode: EngineMode = .inactive
    private var lastConfinementMode: ConfinementMode?
    private var holdModifier: HoldUnlockModifier = .none
    private var held = false
    private var holdRevision: UInt64 = 0
    private var tripped = false
    private var consecutiveWarpFailures = 0
    private var timeouts = TapTimeouts()

    init(snapshot: OSAllocatedUnfairLock<EngineSnapshot>, samples: OSAllocatedUnfairLock<DiagnosticSample>,
         associateCursor: @escaping (boolean_t) -> CGError = CGAssociateMouseAndMouseCursorPosition,
         cursorLocation: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location },
         modifierFlags: @escaping () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) },
         warpCursor: @escaping (CGPoint) -> CGError = CGWarpMouseCursorPosition) {
        self.snapshot = snapshot
        self.samples = samples
        self.associateCursor = associateCursor
        self.cursorLocation = cursorLocation
        self.modifierFlags = modifierFlags
        self.warpCursor = warpCursor
        sample = samples.withLock { $0 }
        restorePending = sample.values.cursorDisassociated
    }

    func start() -> Bool {
        let thread = Thread { [self] in run() }
        thread.qualityOfService = .userInteractive
        thread.name = "com.sjinie.mouselock.eventtap"
        thread.start()
        ready.wait()
        return loop != nil
    }

    func refresh() {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            let current = snapshot.withLock { $0 }
            synchronize(current, now: DispatchTime.now().uptimeNanoseconds)
        }
        CFRunLoopWakeUp(loop)
    }

    func stop() {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(loop) }
        CFRunLoopWakeUp(loop)
        finished.wait()
    }

    private func run() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
            .scrollWheel, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let worker = Unmanaged<TapWorker>.fromOpaque(context).takeUnretainedValue()
            return worker.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                            options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                            userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            if restorePending { restoreAssociationOnExit() }
            ready.signal()
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            if restorePending { restoreAssociationOnExit() }
            ready.signal()
            return
        }
        let runLoop = CFRunLoopGetCurrent()!
        loop = runLoop
        self.port = port
        CFRunLoopAddSource(runLoop, source, .commonModes)
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 86_400, 86_400, 0, 0) {
            [weak self] _ in self?.flushPendingWarp()
        }
        warpTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        ready.signal()
        synchronize(snapshot.withLock { $0 }, now: DispatchTime.now().uptimeNanoseconds)
        CFRunLoopRun()
        CGEvent.tapEnable(tap: port, enable: false)
        restoreAssociationOnExit()
        CFRunLoopRemoveSource(runLoop, source, .commonModes)
        CFRunLoopTimerInvalidate(timer)
        CFMachPortInvalidate(port)
        warpTimer = nil
        self.port = nil
        finished.signal()
    }

    @discardableResult
    private func restoreAssociation(scheduleRetry: Bool = true) -> Bool {
        warpPending = false
        let restored = associateCursor(1) == .success
        restorePending = !restored
        sample.values.cursorDisassociated = !restored
        if restored {
            cancelRestoreTimer()
        } else if scheduleRetry {
            scheduleRestoreTimer()
        }
        publish(now: DispatchTime.now().uptimeNanoseconds)
        return restored
    }

    private func scheduleRestoreTimer() {
        guard restoreTimer == nil else { return }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + cursorRestoreInterval,
                                                 cursorRestoreInterval, 0, 0) { [weak self] _ in
            guard let self else { return }
            self.synchronize(self.snapshot.withLock { $0 }, now: DispatchTime.now().uptimeNanoseconds)
        }
        restoreTimer = timer
        CFRunLoopAddTimer(loop ?? CFRunLoopGetCurrent(), timer, .commonModes)
    }

    private func cancelRestoreTimer() {
        if let restoreTimer { CFRunLoopTimerInvalidate(restoreTimer) }
        restoreTimer = nil
    }

    func restoreAssociationOnExit() {
        cancelRestoreTimer()
        retryCursorRestoration { restoreAssociation(scheduleRetry: false) }
    }

    private func publish(now: UInt64) {
        lastPublishedNs = now
        samples.withLock { $0 = sample }
    }

    private func synchronize(_ current: EngineSnapshot, now: UInt64) {
        if holdModifier != current.holdUnlockModifier {
            holdModifier = current.holdUnlockModifier
            updateHold(using: modifierFlags())
        }
        if restorePending && !restoreAssociation() { return }
        let mode = effectiveMode(for: current)
        let active = mode == .confined || mode == .sensitivityOnly
        if mode != lastMode || current.confinementMode != lastConfinementMode {
            generation = nil
            lastMode = mode
            lastConfinementMode = current.confinementMode
            if active && current.confinementMode == .decoupledZeroEscape {
                guard associateCursor(0) == .success else { trip(); return }
                sample.values.cursorDisassociated = true
                publish(now: now)
            } else {
                guard restoreAssociation() else { return }
            }
        }
        if active, generation != current.generation {
            generation = current.generation
            warpPending = false
            motion.reset()
            relative.reset()
            let cursor = cursorLocation() ?? position
            warpedPosition = cursor
            position = Display.project(cursor, onto: current.regions)
            if position != cursor { warp(current, now: now) }
        }
    }

    private func effectiveMode(for current: EngineSnapshot) -> EngineMode {
        // A release can only resume input processing after the main thread has scanned again.
        if tripped || restorePending || (held && current.activeMode == .confined)
            || (!held && current.holdRevision != holdRevision) { return .passthrough }
        return current.activeMode
    }

    private func updateHold(using flags: CGEventFlags) {
        let pressed: Bool
        switch holdModifier {
        case .none: pressed = false
        case .rightOption:
            // NX_DEVICERALTKEYMASK is the device-specific right Option bit in Quartz flags.
            pressed = flags.contains(.maskAlternate) && flags.rawValue & 0x40 != 0
        case .fn: pressed = flags.contains(.maskSecondaryFn)
        case .controlOption: pressed = flags.contains([.maskControl, .maskAlternate])
        }
        guard pressed != held else { return }
        held = pressed
        holdRevision &+= 1
        DispatchQueue.main.async { [onHoldUnlockChanged, holdRevision] in onHoldUnlockChanged(pressed, holdRevision) }
    }

    private func trip() {
        guard !tripped else { return }
        tripped = true
        lastMode = .passthrough
        restoreAssociation()
        DispatchQueue.main.async { [onCircuitBreaker] in onCircuitBreaker() }
    }

    private func recoverTimeout(now: UInt64) {
        guard !tripped else { return }
        if let port { CGEvent.tapEnable(tap: port, enable: true) }
        restoreAssociation()
        lastMode = .passthrough
        motion.reset()
        relative.reset()
        generation = nil
        sample.values.timeoutRecoveryCount += 1
        publish(now: now)
        if timeouts.record(at: now) {
            trip()
        } else {
            let current = snapshot.withLock { $0 }
            holdModifier = current.holdUnlockModifier
            updateHold(using: modifierFlags())
            synchronize(current, now: now)
        }
    }

    private func scheduleWarp(_ current: EngineSnapshot, now: UInt64) {
        guard !warpPending else { return }
        let elapsed = now - lastWarpNs
        if elapsed >= current.warpIntervalNs {
            warp(current, now: now)
        } else if let warpTimer {
            warpPending = true
            let delay = Double(current.warpIntervalNs - elapsed) / 1_000_000_000
            CFRunLoopTimerSetNextFireDate(warpTimer, CFAbsoluteTimeGetCurrent() + delay)
        }
    }

    private func flushPendingWarp() {
        guard warpPending else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let current = snapshot.withLock { $0 }
        synchronize(current, now: now)
        guard warpPending else { return }
        warpPending = false
        if position != warpedPosition || current.confinementMode == .coupledThrottled {
            scheduleWarp(current, now: now)
        }
        publish(now: now)
    }

    private func warp(_ current: EngineSnapshot, now: UInt64) {
        warpPending = false
        lastWarpNs = now
        let result = warpCursor(position)
        if current.confinementMode == .coupledThrottled, associateCursor(1) != .success {
            restoreAssociation()
        }
        guard result == .success else {
            consecutiveWarpFailures += 1
            if consecutiveWarpFailures >= 3 { trip() }
            return
        }
        consecutiveWarpFailures = 0
        warpedPosition = position
        warps.record(timestampNs: now)
        sample.lastWarpNs = now
        sample.values.warpRateHz = warps.rate(at: now)
    }

    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        if type == .tapDisabledByTimeout {
            recoverTimeout(now: now)
            return true
        }
        if type == .tapDisabledByUserInput {
            trip()
            return true
        }
        let current = snapshot.withLock { $0 }
        if type == .flagsChanged {
            holdModifier = current.holdUnlockModifier
            updateHold(using: event.flags)
            synchronize(current, now: now)
            return true
        }
        synchronize(current, now: now)
        let mode = effectiveMode(for: current)
        let button = type == .mouseMoved ? 0 : event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard buttons.allow(type, button: button, hitTarget: true) else { return false }
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if buttons.blocksDrag(button) {
                if mode == .confined || mode == .sensitivityOnly {
                    move(event, current: current, now: now)
                    if now - min(now, lastPublishedNs) >= 30_000_000 { publish(now: now) }
                }
                return false
            }
        default: break
        }
        guard mode == .confined || mode == .sensitivityOnly else { return true }

        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            move(event, current: current, now: now)
        default:
            if warpedPosition != position || (current.confinementMode == .coupledThrottled && event.location != position) {
                warp(current, now: now)
            }
            if mode == .confined, let targetID = current.targetID {
                let routedID = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
                let safe = ButtonSequences.hitsTarget(position: position, bounds: current.targetBounds,
                    regions: current.regions, routedWindowID: routedID, targetID: targetID,
                    overlappingRects: current.overlappingRects)
                if type != .leftMouseUp && type != .rightMouseUp && type != .otherMouseUp,
                   !buttons.allow(type, button: button, hitTarget: safe) { return false }
            }
        }
        guard !tripped else { return true }
        event.location = position
        if now - min(now, lastPublishedNs) >= 30_000_000 { publish(now: now) }
        return true
    }

    private func move(_ event: CGEvent, current: EngineSnapshot, now: UInt64) {
        var dx = event.getDoubleValueField(.eventUnacceleratedPointerMovementX)
        var dy = event.getDoubleValueField(.eventUnacceleratedPointerMovementY)
        if dx == 0 && dy == 0 {
            dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
            dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
        }
        if dx != 0 || dy != 0 {
            let timestamp = event.timestamp
            polling.record(timestampNs: timestamp)
            sample.lastMovementNs = now
            sample.values.measuredPollingHz = polling.rate(at: timestamp)
        }
        let scale = current.regions.first { $0.bounds.contains(position) }?.scale ?? 1
        let delta = motion.delta(dx, dy, timestampNs: event.timestamp, tuning: current.tuning, backingScale: scale)
        let next = CGPoint(x: position.x + delta.x, y: position.y + delta.y)
        position = Display.project(next, onto: current.regions)
        let clamped = position != next
        if clamped { sample.values.clampedEventCount &+= 1 }
        let reported = relative.consume(delta)
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(max(Double(Int32.min), min(Double(Int32.max), reported.x))))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(max(Double(Int32.min), min(Double(Int32.max), reported.y))))

        let moved = hypot(position.x - warpedPosition.x, position.y - warpedPosition.y) >= 0.25
        let needsCorrection = clamped && (position != warpedPosition
            || (current.confinementMode == .coupledThrottled && event.location != position))
        if moved || needsCorrection { scheduleWarp(current, now: now) }
        else { warpPending = false }
    }
}
