import AppKit
import ApplicationServices
import os

struct WindowScan {
    let startedAt: UInt64
    let windows: [WindowInfo]
    let overlayActive: Bool
    private let targetID: CGWindowID?
    private let targetOverlaps: [CGRect]

    init(targetID: CGWindowID? = nil) {
        startedAt = DispatchTime.now().uptimeNanoseconds
        let visible = WindowInfo.visible()
        windows = visible
        overlayActive = Self.hasSystemOverlay(in: visible)
        self.targetID = targetID
        targetOverlaps = targetID.flatMap { id in
            visible.first(where: { $0.id == id }).map { Self.overlaps(above: $0, in: visible) }
        } ?? []
    }

    func candidates(including target: LockedTarget?) -> [SessionWindow] {
        windows.compactMap { window in
            guard window.layer == 0 || (window.id == target?.windowID && window.pid == target?.pid) else { return nil }
            return SessionWindow(id: window.id, pid: window.pid, bounds: window.bounds)
        }
    }

    func manualCandidate(pid: pid_t, cursor: CGPoint) -> SessionWindow? {
        guard let window = windows.first(where: { $0.pid == pid && $0.layer >= 0 && $0.bounds.contains(cursor) })
        else { return nil }
        return SessionWindow(id: window.id, pid: window.pid, bounds: window.bounds)
    }

    func window(for target: LockedTarget) -> WindowInfo? {
        windows.first { $0.id == target.windowID && $0.pid == target.pid }
    }

    func overlappingRects(above target: WindowInfo) -> [CGRect] {
        target.id == targetID ? targetOverlaps : Self.overlaps(above: target, in: windows)
    }

    private static func overlaps(above target: WindowInfo, in windows: [WindowInfo]) -> [CGRect] {
        let normal = Int(CGWindowLevelForKey(.normalWindow))
        let floating = Int(CGWindowLevelForKey(.floatingWindow))
        // Quartz lists on-screen windows in front-to-back order.
        return windows.prefix { $0.id != target.id }.compactMap {
            (normal...floating).contains($0.layer) && $0.bounds.intersects(target.bounds) ? $0.bounds : nil
        }
    }

    private static func hasSystemOverlay(in windows: [WindowInfo]) -> Bool {
        let floating = Int(CGWindowLevelForKey(.floatingWindow))
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        let status = Int(CGWindowLevelForKey(.statusWindow))
        var owners: [pid_t: String] = [:]
        for window in windows where window.layer > floating && window.bounds.width >= 100 && window.bounds.height >= 64 {
            let owner = owners[window.pid] ?? (NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier
                ?? window.ownerName).lowercased()
            owners[window.pid] = owner
            switch owner {
            case "com.apple.spotlight", "com.apple.spotlightui", "spotlight":
                return true
            case "com.apple.dock", "dock":
                if let name = window.name, ["App Switcher", "Mission Control", "Launchpad", "Expose"].contains(name) {
                    return true
                }
                // App Switcher and Launchpad are above the Dock. Older Mission
                // Control uses a display-sized Dock surface below those layers.
                if window.layer > dockLevel || (window.layer == 18 && coversDisplay(window.bounds)) { return true }
            case "com.apple.windowmanager", "windowmanager":
                if window.layer == 19 && coversDisplay(window.bounds) { return true }
            case "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.notificationcenter",
                 "controlcenter", "control center", "notificationcenter", "notification center":
                if window.layer >= status { return true }
            default: break
            }
        }
        return false
    }

    private static func coversDisplay(_ bounds: CGRect) -> Bool {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithRect(bounds, 1, &display, &count) == .success, count != 0 else { return false }
        return bounds.insetBy(dx: -4, dy: -4).contains(CGDisplayBounds(display))
    }
}

