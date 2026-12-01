import AppKit
import os
#if MOUSELOCK_INTEGRATION_CHECKS
import Security
#endif

@main
struct Checks {
    static func main() throws {
        var tuning = Tuning()
        var motion = Motion()
        assert(tuning.valid)
        for (index, gain) in Tuning.gains.enumerated() {
            tuning.speed = index + 1
            assert(motion.delta(32, -64, tuning: tuning, backingScale: 1) == CGPoint(x: 32 * gain, y: -64 * gain))
        }
        tuning.speed = 6
        tuning.targetDPI = 400
        assert(motion.delta(8, -4, tuning: tuning, backingScale: 2) == CGPoint(x: 2, y: -1))
        tuning.targetDPI = 800
        tuning.enhanced = true
        let slow = motion.delta(1, 0, tuning: tuning, backingScale: 1).x
        assert(abs(slow - 0.56854) < 0.002)
        let fast = motion.delta(40, 0, tuning: tuning, backingScale: 1).x
        assert(motion.delta(0, 0, tuning: tuning, backingScale: 1) == .zero)
        let steady = motion.delta(-40, 0, tuning: tuning, backingScale: 1).x
        assert(fast > 40 * slow && -steady > fast)
        tuning.windowsScale = 2
        assert(abs(motion.delta(-40, 0, tuning: tuning, backingScale: 2).x - steady) < 1e-8)
        tuning.currentDPI = 0
        assert(!tuning.valid)

        let frame = CGRect(x: -800, y: -100, width: 320, height: 200)
        assert(confined(CGPoint(x: -1000, y: 800), to: frame, margin: 1, pixel: 0.5) == CGPoint(x: -799, y: 98.5))
        let inside = CGPoint(x: -720.25, y: -37.5)
        assert(confined(inside, to: frame) == inside)

        let monitors = [Display(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1),
                        Display(bounds: CGRect(x: 100, y: 0, width: 100, height: 100), scale: 2)]
        var cursor = CGPoint(x: 99, y: 50)
        for _ in 0..<100 { cursor.x += 0.25; cursor = Display.project(cursor, onto: monitors) }
        assert(cursor.x == 124)
        var relative = RelativeMovement()
        var travel = 0.0
        for _ in 0..<100 { travel += relative.consume(CGPoint(x: 0.25, y: 0)).x }
        assert(travel == 25)

        var buttons = ButtonSequences()
        assert(!buttons.allow(.leftMouseDown, button: 0, hitTarget: false))
        assert(buttons.blocksDrag(0))
        assert(buttons.allow(.rightMouseDown, button: 1, hitTarget: true))
        assert(!buttons.allow(.leftMouseUp, button: 0, hitTarget: true))
        assert(!buttons.blocksDrag(0))
        assert(buttons.allow(.rightMouseUp, button: 1, hitTarget: false))
        assert(!buttons.allow(.scrollWheel, button: 0, hitTarget: false))
        assert(buttons.allow(.leftMouseUp, button: 0, hitTarget: false), "잠금 전 누른 버튼의 해제")
        checkHighPolling()
        checkClickIsolation()
        checkTapTimeouts()
        checkCursorRestoration()
        checkTapHoldReleaseAndTimeout()
        checkBlockedDragMovement()
        checkSessions()
        try checkPreferences()
        #if MOUSELOCK_INTEGRATION_CHECKS
        checkAppIntegration()
        #endif
        print("PASS — motion, polling, geometry, click isolation, tap recovery, sessions, preferences")
    }

