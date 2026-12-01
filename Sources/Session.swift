import CoreGraphics
import Foundation

struct LockedTarget: Equatable {
    var windowID: CGWindowID
    var pid: pid_t
    var bundleIdentifier: String?
    var appName: String
    var profileID: UUID?
    var edgeInsets: EdgeInsets
    var tuning: Tuning
    var isManualLock: Bool
}

enum SuspendReason: Equatable {
    case switchedApp(String), systemOverlay, spaceChanged, windowMinimized, windowHidden
    case systemSleep, screenChanged, tapRecoveryCircuitBreaker, manualPause
}

enum SessionState: Equatable {
    case idle
    case sensitivityOnly(tuning: Tuning)
    case armed(profileCount: Int)
    case locked(target: LockedTarget)
    case suspended(target: LockedTarget, reason: SuspendReason)
    case tempUnlocked(target: LockedTarget)

    var target: LockedTarget? {
        switch self {
        case let .locked(target), let .suspended(target, _), let .tempUnlocked(target): return target
        default: return nil
        }
    }

    var isActive: Bool {
        if case .sensitivityOnly = self { return true }
        return target != nil
    }
}

enum EngineMode: Equatable {
    case inactive, passthrough, sensitivityOnly, confined
}

struct FrontmostApplication: Equatable {
    let pid: pid_t
    let bundleIdentifier: String?
    let processName: String?
    let name: String

    func matches(_ target: LockedTarget) -> Bool {
        pid == target.pid || (bundleIdentifier != nil && bundleIdentifier == target.bundleIdentifier)
    }
}

struct SessionWindow {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect

    func meetsMinimum(of profile: GameProfile?) -> Bool {
        guard bounds.width > 0, bounds.height > 0 else { return false }
        guard let profile else { return true }
        return bounds.width >= profile.minWidth && bounds.height >= profile.minHeight
    }
}

struct SessionController {
    private(set) var state: SessionState = .idle
    private(set) var suppressedPID: pid_t?
    private var preferences: AppPreferences
    private var frontmost: FrontmostApplication?
    private var holdPressed = false
    private var systemUnavailable = false
    private var recoveryRequired = false
    private var manuallyPaused = false

    init(preferences: AppPreferences = AppPreferences()) {
        self.preferences = preferences
        state = restingState
    }

    var needsManualResume: Bool { recoveryRequired || manuallyPaused }

    var effectiveEngineMode: EngineMode {
        guard state.isActive else { return .inactive }
        guard !systemUnavailable, !recoveryRequired, !manuallyPaused else { return .passthrough }
        switch state {
        case .idle, .armed: return .inactive
        case .locked: return .confined
        case .sensitivityOnly: return .sensitivityOnly
        case .suspended(_, .switchedApp), .suspended(_, .windowHidden), .suspended(_, .windowMinimized):
            return preferences.suspendedSensitivityMode == .keepGlobal ? .sensitivityOnly : .passthrough
        case .suspended, .tempUnlocked: return .passthrough
        }
    }

    var effectiveTuning: Tuning {
        if case let .sensitivityOnly(tuning) = state { return tuning }
        if effectiveEngineMode == .sensitivityOnly { return preferences.tuning ?? Tuning() }
        return state.target?.tuning ?? preferences.tuning ?? Tuning()
    }

    private var restingState: SessionState {
        let count = preferences.autoLockProfiles.count
        return count > 0 ? .armed(profileCount: count) : .idle
    }

    mutating func updatePreferences(_ preferences: AppPreferences) {
        self.preferences = preferences
        switch state {
        case .idle, .armed: state = restingState
        case .sensitivityOnly:
            if let tuning = preferences.tuning { state = .sensitivityOnly(tuning: tuning) }
        case let .locked(target): state = .locked(target: revised(target))
        case let .suspended(target, reason): state = .suspended(target: revised(target), reason: reason)
        case let .tempUnlocked(target): state = .tempUnlocked(target: revised(target))
        }
    }

    private func revised(_ target: LockedTarget) -> LockedTarget {
        var target = target
        let profile = preferences.profiles.first { $0.id == target.profileID }
        target.edgeInsets = profile?.edgeInsets ?? preferences.defaultEdgeInsets
        target.tuning = profile?.customTuning.flatMap { $0.valid ? $0 : nil } ?? preferences.tuning ?? target.tuning
        return target
    }

    mutating func manualToggle(app: FrontmostApplication?, window: SessionWindow?) {
        if state.isActive { unlock(); return }
        frontmost = app
        guard !systemUnavailable else { return }
        if preferences.lockEnabled {
            guard let app, let window, let target = makeTarget(app: app, window: window, manual: true) else { return }
            state = .locked(target: target)
        } else {
            guard let tuning = preferences.tuning else { return }
            state = .sensitivityOnly(tuning: tuning)
        }
        suppressedPID = nil
        recoveryRequired = false
    }

    mutating func unlock() {
        let pid = state.target?.pid ?? frontmost?.pid
        suppressedPID = pid == frontmost?.pid ? pid : nil
        resetSession()
    }

    private mutating func resetSession() {
        state = restingState
        holdPressed = false
        recoveryRequired = false
        manuallyPaused = false
    }