// Main run loop owns the workspace notifications and AX registrations. Periodic
// WindowServer enumeration and overlay classification run on a utility queue.
final class WindowWatcher {
    enum Event {
        case changed, activated
        case deactivated(pid_t)
        case hidden(pid_t)
        case terminated(pid_t)
        case spaceChanged, screenChanged, windowMinimized, windowDestroyed, sleep, wake
        case scan(WindowScan)

        init(axNotification: String) {
            switch axNotification {
            case kAXWindowMiniaturizedNotification: self = .windowMinimized
            case kAXUIElementDestroyedNotification: self = .windowDestroyed
            default: self = .changed
            }
        }
    }

    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private let queue = DispatchQueue(label: "com.sjinie.mouselock.window-watcher", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let watchedID = OSAllocatedUnfairLock(initialState: Optional<CGWindowID>.none)
    private var timerGeneration: UInt64 = 0
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var observedWindow: AXUIElement?
    private var observedWindowMatchesTarget = false
    private var windowRegistrations: [String] = []
    private var retry: DispatchWorkItem?
    private var sleeping = false
    private var screensAsleep = false
    private var sessionInactive = false

    var onEvent: (Event) -> Void = { _ in }

    static func describe(_ app: NSRunningApplication) -> FrontmostApplication {
        FrontmostApplication(pid: app.processIdentifier, bundleIdentifier: app.bundleIdentifier,
                             processName: app.executableURL?.lastPathComponent ?? app.localizedName,
                             name: app.localizedName ?? app.executableURL?.lastPathComponent ?? "앱")
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didActivateApplicationNotification) { watcher, _ in watcher.onEvent(.activated) }
        observe(center, NSWorkspace.didDeactivateApplicationNotification) { watcher, notification in
            if let pid = Self.application(in: notification)?.processIdentifier { watcher.onEvent(.deactivated(pid)) }
        }
        observe(center, NSWorkspace.didHideApplicationNotification) { watcher, notification in
            if let pid = Self.application(in: notification)?.processIdentifier { watcher.onEvent(.hidden(pid)) }
        }
        observe(center, NSWorkspace.didUnhideApplicationNotification) { watcher, _ in watcher.onEvent(.changed) }
        observe(center, NSWorkspace.didTerminateApplicationNotification) { watcher, notification in
            if let pid = Self.application(in: notification)?.processIdentifier { watcher.onEvent(.terminated(pid)) }
        }
        observe(center, NSWorkspace.activeSpaceDidChangeNotification) { watcher, _ in watcher.onEvent(.spaceChanged) }
        observe(center, NSWorkspace.willSleepNotification) { watcher, _ in watcher.sleeping = true; watcher.powerChanged() }
        observe(center, NSWorkspace.didWakeNotification) { watcher, _ in watcher.sleeping = false; watcher.powerChanged() }
        observe(center, NSWorkspace.screensDidSleepNotification) { watcher, _ in watcher.screensAsleep = true; watcher.powerChanged() }
        observe(center, NSWorkspace.screensDidWakeNotification) { watcher, _ in watcher.screensAsleep = false; watcher.powerChanged() }
        observe(center, NSWorkspace.sessionDidResignActiveNotification) { watcher, _ in watcher.sessionInactive = true; watcher.powerChanged() }
        observe(center, NSWorkspace.sessionDidBecomeActiveNotification) { watcher, _ in watcher.sessionInactive = false; watcher.powerChanged() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { watcher, _ in watcher.onEvent(.screenChanged) }
    }

    private func powerChanged() {
        onEvent(sleeping || screensAsleep || sessionInactive ? .sleep : .wake)
    }

    private static func application(in notification: Notification) -> NSRunningApplication? {
        notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping (WindowWatcher, Notification) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            if let self { action(self, notification) }
        }
        observations.append((center, token))
    }

