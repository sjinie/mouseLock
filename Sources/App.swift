import AppKit
import SwiftUI
import Carbon

final class Settings: ObservableObject {
    @Published var message = "대기 중"
    @Published var active = false
    struct Preferences: Codable {
        var actual = "800"
        var desired = "800"
        var speed = 6
        var enhance = false
        var scale = 1.0
        var lock = true
    }

    @Published var prefs: Preferences {
        didSet {
            if let data = try? JSONEncoder().encode(prefs) {
                UserDefaults.standard.set(data, forKey: "pointerPreferences")
            }
        }
    }

    init() {
        let data = UserDefaults.standard.data(forKey: "pointerPreferences")
        prefs = data.flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    var tuning: Tuning? {
        guard let current = Int(prefs.actual.trimmingCharacters(in: .whitespacesAndNewlines)), let target = Int(prefs.desired.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let result = Tuning(currentDPI: current, targetDPI: target, speed: prefs.speed, enhanced: prefs.enhance, windowsScale: prefs.scale)
        return result.valid ? result : nil
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let start: () -> Void
    let release: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("포인터 설정").font(.title2.bold())
            Form {
                TextField("현재 마우스 DPI", text: $settings.prefs.actual)
                TextField("Windows에서 쓰던 DPI", text: $settings.prefs.desired)
                Picker("Windows 포인터 속도", selection: $settings.prefs.speed) {
                    ForEach(1...11, id: \.self) { step in Text(step == 6 ? "6 / 11 (기본)" : "\(step) / 11").tag(step) }
                }
                Toggle("포인터 정확도 향상 (Windows 가속 근사)", isOn: $settings.prefs.enhance)
                if settings.prefs.enhance {
                    Picker("Windows 디스플레이 배율", selection: $settings.prefs.scale) {
                        ForEach([1.0, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 3, 4], id: \.self) { value in
                            Text("\(Int(value * 100))%").tag(value)
                        }
                    }
                }
                Toggle("게임 창 안에 커서 가두기", isOn: $settings.prefs.lock)
            }
            .disabled(settings.active)
            Text(settings.prefs.lock ? "게임을 맨 앞으로 가져와 커서를 창 안에 놓고 ⌃⌥L을 누르세요. 같은 키로 해제합니다." :
                 "⌃⌥L로 모든 앱에 감도 보정을 켜거나 끕니다. 커서는 디스플레이 사이를 이동할 수 있습니다.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(settings.message).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("손쉬운 사용 권한 설정") {
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                    if !AXIsProcessTrustedWithOptions(options as CFDictionary),
                       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                if settings.active { Button("보정 해제", action: release) }
                else { Button("3초 후 활성화", action: start) }
            }
        }
        .padding(24).frame(width: 440)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let engine = Pointer()
    private let settings = Settings()
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var item: NSStatusItem!
    private var window: NSWindow!
    private let hotKeyID = EventHotKeyID(signature: 0x4D4C434B, id: 1)

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine.onStop = { [weak self] reason in self?.setStatus(reason) }
        let view = SettingsView(settings: settings, start: { [weak self] in self?.startAfterDelay() }) { [weak self] in self?.stopCorrection() }
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.title = "MouseLock"
        window.isReleasedWhenClosed = false
        window.center()

        let menuBar = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "MouseLock 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        for (title, action) in [("설정 열기", #selector(show)), ("3초 후 활성화", #selector(startAfterDelay)), ("보정 해제", #selector(stopCorrection)), ("종료", #selector(quit))] {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
        }
        item.menu = menu
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            guard let data else { return OSStatus(eventNotHandledErr) }
            Unmanaged<AppDelegate>.fromOpaque(data).takeUnretainedValue().toggle()
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let registered = result == noErr && RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey),
            hotKeyID, GetApplicationEventTarget(), 0, &hotKey) == noErr
        let ready = AXIsProcessTrusted() ? "권한 확인됨 · Control + Option + L" : "현재 실행본의 손쉬운 사용 권한이 확인되지 않았습니다."
        setStatus(registered ? ready : "단축키를 등록하지 못했습니다. 다른 앱의 ⌃⌥L 설정을 변경하고 다시 여세요.")

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(focusChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(stopCorrection), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(stopCorrection),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        show()
    }

    private func setStatus(_ message: String) {
        settings.message = message
        settings.active = engine.active
        item.button?.image = NSImage(systemSymbolName: engine.active ? "lock.fill" : "computermouse", accessibilityDescription: "MouseLock · " + message)
        item.button?.toolTip = message
    }

    fileprivate func toggle() {
        if engine.active { stopCorrection(); return }
        guard let tuning = settings.tuning else {
            setStatus("DPI를 1~57,343 사이의 정수로 입력하세요.")
            NSSound.beep()
            return
        }
        if let error = engine.start(tuning: tuning, lock: settings.prefs.lock) {
            setStatus(error)
            NSSound.beep()
        } else {
            let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "게임"
            setStatus(settings.prefs.lock ? "\(name) 창에 커서를 고정했습니다." : "전체 화면에서 감도를 보정하고 있습니다.")
        }
    }

    @objc private func focusChanged(_ notification: Notification) {
        if let pid = engine.lockedPID,
           let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier != pid { engine.stop("앱 전환으로 잠금을 해제했습니다.") }
    }

    @objc private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private var pendingStart: Timer?

    @objc private func startAfterDelay() {
        guard !engine.active else { return }
        pendingStart?.invalidate()
        if NSApp.isActive { NSApp.hide(nil) }
        setStatus("3초 안에 게임 창에 커서를 놓으세요.")
        pendingStart = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self, !self.engine.active else { return }
            self.toggle()
        }
    }

    @objc private func stopCorrection() { pendingStart?.invalidate(); engine.stop("해제됨 · Control + Option + L") }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        stopCorrection()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

@main
enum MouseLockApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