    static func checkHighPolling() {
        let tuning = Tuning(enhanced: true)
        var baseline = 0.0
        for hz in [125, 1000, 4000, 8000] {
            var motion = Motion()
            var rate = PollingRateEstimator()
            let interval = UInt64(1_000_000_000 / hz)
            let packet = 1000.0 / Double(hz)
            var travel = 0.0
            for i in 0..<(2 * hz) {
                let timestamp = UInt64(i + 1) * interval
                rate.record(timestampNs: timestamp)
                let delta = motion.delta(packet, -packet / 2, timestampNs: timestamp, tuning: tuning, backingScale: 2)
                if i >= hz { travel += delta.x }
            }
            if hz == 125 { baseline = travel }
            assert(abs(travel - baseline) < 0.001, "125–8000 Hz normalized travel")
            assert(abs(rate.rate(at: 2_000_000_000) - Double(hz)) < 0.01)
            assert(rate.rate(at: 2_101_000_000) == 0)
            rate.record(timestampNs: 2_101_000_000)
            assert(rate.rate(at: 2_101_000_000) == 0)
            rate.record(timestampNs: 2_101_000_000 + interval)
            assert(abs(rate.rate(at: 2_101_000_000 + interval) - Double(hz)) < 0.01)
            var fresh = Motion()
            assert(motion.delta(1, 0, timestampNs: 2_060_000_000, tuning: tuning, backingScale: 1)
                == fresh.delta(1, 0, timestampNs: 2_060_000_000, tuning: tuning, backingScale: 1))
        }
        let frame = CGRect(x: -10, y: 10, width: 100, height: 100)
        let outside = CGPoint(x: -12, y: 120)
        assert(confined(outside, to: frame, insets: .borderless) == CGPoint(x: -9, y: 108))
        assert(confined(outside, to: frame, insets: .tight) == CGPoint(x: -8, y: 107))
        assert(confined(.zero, to: frame, insets: .windowed).y == 38)
        let tiny = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        assert(tiny.contains(confined(outside, to: tiny, insets: .windowed)))
    }

    static func checkClickIsolation() {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        let regions = Display.confinedRegions(for: bounds, insets: .tight,
            on: [Display(bounds: bounds, scale: 2)])
        let overlap = CGRect(x: 40, y: 40, width: 100, height: 100)
        func hit(_ x: CGFloat, _ y: CGFloat, routed: Int64 = 10) -> Bool {
            ButtonSequences.hitsTarget(position: CGPoint(x: x, y: y), bounds: bounds, regions: regions,
                routedWindowID: routed, targetID: 10, overlappingRects: [overlap])
        }
        assert(hit(20, 20))
        assert(hit(20, 20, routed: 0))
        assert(!hit(20, 20, routed: 11))
        assert(!hit(50, 50))
        assert(!hit(1, 1))
        assert(!hit(640, 480))

        var relative = RelativeMovement()
        assert(relative.consume(CGPoint(x: 0.75, y: -0.75)) == .zero)
        relative.reset()
        assert(relative.consume(CGPoint(x: 0.75, y: -0.75)) == .zero)
    }

    static func checkTapTimeouts() {
        var timeouts = TapTimeouts()
        assert(!timeouts.record(at: 1_000_000_000))
        assert(!timeouts.record(at: 2_000_000_000))
        assert(!timeouts.record(at: 3_000_000_001))
        assert(timeouts.record(at: 4_000_000_000))
    }

    static func tapSnapshot(_ mode: EngineMode, generation: UInt64 = 1, holdRevision: UInt64 = 0) -> EngineSnapshot {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        return EngineSnapshot(activeMode: mode, regions: [Display(bounds: bounds, scale: 1)], targetID: 10,
            targetBounds: bounds, overlappingRects: [CGRect(x: 0, y: 0, width: 20, height: 20)],
            tuning: Tuning(), confinementMode: .decoupledZeroEscape, warpIntervalNs: 0,
            holdUnlockModifier: .fn, generation: generation, holdRevision: holdRevision)
    }