    /// Activation and watcher snapshots use the same transition rules.
    mutating func frontmostAppChanged(_ app: FrontmostApplication?, windows: [SessionWindow],
                                      overlay: Bool = false, targetHidden: Bool = false) {
        if !overlay {
            if let app, app.pid != suppressedPID { suppressedPID = nil }
            frontmost = app
        }
        guard !systemUnavailable, !recoveryRequired, !manuallyPaused else { return }
        if var target = state.target {
            if overlay { suspend(.systemOverlay); return }
            if targetHidden { suspend(.windowHidden); return }
            guard let app, app.matches(target) else {
                if preferences.autoSuspendOnAppSwitch { suspend(.switchedApp(app?.name ?? "시스템")) }
                else { resetSession() }
                return
            }

            if app.pid == target.pid {
                if !windows.contains(where: { $0.pid == target.pid && $0.id == target.windowID }) {
                    if let replacement = replacementWindow(for: target, app: app, windows: windows) {
                        target.windowID = replacement.id
                    } else {
                        if case .suspended(_, .spaceChanged) = state { return }
                        suspend(.windowMinimized)
                        return
                    }
                }
            } else {
                let profile = preferences.profiles.first { $0.id == target.profileID }
                guard let window = windows.first(where: { $0.pid == app.pid && $0.meetsMinimum(of: profile) }) else {
                    suspend(.windowMinimized)
                    return
                }
                target.windowID = window.id
                target.pid = app.pid
                target.appName = app.name
            }
            state = holdPressed ? .tempUnlocked(target: target) : .locked(target: target)
        } else if case .armed = state, !overlay, let app, app.pid != suppressedPID,
                  let profile = preferences.autoLockProfiles.first(where: {
                      $0.matches(bundleIdentifier: app.bundleIdentifier, processName: app.processName)
                  }), let window = windows.first(where: { $0.pid == app.pid && $0.meetsMinimum(of: profile) }),
                  let target = makeTarget(app: app, window: window, manual: false, profile: profile) {
            state = .locked(target: target)
        }
    }

    private func replacementWindow(for target: LockedTarget, app: FrontmostApplication,
                                   windows: [SessionWindow]) -> SessionWindow? {
        guard !target.isManualLock, app.pid == target.pid,
              let profile = preferences.autoLockProfiles.first(where: { $0.id == target.profileID }),
              profile.matches(bundleIdentifier: app.bundleIdentifier, processName: app.processName) else { return nil }
        return windows.first { $0.pid == target.pid && $0.id != target.windowID && $0.meetsMinimum(of: profile) }
    }

    mutating func targetWindowDestroyed(app: FrontmostApplication?, windows: [SessionWindow], overlay: Bool = false) {
        guard let target = state.target,
              !windows.contains(where: { $0.pid == target.pid && $0.id == target.windowID }) else { return }
        if target.isManualLock || needsManualResume {
            if !overlay { frontmost = app }
            unlock()
        } else if !systemUnavailable, !overlay, let app,
                  replacementWindow(for: target, app: app, windows: windows) != nil {
            frontmostAppChanged(app, windows: windows)
        } else {
            resetSession()
        }
    }

    private func makeTarget(app: FrontmostApplication, window: SessionWindow, manual: Bool,
                            profile: GameProfile? = nil) -> LockedTarget? {
        guard window.pid == app.pid, window.meetsMinimum(of: profile) else { return nil }
        let profile = profile ?? preferences.profiles.first {
            $0.enabled && $0.matches(bundleIdentifier: app.bundleIdentifier, processName: app.processName)
        }
        guard let tuning = profile?.customTuning.flatMap({ $0.valid ? $0 : nil }) ?? preferences.tuning else { return nil }
        return LockedTarget(windowID: window.id, pid: app.pid, bundleIdentifier: app.bundleIdentifier,
                            appName: app.name, profileID: profile?.id, edgeInsets: profile?.edgeInsets ?? preferences.defaultEdgeInsets,
                            tuning: tuning, isManualLock: manual)
    }

    mutating func suspend(_ reason: SuspendReason) {
        if reason == .systemSleep { systemUnavailable = true }
        if reason == .tapRecoveryCircuitBreaker { recoveryRequired = true }
        if reason == .manualPause { manuallyPaused = true }
        if let target = state.target {
            let displayedReason: SuspendReason = recoveryRequired ? .tapRecoveryCircuitBreaker
                : manuallyPaused ? .manualPause : reason
            state = .suspended(target: target, reason: displayedReason)
        }
    }

    mutating func allowResume() {
        systemUnavailable = false
    }

    mutating func resumeManually() {
        recoveryRequired = false
        manuallyPaused = false
    }

    mutating func holdUnlockChanged(_ pressed: Bool) {
        holdPressed = pressed
        // Release stays in passthrough until the next foreground and window scan.
        if pressed, case let .locked(target) = state {
            state = .tempUnlocked(target: target)
        }
    }

    mutating func targetProcessTerminated(_ pid: pid_t) {
        if suppressedPID == pid { suppressedPID = nil }
        if state.target?.pid == pid { resetSession() }
    }
}
