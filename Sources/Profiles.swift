import Foundation

enum ConfinementMode: String, Codable, CaseIterable {
    case decoupledZeroEscape, coupledThrottled
}

enum HoldUnlockModifier: String, Codable, CaseIterable {
    case none, rightOption, fn, controlOption
}

enum SuspendedSensitivityMode: String, Codable {
    case pauseInOtherApps, keepGlobal
}

struct GameProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var bundleIdentifier: String
    var processNameHint: String?
    var enabled = true
    var autoLock = true
    var edgeInsets: EdgeInsets = .tight
    var minWidth = 640.0
    var minHeight = 480.0
    var customTuning: Tuning?

    static let leagueOfLegends = Self(
        id: UUID(uuid: (0x2e, 0x91, 0x83, 0xae, 0x0f, 0xd3, 0x44, 0xf1, 0x89, 0x33, 0xdb, 0x85, 0x72, 0x02, 0x8d, 0xc4)),
        name: "League of Legends", bundleIdentifier: "com.riotgames.LeagueofLegends.GameClient",
        processNameHint: "LeagueofLegends"
    )

    func matches(bundleIdentifier: String?, processName: String?) -> Bool {
        if !self.bundleIdentifier.isEmpty, let bundleIdentifier, !bundleIdentifier.isEmpty {
            return self.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }
        guard let processNameHint, !processNameHint.isEmpty, let processName else { return false }
        return processNameHint.caseInsensitiveCompare(processName) == .orderedSame
    }
}

struct AppPreferences: Codable, Equatable {
    var actual = "800"
    var desired = "800"
    var speed = 6
    var enhance = false
    var windowsScale = 1.0
    var lockEnabled = true
    var autoSuspendOnAppSwitch = true
    var suspendedSensitivityMode: SuspendedSensitivityMode = .pauseInOtherApps
    var holdUnlockModifier: HoldUnlockModifier = .rightOption
    var confinementMode: ConfinementMode = .decoupledZeroEscape
    var maxWarpRateHz = 240
    var defaultEdgeInsets: EdgeInsets = .tight
    var autoLockProfilesEnabled = true
    var showDockIcon = false
    var profiles = [GameProfile.leagueOfLegends]

    static let key = "mouselock.preferences.v2"
    static let warpRates = [120, 240, 360]

    var tuning: Tuning? {
        guard let current = Int(actual.trimmingCharacters(in: .whitespacesAndNewlines)),
              let target = Int(desired.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let result = Tuning(currentDPI: current, targetDPI: target, speed: speed, enhanced: enhance,
                            windowsScale: windowsScale)
        return result.valid ? result : nil
    }

    var autoLockProfiles: [GameProfile] {
        autoLockProfilesEnabled ? profiles.filter { $0.enabled && $0.autoLock } : []
    }

    var warpIntervalNs: UInt64 {
        let hz = Self.warpRates.contains(maxWarpRateHz) ? maxWarpRateHz : 240
        return (1_000_000_000 + UInt64(hz) - 1) / UInt64(hz)
    }

    private struct Legacy: Decodable {
        let actual: String
        let desired: String
        let speed: Int
        let enhance: Bool
        let scale: Double
        let lock: Bool
    }

    static func load(from defaults: UserDefaults = .standard, legacyDomain: String = "local.mouselock.pointer") -> Self {
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: key) {
            return (try? decoder.decode(Self.self, from: data)) ?? Self()
        }
        var result = Self()
        let legacyKey = "pointerPreferences"
        let data = defaults.data(forKey: legacyKey)
            ?? (defaults.persistentDomain(forName: legacyDomain)?[legacyKey] as? Data)
        if let data,
           let legacy = try? decoder.decode(Legacy.self, from: data) {
            result.actual = legacy.actual
            result.desired = legacy.desired
            result.speed = legacy.speed
            result.enhance = legacy.enhance
            result.windowsScale = legacy.scale
            result.lockEnabled = legacy.lock
            result.save(to: defaults)
        }
        return result
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