    static func checkCursorRestoration() {
        let snapshot = OSAllocatedUnfairLock(initialState: tapSnapshot(.confined))
        let samples = OSAllocatedUnfairLock(initialState: DiagnosticSample())
        let move = CGEvent(source: nil)!
        var attempts = 0
        var failures = 0
        let worker = TapWorker(snapshot: snapshot, samples: samples, associateCursor: { associate in
            if associate == 0 { return .success }
            attempts += 1
            return attempts <= failures ? .failure : .success
        }, cursorLocation: { .zero }, modifierFlags: { [] }, warpCursor: { _ in .success })
        func isDisassociated() -> Bool { samples.withLock { $0.values.cursorDisassociated } }
        assert(worker.handle(.mouseMoved, move) && isDisassociated())

        failures = 2
        snapshot.withLock { $0 = tapSnapshot(.passthrough) }
        assert(worker.handle(.mouseMoved, move) && isDisassociated() && attempts == 1)
        assert(worker.handle(.mouseMoved, move) && isDisassociated() && attempts == 2)
        let deadline = Date().addingTimeInterval(1)
        while isDisassociated(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        assert(!isDisassociated() && attempts == 3, "Restore retries without mouse events")
        RunLoop.current.run(until: Date().addingTimeInterval(0.06))
        assert(attempts == 3, "Successful restoration cancels the retry timer")

        snapshot.withLock { $0 = tapSnapshot(.confined) }
        assert(worker.handle(.mouseMoved, move) && isDisassociated())
        snapshot.withLock { $0 = tapSnapshot(.inactive) }
        failures = attempts + 1
        worker.restoreAssociationOnExit()
        assert(!isDisassociated() && attempts == 5, "Teardown retries a failed restore")
        failures = .max
        worker.restoreAssociationOnExit()
        assert(isDisassociated() && attempts == 8, "Teardown has a finite retry budget")
    }

    static func checkTapHoldReleaseAndTimeout() {
        let snapshot = OSAllocatedUnfairLock(initialState: tapSnapshot(.confined))
        let samples = OSAllocatedUnfairLock(initialState: DiagnosticSample())
        var cursor = CGPoint(x: 10, y: 10)
        var flags: CGEventFlags = []
        let worker = TapWorker(snapshot: snapshot, samples: samples, associateCursor: { _ in .success },
            cursorLocation: { cursor }, modifierFlags: { flags }, warpCursor: { _ in .success })
        let event = CGEvent(source: nil)!
        assert(worker.handle(.mouseMoved, event) && event.location == cursor)
        cursor = CGPoint(x: 80, y: 80)
        assert(worker.handle(.tapDisabledByTimeout, event))
        assert(worker.handle(.mouseMoved, event) && event.location == cursor, "Timeout re-samples the cursor")

        flags = .maskSecondaryFn
        event.flags = flags
        assert(worker.handle(.flagsChanged, event))
        assert(!samples.withLock { $0.values.cursorDisassociated })
        // Even a new confined generation may have been published before the release was scanned.
        snapshot.withLock { $0 = tapSnapshot(.confined, generation: 2, holdRevision: 1) }
        event.flags = []
        assert(worker.handle(.flagsChanged, event))
        assert(!samples.withLock { $0.values.cursorDisassociated })
        snapshot.withLock { $0 = tapSnapshot(.confined, generation: 3, holdRevision: 2) }
        assert(worker.handle(.mouseMoved, event))
        assert(samples.withLock { $0.values.cursorDisassociated })

        event.flags = flags
        assert(worker.handle(.flagsChanged, event))
        snapshot.withLock { $0 = tapSnapshot(.passthrough, generation: 4, holdRevision: 3) }
        flags = []
        assert(worker.handle(.tapDisabledByTimeout, event))
        assert(!samples.withLock { $0.values.cursorDisassociated })
        snapshot.withLock { $0 = tapSnapshot(.confined, generation: 5, holdRevision: 4) }
        assert(worker.handle(.mouseMoved, event))
        assert(samples.withLock { $0.values.cursorDisassociated }, "Timeout detects a missed modifier release")
        assert(samples.withLock { $0.values.timeoutRecoveryCount } == 2)
    }

    static func checkBlockedDragMovement() {
        let sequences: [(CGEventType, CGEventType, CGEventType)] = [
            (.leftMouseDown, .leftMouseDragged, .leftMouseUp),
            (.rightMouseDown, .rightMouseDragged, .rightMouseUp),
            (.otherMouseDown, .otherMouseDragged, .otherMouseUp)
        ]
        for (index, sequence) in sequences.enumerated() {
            let (down, drag, up) = sequence
            let button = CGMouseButton(rawValue: UInt32(index))!
            let snapshot = OSAllocatedUnfairLock(initialState: tapSnapshot(.confined))
            let samples = OSAllocatedUnfairLock(initialState: DiagnosticSample())
            let start = CGPoint(x: 10, y: 10)
            var cursor = start
            let worker = TapWorker(snapshot: snapshot, samples: samples, associateCursor: { _ in .success },
                cursorLocation: { start }, modifierFlags: { [] }, warpCursor: { cursor = $0; return .success })
            func mouseEvent(_ type: CGEventType) -> CGEvent {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: start, mouseButton: button)!
            }
            assert(!worker.handle(down, mouseEvent(down)))
            if button == .center {
                snapshot.withLock { $0 = tapSnapshot(.sensitivityOnly, generation: 2) }
            }
            let dragEvent = mouseEvent(drag)
            dragEvent.setIntegerValueField(.mouseEventDeltaX, value: 200)
            assert(!worker.handle(drag, dragEvent))
            assert(cursor == CGPoint(x: 99, y: 10))
            assert(!worker.handle(up, mouseEvent(up)))
        }
    }

