import AppKit
import SwiftUI
import Carbon
import UniformTypeIdentifiers

final class Settings: ObservableObject {
    @Published var prefs = AppPreferences.load() {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save()
            onPreferencesChanged()
        }
    }
    @Published var state: SessionState = .idle
    @Published var engineMode: EngineMode = .inactive
    @Published var notice = ""
    @Published var trusted = AXIsProcessTrusted()
    @Published var diagnostics = PointerDiagnostics()
    @Published var loginRegistered = false
    @Published var loginStatus = ""
    @Published var profileSelection: UUID?
    let login = LoginItemManager()
    let signingStatus = SigningInfo.currentDescription()
    var onPreferencesChanged: () -> Void = {}

    var status: String {
        switch state {
        case .idle: return "대기 중"
        case .armed(let count): return "자동 잠금 대기 · 프로필 \(count)개"
        case .sensitivityOnly: return engineMode == .passthrough ? "감도 보정 · 일시 정지" : "전체 앱 감도 보정"
        case .locked(let target): return "\(target.appName) · 잠금"
        case .tempUnlocked(let target): return "\(target.appName) · 임시 해제"
        case .suspended(let target, let reason):
            let detail: String
            switch reason {
            case .switchedApp(let name): detail = "\(name) 사용 중"
            case .systemOverlay: detail = "시스템 화면 표시 중"
            case .spaceChanged: detail = "다른 Space"
            case .windowMinimized: detail = "창을 확인할 수 없음"
            case .windowHidden: detail = "창 숨김"
            case .systemSleep: detail = "시스템 잠자기"
            case .screenChanged: detail = "디스플레이 변경"
            case .tapRecoveryCircuitBreaker: detail = "입력 탭 복구 필요"
            case .manualPause: detail = "일시 정지"
            }
            return "\(target.appName) · \(detail)"
        }
    }

    var statusIcon: String {
        switch state {
        case .idle: return "computermouse"
        case .armed: return "scope"
        case .sensitivityOnly: return engineMode == .passthrough ? "pause.circle.fill" : "cursorarrow.motionlines"
        case .locked: return "lock.fill"
        case .suspended: return "pause.circle.fill"
        case .tempUnlocked: return "lock.open.fill"
        }
    }

    func refreshLogin() {
        if loginRegistered != login.isRegistered { loginRegistered = login.isRegistered }
        if loginStatus != login.statusDescription { loginStatus = login.statusDescription }
    }

    func setLogin(_ enabled: Bool) {
        do { try login.setEnabled(enabled); notice = "" }
        catch { notice = "로그인 항목을 변경할 수 없습니다. \(error.localizedDescription)" }
        refreshLogin()
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        if !AXIsProcessTrustedWithOptions(options as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let delayedLock: () -> Void
    let unlock: () -> Void

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !$0.isTerminated && $0.bundleURL?.pathExtension == "app"
                && $0.activationPolicy != .prohibited
        }.sorted {
            ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: settings.statusIcon).font(.title2).foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("MouseLock").font(.headline)
                    Text(settings.status).foregroundStyle(.secondary)
                }
                Spacer()
                Text(settings.diagnostics.measuredPollingHz > 0
                     ? "\(Int(settings.diagnostics.measuredPollingHz.rounded())) Hz" : "— Hz")
                    .font(.system(.callout, design: .monospaced))
                    .accessibilityLabel("마우스 폴링 레이트")
                if settings.state.isActive {
                    Button("완전히 해제", action: unlock)
                } else {
                    Button("3초 후 활성화", action: delayedLock)
                }
            }
            .padding(16)
            if !settings.trusted {
                HStack(spacing: 10) {
                    Label("마우스 입력을 제어하려면 손쉬운 사용 권한이 필요합니다.",
                          systemImage: "exclamationmark.triangle.fill")
                    Spacer()
                    Button("권한 설정 열기", action: settings.requestAccessibility)
                }
                .padding(12)
                .background(.orange.opacity(0.12))
            }
            Divider()
            TabView {
                sensitivity.tabItem { Label("감도 & 가속", systemImage: "speedometer") }
                confinement.tabItem { Label("커서 가두기", systemImage: "lock") }
                profiles.tabItem { Label("게임 프로필", systemImage: "gamecontroller") }
                general.tabItem { Label("일반 & 진단", systemImage: "gearshape") }
            }
            .padding(12)
            if !settings.notice.isEmpty {
                Divider()
                Text(settings.notice).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 465, idealHeight: 540)
    }

    private var sensitivity: some View {
        Form {
            Section("전역 감도") {
                TextField("현재 마우스 DPI", text: $settings.prefs.actual)
                TextField("Windows에서 쓰던 DPI", text: $settings.prefs.desired)
                Picker("Windows 포인터 속도", selection: $settings.prefs.speed) { speedSteps }
                Toggle("포인터 정확도 향상", isOn: $settings.prefs.enhance)
                if settings.prefs.enhance {
                    Picker("Windows 디스플레이 배율", selection: $settings.prefs.windowsScale) { windowsScales }
                }
                if settings.prefs.tuning == nil {
                    Text("DPI를 1~57,343 사이의 정수로 입력하세요.").foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var confinement: some View {
        Form {
            Section("수동 잠금 · ⌃⌥L") {
                Toggle("게임 창 안에 커서 가두기", isOn: $settings.prefs.lockEnabled)
                Text("끄면 단축키로 전체 앱 감도 보정을 전환합니다.").foregroundStyle(.secondary)
                InsetPicker(insets: $settings.prefs.defaultEdgeInsets)
            }
            Section("잠금 동작") {
                Toggle("다른 앱으로 전환할 때 자동 일시 정지", isOn: $settings.prefs.autoSuspendOnAppSwitch)
                Picker("일시 정지 중 감도", selection: $settings.prefs.suspendedSensitivityMode) {
                    Text("다른 앱에서 보정 끄기").tag(SuspendedSensitivityMode.pauseInOtherApps)
                    Text("다른 앱에도 전역 보정 적용").tag(SuspendedSensitivityMode.keepGlobal)
                }
                Picker("누르고 있는 동안 잠금 해제", selection: $settings.prefs.holdUnlockModifier) {
                    Text("사용 안 함").tag(HoldUnlockModifier.none)
                    Text("오른쪽 Option").tag(HoldUnlockModifier.rightOption)
                    Text("Fn").tag(HoldUnlockModifier.fn)
                    Text("Control + Option").tag(HoldUnlockModifier.controlOption)
                }
                Picker("커서 제어 방식", selection: $settings.prefs.confinementMode) {
                    Text("커서 분리 (권장)").tag(ConfinementMode.decoupledZeroEscape)
                    Text("커서 연결 (호환 모드)").tag(ConfinementMode.coupledThrottled)
                }
                Picker("커서 위치 갱신 한도", selection: $settings.prefs.maxWarpRateHz) {
                    ForEach(AppPreferences.warpRates, id: \.self) { Text("\($0) Hz").tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var profiles: some View {
        VStack(spacing: 8) {
            Toggle("게임 프로필 자동 잠금", isOn: $settings.prefs.autoLockProfilesEnabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    List(selection: $settings.profileSelection) {
                        ForEach(settings.prefs.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    HStack {
                        Menu {
                            let apps = runningApps
                            if apps.isEmpty { Text("추가할 실행 중인 앱 없음") }
                            ForEach(apps, id: \.processIdentifier) { app in
                                Button(app.localizedName ?? app.executableURL?.lastPathComponent ?? "앱") {
                                    let info = WindowWatcher.describe(app)
                                    addProfile(name: info.name, bundleID: info.bundleIdentifier,
                                               processName: info.processName)
                                }
                            }
                        } label: { Label("실행 중인 앱 추가", systemImage: "plus") }
                        Button(role: .destructive) {
                            settings.prefs.profiles.removeAll { $0.id == settings.profileSelection }
                            settings.profileSelection = settings.prefs.profiles.first?.id
                        } label: { Image(systemName: "minus") }
                        .disabled(settings.profileSelection == nil)
                        .accessibilityLabel("선택한 프로필 삭제")
                    }
                    Button("앱 파일(.app) 선택", action: chooseApplication)
                }
                .frame(width: 190)
                if let selection = settings.profileSelection,
                   let binding = $settings.prefs.profiles.first(where: { $0.wrappedValue.id == selection }) {
                    ProfileEditor(profile: binding, globalTuning: settings.prefs.tuning ?? Tuning())
                        .id(selection)
                } else {
                    Text("게임 프로필을 선택하세요.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(10)
        .onAppear {
            if settings.profileSelection == nil { settings.profileSelection = settings.prefs.profiles.first?.id }
        }
    }

    private var general: some View {
        Form {
            Section("앱 동작") {
                Toggle("Dock 아이콘 표시", isOn: $settings.prefs.showDockIcon)
                Toggle("로그인 시 실행", isOn: Binding(get: { settings.loginRegistered }, set: settings.setLogin))
                LabeledContent("로그인 항목", value: settings.loginStatus)
                Button("로그인 항목 설정 열기", action: settings.login.openLoginItemsSettings)
            }
            Section("진단") {
                LabeledContent("손쉬운 사용 권한", value: settings.trusted ? "허용됨" : "허용 필요")
                LabeledContent("코드 서명", value: settings.signingStatus)
                LabeledContent("마우스 폴링", value: rate(settings.diagnostics.measuredPollingHz))
                LabeledContent("커서 위치 갱신", value: rate(settings.diagnostics.warpRateHz))
                LabeledContent("탭 타임아웃 복구", value: String(settings.diagnostics.timeoutRecoveryCount))
                LabeledContent("경계에서 제한된 입력", value: String(settings.diagnostics.clampedEventCount))
                LabeledContent("커서 분리", value: settings.diagnostics.cursorDisassociated ? "분리됨" : "연결됨")
            }
        }
        .formStyle(.grouped)
    }

    private func rate(_ value: Double) -> String {
        value > 0 ? "\(Int(value.rounded())) Hz" : "—"
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url) else { return }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        addProfile(name: name, bundleID: bundle.bundleIdentifier, processName: bundle.executableURL?.lastPathComponent)
    }

    private func addProfile(name: String, bundleID: String?, processName: String?) {
        if let existing = settings.prefs.profiles.first(where: {
            $0.matches(bundleIdentifier: bundleID, processName: processName)
        }) {
            settings.profileSelection = existing.id
            return
        }
        guard bundleID != nil || processName != nil else { return }
        let profile = GameProfile(name: name, bundleIdentifier: bundleID ?? "", processNameHint: processName)
        settings.prefs.profiles.append(profile)
        settings.profileSelection = profile.id
    }
}

private var speedSteps: some View {
    ForEach(1...11, id: \.self) { step in Text("\(step) / 11").tag(step) }
}

private var windowsScales: some View {
    ForEach([1.0, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 3, 4], id: \.self) { scale in
        Text("\(Int(scale * 100))%").tag(scale)
    }
}

private struct InsetPicker: View {
    @Binding var insets: EdgeInsets

    var body: some View {
        Picker("창 가장자리 여백", selection: Binding(get: { preset }, set: select)) {
            Text("없음").tag(0)
            Text("테두리 없음 (1 pt)").tag(1)
            Text("작게 (2 pt)").tag(2)
            Text("제목 막대 포함 (위 28 pt)").tag(3)
            if preset == 4 { Text("사용자 지정").tag(4) }
        }
        DisclosureGroup("사용자 지정 여백") {
            TextField("위 (pt)", value: $insets.top, format: .number)
            TextField("왼쪽 (pt)", value: $insets.left, format: .number)
            TextField("아래 (pt)", value: $insets.bottom, format: .number)
            TextField("오른쪽 (pt)", value: $insets.right, format: .number)
        }
    }

    private var preset: Int {
        switch insets {
        case .zero: return 0
        case .borderless: return 1
        case .tight: return 2
        case .windowed: return 3
        default: return 4
        }
    }

    private func select(_ value: Int) {
        switch value {
        case 0: insets = .zero
        case 1: insets = .borderless
        case 2: insets = .tight
        case 3: insets = .windowed
        default: break
        }
    }
}

private struct ProfileEditor: View {
    @Binding var profile: GameProfile
    let globalTuning: Tuning

    var body: some View {
        Form {
            Section("게임 창") {
                TextField("이름", text: $profile.name)
                LabeledContent("번들 식별자", value: profile.bundleIdentifier.isEmpty ? "—" : profile.bundleIdentifier)
                LabeledContent("프로세스", value: profile.processNameHint ?? "—")
                Toggle("프로필 사용", isOn: $profile.enabled)
                Toggle("앞으로 가져오면 자동 잠금", isOn: $profile.autoLock)
                TextField("최소 너비 (pt)", value: $profile.minWidth, format: .number)
                TextField("최소 높이 (pt)", value: $profile.minHeight, format: .number)
                InsetPicker(insets: $profile.edgeInsets)
            }
            Section("프로필 감도") {
                Toggle("사용자 지정 감도", isOn: Binding(
                    get: { profile.customTuning != nil },
                    set: { profile.customTuning = $0 ? globalTuning : nil }
                ))
                if let tuning = Binding($profile.customTuning) {
                    TextField("현재 마우스 DPI", value: tuning.currentDPI, format: .number)
                    TextField("Windows에서 쓰던 DPI", value: tuning.targetDPI, format: .number)
                    Picker("Windows 포인터 속도", selection: tuning.speed) { speedSteps }
                    Toggle("포인터 정확도 향상", isOn: tuning.enhanced)
                    if tuning.wrappedValue.enhanced {
                        Picker("Windows 디스플레이 배율", selection: tuning.windowsScale) { windowsScales }
                    }
                    if !tuning.wrappedValue.valid { Text("DPI 범위는 1~57,343입니다.").foregroundStyle(.red) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let engine = Pointer()
    private let watcher = WindowWatcher()
    private let settings = Settings()
    private lazy var session = SessionController(preferences: settings.prefs)
    private var displays: [Display] = []
    private var lastScan: WindowScan?
    private var lastSnapshot = EngineSnapshot.inactive
    private var geometryRefresh: DispatchWorkItem?
    private var geometryChanging = false
    private var deactivatedPID: pid_t?
    private var destroyedWindowID: CGWindowID?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pendingStart: Timer?
    private var statusTimer: Timer?
    private var item: NSStatusItem!
    private var window: NSWindow!
    private var statusLine: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var delayItem: NSMenuItem!
    private var unlockItem: NSMenuItem!
    private let hotKeyID = EventHotKeyID(signature: 0x4D4C434B, id: 1)

    func applicationDidFinishLaunching(_ notification: Notification) {
        displays = Display.current()
        makeWindow()
        makeMenus()
        updateActivationPolicy()
        if !registerHotKey() { settings.notice = "전역 단축키 ⌃⌥L을 등록하지 못했습니다." }
        settings.onPreferencesChanged = { [weak self] in self?.preferencesChanged() }
        watcher.onEvent = { [weak self] in self?.handle($0) }
        engine.onCircuitBreaker = { [weak self] in self?.recoverInput() }
        engine.onHoldUnlockChanged = { [weak self] pressed in
            guard let self else { return }
            self.session.holdUnlockChanged(pressed)
            if pressed { self.publish() }
            else { self.refresh() }
        }
        watcher.start()
        refresh()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateDiagnostics() }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        Self.presentOnboardingIfNeeded(trusted: settings.trusted, show: show)
    }

    static func presentOnboardingIfNeeded(trusted: Bool, show: () -> Void) {
        if !trusted { show() }
    }

    private func makeWindow() {
        let view = SettingsView(settings: settings,
            delayedLock: { [weak self] in self?.startAfterDelay() },
            unlock: { [weak self] in self?.unlock() })
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = "MouseLock 설정"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    private func makeMenus() {
        let menuBar = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "설정 열기", action: #selector(show), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "MouseLock 종료", action: #selector(quit), keyEquivalent: "q").target = self
        menuBar.addItem(withTitle: "MouseLock", action: nil, keyEquivalent: "").submenu = appMenu
        let editMenu = NSMenu(title: "편집")
        for (title, action, key) in [("잘라내기", "cut:", "x"), ("복사", "copy:", "c"),
                                     ("붙여넣기", "paste:", "v"), ("모두 선택", "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        menuBar.addItem(withTitle: "편집", action: nil, keyEquivalent: "").submenu = editMenu
        NSApp.mainMenu = menuBar

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine = menu.addItem(withTitle: "MouseLock", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(.separator())
        func entry(_ title: String, _ action: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            return entry
        }
        toggleItem = entry("잠금 전환 (⌃⌥L)", #selector(toggle))
        delayItem = entry("3초 후 활성화", #selector(startAfterDelay))
        pauseItem = entry("일시 정지", #selector(pauseOrResume))
        unlockItem = entry("완전히 해제", #selector(unlock))
        menu.addItem(.separator())
        _ = entry("설정 열기", #selector(show))
        _ = entry("MouseLock 종료", #selector(quit))
        item.menu = menu
    }

    private func registerHotKey() -> Bool {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().toggle()
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return result == noErr && RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey),
            hotKeyID, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    private func preferencesChanged() {
        session.updatePreferences(settings.prefs)
        updateActivationPolicy()
        refresh()
    }

    private func handle(_ event: WindowWatcher.Event) {
        switch event {
        case .activated:
            deactivatedPID = nil
            refresh()
            if case .armed = session.state { watcher.retryOnce() }
        case .changed:
            refresh()
        case .scan(let scan):
            refresh(scan)
        case .deactivated(let pid):
            guard session.state.target?.pid == pid else { return }
            deactivatedPID = pid
            session.suspend(.switchedApp("다른 앱"))
            publish()
        case .hidden(let pid):
            guard session.state.target?.pid == pid else { return }
            session.suspend(.windowHidden)
            publish()
        case .terminated(let pid):
            session.targetProcessTerminated(pid)
            if deactivatedPID == pid { deactivatedPID = nil }
            refresh()
        case .spaceChanged:
            interruptGeometry(.spaceChanged)
        case .screenChanged:
            interruptGeometry(.screenChanged)
        case .windowMinimized:
            if session.state.target != nil { interruptGeometry(.windowMinimized) }
        case .windowDestroyed:
            destroyedWindowID = session.state.target?.windowID
            refresh()
            watcher.retryOnce()
        case .sleep:
            session.suspend(.systemSleep)
            publish()
        case .wake:
            session.allowResume()
            interruptGeometry(.screenChanged)
        }
    }

    private func interruptGeometry(_ reason: SuspendReason) {
        geometryChanging = true
        session.suspend(reason)
        publish()
        geometryRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.displays = Display.current()
            self.geometryChanging = false
            self.refresh()
        }
        geometryRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(125), execute: work)
    }

    private var frontmostApplication: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return app
    }

    private func refresh(_ backgroundScan: WindowScan? = nil) {
        let running = NSWorkspace.shared.frontmostApplication
        let app = running.map(WindowWatcher.describe)
        let profileApp = app.flatMap { app in
            settings.prefs.autoLockProfiles.first {
                $0.matches(bundleIdentifier: app.bundleIdentifier, processName: app.processName)
            }.map { _ in app }
        }
        guard !geometryChanging else { return }
        if settings.trusted && (session.state.target != nil || profileApp != nil) {
            let scan = backgroundScan ?? WindowScan(targetID: session.state.target?.windowID)
            guard scan.startedAt >= (lastScan?.startedAt ?? 0) else { return }
            lastScan = scan
            let previous = session.state.target
            let candidates = scan.candidates(including: previous)
            if let previous, destroyedWindowID == previous.windowID, scan.window(for: previous) == nil {
                destroyedWindowID = nil
                let activeApp = app?.pid == deactivatedPID ? nil : app
                session.targetWindowDestroyed(app: activeApp, windows: candidates, overlay: scan.overlayActive)
            } else if app?.pid != deactivatedPID || deactivatedPID == nil {
                let hidden = previous.flatMap { NSRunningApplication(processIdentifier: $0.pid) }?.isHidden ?? false
                session.frontmostAppChanged(app, windows: candidates, overlay: scan.overlayActive, targetHidden: hidden)
            }
            if destroyedWindowID != session.state.target?.windowID { destroyedWindowID = nil }
            publish()
            if backgroundScan == nil || session.state.target?.windowID != previous?.windowID {
                updateAX(profileApp: profileApp)
            }
        } else {
            session.frontmostAppChanged(app, windows: [])
            publish()
            updateAX(profileApp: nil)
        }
    }

    private func updateAX(profileApp: FrontmostApplication?) {
        let target = session.state.target
        watcher.observeWindows(pid: target?.pid ?? profileApp?.pid,
            expectedBounds: target.flatMap { lastScan?.window(for: $0)?.bounds })
    }

    private func publish() {
        let target = session.state.target
        let watched = target.flatMap { lastScan?.window(for: $0) }
        let windowRegions: [Display]
        if let target, let watched {
            windowRegions = Display.confinedRegions(for: watched.bounds, insets: target.edgeInsets, on: displays)
        } else {
            windowRegions = []
        }
        if case .locked = session.state, windowRegions.isEmpty { session.suspend(.screenChanged) }
        var mode = settings.trusted ? session.effectiveEngineMode : .inactive
        if geometryChanging, mode != .inactive { mode = .passthrough }
        let regions = mode == .confined ? windowRegions : displays
        if regions.isEmpty && mode != .inactive { mode = .passthrough }
        let bounds = watched?.bounds ?? .zero
        let tuning = session.effectiveTuning
        let prefs = settings.prefs
        let changed = lastSnapshot.activeMode != mode || lastSnapshot.targetID != target?.windowID
            || lastSnapshot.targetBounds != bounds || lastSnapshot.regions != regions
            || lastSnapshot.tuning != tuning || lastSnapshot.confinementMode != prefs.confinementMode
        let snapshot = EngineSnapshot(activeMode: mode, regions: regions, targetID: target?.windowID,
            targetBounds: bounds, overlappingRects: watched.map { lastScan?.overlappingRects(above: $0) ?? [] } ?? [],
            tuning: tuning, confinementMode: prefs.confinementMode, warpIntervalNs: prefs.warpIntervalNs,
            holdUnlockModifier: prefs.holdUnlockModifier,
            generation: lastSnapshot.generation &+ (changed ? 1 : 0))
        lastSnapshot = snapshot
        if !engine.update(snapshot) {
            recoverInput()
            return
        }
        switch session.state {
        case .locked, .suspended, .tempUnlocked: watcher.setPeriodic(for: target?.windowID)
        default: watcher.setPeriodic(for: nil)
        }
        let statusChanged = settings.state != session.state || settings.engineMode != mode || item.button?.image == nil
        if settings.state != session.state { settings.state = session.state }
        if settings.engineMode != mode { settings.engineMode = mode }
        if statusChanged { updateStatusItem() }
        updateMenu()
    }

    private func recoverInput() {
        engine.stop()
        session.suspend(.tapRecoveryCircuitBreaker)
        settings.notice = "입력 제어가 중단되었습니다. 권한을 확인한 뒤 메뉴에서 다시 시작하세요."
        publish()
    }

    private func updateDiagnostics() {
        let trusted = AXIsProcessTrusted()
        if settings.trusted != trusted {
            settings.trusted = trusted
            if !trusted { engine.stop() }
            refresh()
        }
        settings.diagnostics = engine.diagnostics
        if window.isVisible { settings.refreshLogin() }
        updateMenu()
    }

    private func updateStatusItem() {
        item.button?.image = NSImage(systemSymbolName: settings.statusIcon, accessibilityDescription: "MouseLock · " + settings.status)
        item.button?.image?.isTemplate = true
        item.button?.toolTip = settings.status
    }

    private func updateMenu() {
        let hz = settings.diagnostics.measuredPollingHz
        statusLine.title = settings.status + (hz > 0 ? " · \(Int(hz.rounded())) Hz" : "")
        toggleItem.title = session.state.isActive ? "잠금 및 보정 해제 (⌃⌥L)" : "활성화 (⌃⌥L)"
        pauseItem.title = session.needsManualResume ? "다시 시작" : "일시 정지"
        pauseItem.isEnabled = session.state.isActive
        delayItem.isEnabled = !session.state.isActive
        unlockItem.isEnabled = session.state.isActive || pendingStart != nil
    }

    func menuWillOpen(_ menu: NSMenu) { updateDiagnostics() }

    @objc fileprivate func toggle() {
        cancelDelayedLock()
        if session.state.isActive { unlock(); return }
        guard settings.trusted else {
            settings.notice = "손쉬운 사용 권한을 먼저 허용하세요."
            show()
            return
        }
        let app = frontmostApplication.map(WindowWatcher.describe)
        let scan = settings.prefs.lockEnabled ? WindowScan() : nil
        if let scan { lastScan = scan }
        var candidate: SessionWindow?
        if let scan, let app, !scan.overlayActive, !geometryChanging, let cursor = CGEvent(source: nil)?.location {
            candidate = scan.manualCandidate(pid: app.pid, cursor: cursor)
        }
        session.manualToggle(app: app, window: candidate)
        if !session.state.isActive {
            settings.notice = settings.prefs.tuning == nil ? "DPI 설정을 확인하세요."
                : "게임을 앞으로 가져온 뒤 커서를 게임 창에 놓고 ⌃⌥L을 누르세요."
            NSSound.beep()
        } else {
            settings.notice = ""
        }
        publish()
        updateAX(profileApp: nil)
    }

    @objc private func startAfterDelay() {
        guard !session.state.isActive else { return }
        cancelDelayedLock()
        if window.isVisible { window.close() }
        settings.notice = "3초 안에 게임 창에 커서를 놓으세요."
        pendingStart = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.pendingStart = nil
            if !self.session.state.isActive { self.toggle() }
            else { self.settings.notice = ""; self.updateMenu() }
        }
        updateMenu()
    }

    private func cancelDelayedLock() {
        pendingStart?.invalidate()
        pendingStart = nil
    }

    @objc private func pauseOrResume() {
        if session.needsManualResume {
            session.resumeManually()
            settings.notice = ""
            refresh()
        } else {
            session.suspend(.manualPause)
            publish()
        }
    }

    @objc private func unlock() {
        cancelDelayedLock()
        session.unlock()
        settings.notice = ""
        refresh()
    }

    @objc private func show() {
        updateActivationPolicy(windowOpening: true)
        settings.refreshLogin()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func updateActivationPolicy(windowOpening: Bool = false, windowClosing: Bool = false) {
        let needsDock = settings.prefs.showDockIcon || windowOpening || (!windowClosing && window.isVisible)
        let policy: NSApplication.ActivationPolicy = needsDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    func windowWillClose(_ notification: Notification) { updateActivationPolicy(windowClosing: true) }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelDelayedLock()
        statusTimer?.invalidate()
        geometryRefresh?.cancel()
        watcher.stop()
        engine.stop()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

#if !MOUSELOCK_INTEGRATION_CHECKS
@main
enum MouseLockApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