    func setPeriodic(for id: CGWindowID?) {
        watchedID.withLock { $0 = id }
        guard (id != nil) != (timer != nil) else { return }
        timerGeneration &+= 1
        if id != nil {
            let generation = timerGeneration
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250), leeway: .milliseconds(25))
            source.setEventHandler { [weak self] in
                guard let id = self?.watchedID.withLock({ $0 }) else { return }
                let scan = WindowScan(targetID: id)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.timerGeneration == generation else { return }
                    self.onEvent(.scan(scan))
                }
            }
            timer = source
            source.resume()
        } else {
            timer?.cancel()
            timer = nil
        }
    }

    /// A one-shot refresh lets a newly activated game publish its first window.
    func retryOnce() {
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onEvent(.changed) }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
    }

    func observeWindows(pid: pid_t?, expectedBounds: CGRect?) {
        let pidChanged = pid != observedPID
        if pidChanged { detachAX() }
        guard let pid, AXIsProcessTrusted() else { return }
        if observer == nil {
            var candidate: AXObserver?
            let result = AXObserverCreate(pid, { _, element, notification, context in
                guard let context else { return }
                let watcher = Unmanaged<WindowWatcher>.fromOpaque(context).takeUnretainedValue()
                let event = Event(axNotification: notification as String)
                if case .windowDestroyed = event {
                    guard let observed = watcher.observedWindow, CFEqual(element, observed) else { return }
                    guard watcher.observedWindowMatchesTarget else { watcher.onEvent(.changed); return }
                }
                watcher.onEvent(event)
            }, &candidate)
            guard result == .success, let candidate else { return }
            observer = candidate
            observedPID = pid
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification] {
                _ = AXObserverAddNotification(candidate, app, name as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(candidate), .commonModes)
        }
        guard let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let selection = axWindow(in: app, matching: expectedBounds)
        if let observedWindow, let selection, CFEqual(observedWindow, selection.element) {
            observedWindowMatchesTarget = selection.matchesTarget
            return
        }
        if selection == nil && observedWindow == nil { return }
        detachAXWindow(from: observer)
        guard let (window, matchesTarget) = selection else { return }
        observedWindow = window
        observedWindowMatchesTarget = matchesTarget
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
                     kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification] {
            if AXObserverAddNotification(observer, window, name as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success {
                windowRegistrations.append(name)
            }
        }
    }

    private func axWindow(in app: AXUIElement, matching bounds: CGRect?) -> (element: AXUIElement, matchesTarget: Bool)? {
        if let bounds {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
               let windows = value as? [AXUIElement] {
                if let match = windows.first(where: { window in
                    var origin = CGPoint.zero
                    var size = CGSize.zero
                    return readAX(window, kAXPositionAttribute, .cgPoint, &origin)
                        && readAX(window, kAXSizeAttribute, .cgSize, &size)
                        && abs(origin.x - bounds.minX) < 2 && abs(origin.y - bounds.minY) < 2
                        && abs(size.width - bounds.width) < 2 && abs(size.height - bounds.height) < 2
                }) { return (match, true) }
            }
        } else if let observedWindow {
            // A minimized or off-Space window may no longer be the focused AX window.
            return (observedWindow, observedWindowMatchesTarget)
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // Focus may land on another window of the same app.
        return (value as! AXUIElement, false)
    }

    private func readAX<T>(_ element: AXUIElement, _ key: String, _ type: AXValueType, _ result: inout T) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(value as! AXValue, type, $0) }
    }

    private func detachAXWindow(from observer: AXObserver) {
        if let observedWindow {
            for name in windowRegistrations { AXObserverRemoveNotification(observer, observedWindow, name as CFString) }
        }
        observedWindow = nil
        observedWindowMatchesTarget = false
        windowRegistrations.removeAll()
    }

    private func detachAX() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            detachAXWindow(from: observer)
        }
        observer = nil
        observedPID = nil
    }

    func stop() {
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
        retry?.cancel()
        retry = nil
        setPeriodic(for: nil)
        detachAX()
    }

    deinit { stop() }
}