    #if MOUSELOCK_INTEGRATION_CHECKS
    static func checkAppIntegration() {
        var settingsOpened = 0
        AppDelegate.presentOnboardingIfNeeded(trusted: true) { settingsOpened += 1 }
        assert(settingsOpened == 0)
        AppDelegate.presentOnboardingIfNeeded(trusted: false) { settingsOpened += 1 }
        assert(settingsOpened == 1)

        guard case .windowDestroyed = WindowWatcher.Event(axNotification: kAXUIElementDestroyedNotification),
              case .windowMinimized = WindowWatcher.Event(axNotification: kAXWindowMiniaturizedNotification),
              case .changed = WindowWatcher.Event(axNotification: kAXWindowMovedNotification) else {
            preconditionFailure("AX window event classification")
        }

        let local = "MouseLock Code Signing"
        assert(SigningInfo.description(certificateName: local, validity: errSecSuccess, isAdHoc: false)
               == "\(local) (로컬 인증서 · 신뢰됨)")
        assert(SigningInfo.description(certificateName: local, validity: errSecNotTrusted, isAdHoc: false,
                                       integrity: errSecCSSignatureUntrusted)
               == "\(local) (로컬 인증서 · 신뢰 설정 필요)")
        assert(SigningInfo.description(certificateName: local, validity: errSecCSSignatureFailed, isAdHoc: false,
                                       integrity: errSecCSSignatureFailed)
               == "유효한 코드 서명을 확인할 수 없음")
        assert(SigningInfo.description(certificateName: "Developer ID Application", validity: errSecSuccess, isAdHoc: false)
               == "Developer ID Application")
        assert(SigningInfo.description(certificateName: "Developer ID Application", validity: errSecNotTrusted, isAdHoc: false)
               == "유효한 코드 서명을 확인할 수 없음")
        assert(SigningInfo.currentDescription() == "임시 서명 (Ad-hoc)")
        print("PASS — Accessibility onboarding, AX notifications, signing descriptions")
    }
    #endif

    static func checkSessions() {
        let profile = GameProfile.leagueOfLegends
        let game = FrontmostApplication(pid: 42, bundleIdentifier: profile.bundleIdentifier,
            processName: "LeagueofLegends", name: "League")
        let browser = FrontmostApplication(pid: 43, bundleIdentifier: "com.google.Chrome",
            processName: "Google Chrome", name: "Chrome")
        let riot = FrontmostApplication(pid: 44, bundleIdentifier: "com.riotgames.RiotGames.RiotClient",
            processName: "LeagueofLegends", name: "Riot")
        let lobby = FrontmostApplication(pid: 45, bundleIdentifier: nil, processName: "LeagueClientUx", name: "Lobby")
        let eligible = SessionWindow(id: 11, pid: game.pid, bounds: CGRect(x: 20, y: 20, width: 640, height: 480))
        let splash = SessionWindow(id: 10, pid: game.pid, bounds: CGRect(x: 20, y: 20, width: 639, height: 480))
        let short = SessionWindow(id: 14, pid: game.pid, bounds: CGRect(x: 20, y: 20, width: 640, height: 479))
        let riotWindow = SessionWindow(id: 12, pid: riot.pid, bounds: eligible.bounds)
        let lobbyWindow = SessionWindow(id: 13, pid: lobby.pid, bounds: eligible.bounds)
        var preferences = AppPreferences()
        let armed = SessionState.armed(profileCount: 1)
        var session = SessionController(preferences: preferences)

        assert(profile.matches(bundleIdentifier: nil, processName: "LeagueofLegends"))
        assert(session.state == armed && session.effectiveEngineMode == .inactive)
        session.frontmostAppChanged(riot, windows: [riotWindow])
        assert(session.state == armed)
        session.frontmostAppChanged(lobby, windows: [lobbyWindow])
        assert(session.state == armed)
        session.frontmostAppChanged(game, windows: [splash, short])
        assert(session.state == armed)
        session.frontmostAppChanged(game, windows: [splash, eligible], overlay: true)
        assert(session.state == armed)
        session.frontmostAppChanged(game, windows: [splash, eligible])
        guard case .locked(let target) = session.state else { preconditionFailure("GameClient should auto-lock") }
        let locked = SessionState.locked(target: target)
        assert(target.windowID == eligible.id && target.edgeInsets == .tight && !target.isManualLock)
        assert(session.effectiveEngineMode == .confined)

        session.frontmostAppChanged(browser, windows: [eligible])
        assert(session.state == .suspended(target: target, reason: .switchedApp("Chrome")))
        assert(session.effectiveEngineMode == .passthrough)
        preferences.suspendedSensitivityMode = .keepGlobal
        session.updatePreferences(preferences)
        assert(session.effectiveEngineMode == .sensitivityOnly)
        session.frontmostAppChanged(game, windows: [eligible], overlay: true)
        assert(session.state == .suspended(target: target, reason: .systemOverlay))
        assert(session.effectiveEngineMode == .passthrough)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)

