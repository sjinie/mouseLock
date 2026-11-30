import AppKit
import ApplicationServices

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
    let layer: Int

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
        self.bounds = bounds
    }

    static func visible() -> [WindowInfo] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (rows as? [[String: Any]] ?? []).compactMap(WindowInfo.init)
    }
}

struct Display {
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

    static func current() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return Display(bounds: CGDisplayBounds(id), scale: screen.backingScaleFactor)
        }
    }
}

struct ButtonSequences {
    private var blocked = Set<Int64>()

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

// All input callbacks, workspace notifications and geometry refreshes run on the main run loop.
final class Pointer {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var target: WindowInfo?
    private var displays: [Display] = []
    private var relative = RelativeMovement()
    private var snapshot: [WindowInfo] = []
    private var position = CGPoint.zero
    private var motion = Motion()
    private var tuning = Tuning()
    private var buttons = ButtonSequences()
    private var regions: [Display] = []
    var onStop: (String) -> Void = { _ in }
    var active: Bool { tap != nil }
    var lockedPID: pid_t? { target?.pid }

    func start(tuning: Tuning, lock: Bool) -> String? {
        guard !active, tuning.valid else { return "DPI와 속도 설정을 확인하세요." }
        guard AXIsProcessTrusted() else { return "손쉬운 사용 권한을 허용한 뒤 다시 시도하세요." }
        guard let cursor = CGEvent(source: nil)?.location else { return "현재 포인터 위치를 읽을 수 없습니다." }
        displays = Display.current()
        target = nil
        if lock {
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            snapshot = WindowInfo.visible()
            guard let window = snapshot.first(where: { $0.pid == pid && $0.layer >= 0 && $0.bounds.contains(cursor) }),
                  window.pid == pid, window.pid != ProcessInfo.processInfo.processIdentifier else {
                return "게임을 맨 앞으로 가져온 뒤 커서를 게임 창 안에 두고 단축키를 누르세요."
            }
            target = window
        }
        updateRegions()
        guard !regions.isEmpty else { target = nil; return "잠글 수 있는 화면 영역이 없습니다." }

        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel]
        let mask = types.reduce(UInt64(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            let engine = Unmanaged<Pointer>.fromOpaque(context!).takeUnretainedValue()
            return engine.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            target = nil
            return "마우스 이벤트를 제어할 수 없습니다. 손쉬운 사용 권한을 확인하고 앱을 다시 여세요."
        }
        self.tuning = tuning
        relative = RelativeMovement()
        motion = Motion()
        buttons = ButtonSequences()
        position = Display.project(cursor, onto: regions)
        tap = port
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        if lock {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.refreshWindow() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        return nil
    }

    func stop(_ reason: String) {
        guard let port = tap else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(port)
        timer?.invalidate()
        timer = nil
        tap = nil
        source = nil
        target = nil
        onStop(reason)
    }

    private func updateRegions() {
        regions = displays.compactMap { display in
            guard let target else { return display }
            let clipped = target.bounds.insetBy(dx: 1, dy: 1).intersection(display.bounds)
            guard clipped.width >= 1, clipped.height >= 1 else { return nil }
            return Display(bounds: clipped, scale: display.scale)
        }
    }

    @discardableResult
    private func refreshWindow() -> Bool {
        guard let target else { return true }
        snapshot = WindowInfo.visible()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              let window = snapshot.first(where: { $0.id == target.id && $0.pid == target.pid }) else {
            stop("대상 창을 떠나 잠금을 해제했습니다.")
            return false
        }
        if window.bounds != target.bounds {
            self.target = window
            updateRegions()
            guard !regions.isEmpty else { stop("창이 화면 밖으로 이동했습니다."); return false }
            position = Display.project(position, onto: regions)
            CGWarpMouseCursorPosition(position)
        }
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stop("입력 제어가 중단되어 잠금을 해제했습니다.")
            return true
        }
        let moving = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(type)
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        var deliver = true
        if moving {
            deliver = type == .mouseMoved || !buttons.blocksDrag(button)
            let dx = event.getDoubleValueField(.eventUnacceleratedPointerMovementX)
            let dy = event.getDoubleValueField(.eventUnacceleratedPointerMovementY)
            if dx == 0 && dy == 0 && (event.getIntegerValueField(.mouseEventDeltaX) != 0 || event.getIntegerValueField(.mouseEventDeltaY) != 0) {
                stop("이 입력 장치에서 가속 전 이동량을 읽을 수 없어 보정을 해제했습니다.")
                return true
            }
            let scale = regions.first(where: { $0.bounds.contains(position) })?.scale ?? 1
            let delta = motion.delta(dx, dy, tuning: tuning, backingScale: scale)
            if dx == 0 && dy == 0 {
                position = Display.project(event.location, onto: regions)
            } else {
                position = Display.project(CGPoint(x: position.x + delta.x, y: position.y + delta.y), onto: regions)
            }
            let reported = relative.consume(delta)
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(reported.x))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(reported.y))
        } else if let target {
            let up = [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(type)
            if up {
                if !buttons.allow(type, button: button, hitTarget: true) { return false }
            } else {
                // Scroll bursts reuse geometry. A new press needs a current window/foreground check.
                if type != .scrollWheel && !refreshWindow() { return false }
                guard let current = self.target else { return false }
                let routedID = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
                func topWindow(_ p: CGPoint) -> CGWindowID? {
                    snapshot.first(where: { $0.bounds.contains(p) })?.id
                }
                let routedInside = routedID > 0 ? routedID == Int64(target.id) : topWindow(event.location) == target.id
                let samePixel = abs(position.x - event.location.x) < 0.5 && abs(position.y - event.location.y) < 0.5
                let safe = current.bounds.contains(event.location) && routedInside &&
                    (samePixel || topWindow(position) == target.id)
                if !buttons.allow(type, button: button, hitTarget: safe) { return false }
            }
        }
        if event.location != position {
            event.location = position
            CGWarpMouseCursorPosition(position)
        }
        return deliver
    }
}