        session.holdUnlockChanged(true)
        assert(session.state == .tempUnlocked(target: target) && session.effectiveEngineMode == .passthrough)
        session.holdUnlockChanged(false)
        assert(session.state == .tempUnlocked(target: target) && session.effectiveEngineMode == .passthrough)
        session.frontmostAppChanged(game, windows: [eligible], overlay: true)
        assert(session.state == .suspended(target: target, reason: .systemOverlay))
        assert(session.effectiveEngineMode == .passthrough)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)
        session.frontmostAppChanged(game, windows: [])
        assert(session.state == .suspended(target: target, reason: .windowMinimized))
        session.frontmostAppChanged(game, windows: [eligible], targetHidden: true)
        assert(session.state == .suspended(target: target, reason: .windowHidden))
        session.suspend(.spaceChanged)
        session.frontmostAppChanged(game, windows: [])
        assert(session.state == .suspended(target: target, reason: .spaceChanged))
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)

        session.suspend(.systemSleep)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == .suspended(target: target, reason: .systemSleep))
        session.allowResume()
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)
        session.suspend(.tapRecoveryCircuitBreaker)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.needsManualResume && session.effectiveEngineMode == .passthrough)
        session.resumeManually()
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)

        session.manualToggle(app: game, window: eligible)
        assert(session.state == armed && session.suppressedPID == game.pid)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == armed)
        session.manualToggle(app: game, window: eligible)
        assert(session.state.target?.isManualLock == true && session.suppressedPID == nil)
        session.holdUnlockChanged(true)
        session.manualToggle(app: game, window: eligible)
        assert(session.state == armed)
        session.frontmostAppChanged(browser, windows: [eligible])
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)
        session.frontmostAppChanged(browser, windows: [eligible])
        session.manualToggle(app: browser, window: nil)
        assert(session.state == armed)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.state == locked)
        session.targetProcessTerminated(game.pid)
        assert(session.state == armed)

        preferences.profiles[0].customTuning = Tuning(speed: 8)
        session.updatePreferences(preferences)
        session.frontmostAppChanged(game, windows: [eligible])
        assert(session.effectiveTuning.speed == 8)
        session.frontmostAppChanged(browser, windows: [])
        assert(session.effectiveTuning.speed == 6)
        let relaunched = FrontmostApplication(pid: 46, bundleIdentifier: game.bundleIdentifier,
            processName: game.processName, name: game.name)
        let replacement = SessionWindow(id: 15, pid: relaunched.pid, bounds: eligible.bounds)
        session.frontmostAppChanged(relaunched, windows: [eligible])
        assert(session.effectiveEngineMode == .sensitivityOnly)
        session.frontmostAppChanged(relaunched, windows: [replacement])
        assert(session.state.target?.pid == relaunched.pid && session.state.target?.windowID == replacement.id)
        assert(session.effectiveTuning.speed == 8)

        session = SessionController(preferences: preferences)
        session.frontmostAppChanged(game, windows: [eligible])
        let recreated = SessionWindow(id: 16, pid: game.pid, bounds: eligible.bounds)
        session.frontmostAppChanged(game, windows: [splash, recreated])
        assert(session.state.target?.windowID == recreated.id && session.effectiveEngineMode == .confined)
        session.targetWindowDestroyed(app: game, windows: [eligible, recreated])
        assert(session.state.target?.windowID == recreated.id)
        session.targetWindowDestroyed(app: game, windows: [eligible])
        assert(session.state.target?.windowID == eligible.id && session.effectiveEngineMode == .confined)
        session.suspend(.windowMinimized)
        session.targetWindowDestroyed(app: game, windows: [splash])
        assert(session.state == armed)
        session.frontmostAppChanged(game, windows: [eligible])
        session.targetWindowDestroyed(app: game, windows: [recreated], overlay: true)
        assert(session.state == armed && session.effectiveEngineMode == .inactive)

        preferences.profiles[0].customTuning = nil
        preferences.autoSuspendOnAppSwitch = false
        preferences.autoLockProfilesEnabled = false
        preferences.lockEnabled = true
        session = SessionController(preferences: preferences)
        session.manualToggle(app: game, window: eligible)
        session.frontmostAppChanged(browser, windows: [eligible])
        assert(session.state == .idle)
        preferences.lockEnabled = false
        session.updatePreferences(preferences)
        session.manualToggle(app: browser, window: nil)
        assert(session.state == .sensitivityOnly(tuning: Tuning()))
        session.suspend(.manualPause)
        assert(session.effectiveEngineMode == .passthrough)
        session.resumeManually()
        assert(session.effectiveEngineMode == .sensitivityOnly)
        session.manualToggle(app: browser, window: nil)
        assert(session.state == .idle)

        preferences.lockEnabled = true
        session = SessionController(preferences: preferences)
        session.manualToggle(app: game, window: eligible)
        session.targetProcessTerminated(game.pid)
        assert(session.state == .idle)
        session.manualToggle(app: game, window: eligible)
        session.targetWindowDestroyed(app: game, windows: [recreated])
        assert(session.state == .idle)

        session = SessionController()
        session.manualToggle(app: game, window: eligible)
        session.frontmostAppChanged(browser, windows: [eligible])
        session.targetWindowDestroyed(app: game, windows: [recreated])
        session.frontmostAppChanged(game, windows: [recreated])
        assert(session.state == armed && session.suppressedPID == game.pid)
    }

    static func checkPreferences() throws {
        let suite = "mouselock.tests.\(UUID().uuidString)"
        let legacySuite = "\(suite).v1"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Test preferences suite") }
        guard let legacyDefaults = UserDefaults(suiteName: legacySuite) else { preconditionFailure("Legacy preferences suite") }
        defer {
            defaults.removePersistentDomain(forName: suite)
            legacyDefaults.removePersistentDomain(forName: legacySuite)
        }

        let legacy = Data(#"{"actual":" 1600 ","desired":"800","speed":9,"enhance":true,"scale":1.5,"lock":false}"#.utf8)
        defaults.set(legacy, forKey: "pointerPreferences")
        var migrated = AppPreferences.load(from: defaults)
        assert(migrated.tuning == Tuning(currentDPI: 1600, targetDPI: 800, speed: 9, enhanced: true, windowsScale: 1.5))
        assert(!migrated.lockEnabled && migrated.autoSuspendOnAppSwitch && !migrated.showDockIcon)
        assert(migrated.confinementMode == .decoupledZeroEscape && migrated.holdUnlockModifier == .rightOption)
        assert(migrated.maxWarpRateHz == 240 && migrated.warpIntervalNs == 4_166_667)
        assert(migrated.profiles == [.leagueOfLegends])
        assert(defaults.data(forKey: AppPreferences.key) != nil)
        defaults.set(Data(), forKey: "pointerPreferences")
        assert(AppPreferences.load(from: defaults) == migrated)
        defaults.removePersistentDomain(forName: suite)
        legacyDefaults.set(legacy, forKey: "pointerPreferences")
        assert(defaults.data(forKey: "pointerPreferences") == nil)
        assert(AppPreferences.load(from: defaults, legacyDomain: legacySuite) == migrated)
        assert(defaults.data(forKey: AppPreferences.key) != nil)

        migrated.profiles[0].customTuning = Tuning(currentDPI: 3200, targetDPI: 1200, speed: 8, enhanced: true)
        migrated.profiles[0].edgeInsets = .windowed
        migrated.holdUnlockModifier = .fn
        migrated.suspendedSensitivityMode = .keepGlobal
        migrated.confinementMode = .coupledThrottled
        let data = try JSONEncoder().encode(migrated)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: data)
        assert(decoded == migrated)
        migrated.save(to: defaults)
        assert(AppPreferences.load(from: defaults) == migrated)
    }
}
