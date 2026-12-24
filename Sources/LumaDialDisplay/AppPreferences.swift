import Foundation
import ServiceManagement
import LumaDialDDC

public enum BrightnessKeyTargetMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case cursorScreen = "跟随鼠标光标所在屏幕"
    case focusedWindow = "跟随活动窗口所在屏幕"
    case externalOnly = "始终控制外接显示器"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .cursorScreen:
            return L10n.tr("跟随鼠标光标所在屏幕", en: "Screen Under Mouse Cursor")
        case .focusedWindow:
            return L10n.tr("跟随活动窗口所在屏幕", en: "Screen with Active Window")
        case .externalOnly:
            return L10n.tr("始终控制外接显示器", en: "Always Control External Display")
        }
    }
}

/// Application-wide preferences persisted in `UserDefaults` and observed across the Menu Bar Panel and Settings Window.
@MainActor
@Observable
public final class AppPreferences {
    private enum Keys {
        static let language = "lumadial.prefs.language"
        static let showVolumeInMenuBar = "lumadial.prefs.showVolumeInMenuBar"
        static let showBuiltInInMenuBar = "lumadial.prefs.showBuiltInInMenuBar"
        static let showHelpCaptions = "lumadial.prefs.showHelpCaptions"
        static let enableBrightnessKeys = "lumadial.prefs.enableBrightnessKeys"
        static let brightnessKeyTargetMode = "lumadial.prefs.brightnessKeyTargetMode"
        static let enableVolumeKeysForExternalAudio = "lumadial.prefs.enableVolumeKeysForExternalAudio"
        static let showLiquidGlassHUD = "lumadial.prefs.showLiquidGlassHUD"
        static let useConservativeDDCTiming = "lumadial.prefs.useConservativeDDCTiming"
        static let enableBrightnessSync = "lumadial.prefs.enableBrightnessSync"
        static let enableAppearanceAutoScene = "lumadial.prefs.enableAppearanceAutoScene"
        static let lightAppearancePresetID = "lumadial.prefs.lightAppearancePresetID"
        static let darkAppearancePresetID = "lumadial.prefs.darkAppearancePresetID"
        static let enableScheduledAutoScene = "lumadial.prefs.enableScheduledAutoScene"
        static let daySceneHour = "lumadial.prefs.daySceneHour"
        static let nightSceneHour = "lumadial.prefs.nightSceneHour"
        static let dayScenePresetID = "lumadial.prefs.dayScenePresetID"
        static let nightScenePresetID = "lumadial.prefs.nightScenePresetID"
    }

    public static let defaultDayPresetID = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    public static let defaultNightPresetID = UUID(uuidString: "11111111-1111-1111-1111-111111111102")!

    private let defaults: UserDefaults

    public var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Keys.language)
            L10n.setLanguage(language)
        }
    }

    public var showVolumeInMenuBar: Bool {
        didSet { defaults.set(showVolumeInMenuBar, forKey: Keys.showVolumeInMenuBar) }
    }

    public var showBuiltInInMenuBar: Bool {
        didSet { defaults.set(showBuiltInInMenuBar, forKey: Keys.showBuiltInInMenuBar) }
    }

    public var showHelpCaptions: Bool {
        didSet { defaults.set(showHelpCaptions, forKey: Keys.showHelpCaptions) }
    }

    // Feature 1: Independent Keyboard & Audio Routing + Liquid Glass HUD
    public var enableBrightnessKeys: Bool {
        didSet { defaults.set(enableBrightnessKeys, forKey: Keys.enableBrightnessKeys) }
    }

    public var brightnessKeyTargetMode: BrightnessKeyTargetMode {
        didSet { defaults.set(brightnessKeyTargetMode.rawValue, forKey: Keys.brightnessKeyTargetMode) }
    }

    public var enableVolumeKeysForExternalAudio: Bool {
        didSet { defaults.set(enableVolumeKeysForExternalAudio, forKey: Keys.enableVolumeKeysForExternalAudio) }
    }

    public var showLiquidGlassHUD: Bool {
        didSet { defaults.set(showLiquidGlassHUD, forKey: Keys.showLiquidGlassHUD) }
    }

    /// Forces conservative I²C timing across all monitors (helpful for Samsung/EIZO or Thunderbolt docks/KVM chains).
    public var useConservativeDDCTiming: Bool {
        didSet { defaults.set(useConservativeDDCTiming, forKey: Keys.useConservativeDDCTiming) }
    }

    // Feature 2: Independent Dual-Display Brightness Sync (relative delta sync)
    public var enableBrightnessSync: Bool {
        didSet { defaults.set(enableBrightnessSync, forKey: Keys.enableBrightnessSync) }
    }

    // Feature 3A: Independent Appearance-Driven Auto Scene (UUID-bound so renaming presets never breaks rules)
    public var enableAppearanceAutoScene: Bool {
        didSet { defaults.set(enableAppearanceAutoScene, forKey: Keys.enableAppearanceAutoScene) }
    }

    public var lightAppearancePresetID: UUID {
        didSet { defaults.set(lightAppearancePresetID.uuidString, forKey: Keys.lightAppearancePresetID) }
    }

    public var darkAppearancePresetID: UUID {
        didSet { defaults.set(darkAppearancePresetID.uuidString, forKey: Keys.darkAppearancePresetID) }
    }

    // Feature 3B: Independent Time-Scheduled Auto Scene (UUID-bound)
    public var enableScheduledAutoScene: Bool {
        didSet { defaults.set(enableScheduledAutoScene, forKey: Keys.enableScheduledAutoScene) }
    }

    public var daySceneHour: Int {
        didSet { defaults.set(daySceneHour, forKey: Keys.daySceneHour) }
    }

    public var nightSceneHour: Int {
        didSet { defaults.set(nightSceneHour, forKey: Keys.nightSceneHour) }
    }

    public var dayScenePresetID: UUID {
        didSet { defaults.set(dayScenePresetID.uuidString, forKey: Keys.dayScenePresetID) }
    }

    public var nightScenePresetID: UUID {
        didSet { defaults.set(nightScenePresetID.uuidString, forKey: Keys.nightScenePresetID) }
    }

    public var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                launchAtLogin = (SMAppService.mainApp.status == .enabled)
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initialLang: AppLanguage
        if let rawLang = defaults.string(forKey: Keys.language),
           let parsedLang = AppLanguage(rawValue: rawLang) {
            initialLang = parsedLang
        } else {
            initialLang = .system
        }
        self.language = initialLang
        L10n.setLanguage(initialLang)

        self.showVolumeInMenuBar = defaults.object(forKey: Keys.showVolumeInMenuBar) as? Bool ?? true
        self.showBuiltInInMenuBar = defaults.object(forKey: Keys.showBuiltInInMenuBar) as? Bool ?? true
        self.showHelpCaptions = defaults.object(forKey: Keys.showHelpCaptions) as? Bool ?? true
        self.enableBrightnessKeys = defaults.object(forKey: Keys.enableBrightnessKeys) as? Bool ?? false
        if let rawMode = defaults.string(forKey: Keys.brightnessKeyTargetMode),
           let parsed = BrightnessKeyTargetMode(rawValue: rawMode) {
            self.brightnessKeyTargetMode = parsed
        } else {
            self.brightnessKeyTargetMode = .cursorScreen
        }
        self.enableVolumeKeysForExternalAudio = defaults.object(forKey: Keys.enableVolumeKeysForExternalAudio) as? Bool ?? false
        self.showLiquidGlassHUD = defaults.object(forKey: Keys.showLiquidGlassHUD) as? Bool ?? true
        self.useConservativeDDCTiming = defaults.object(forKey: Keys.useConservativeDDCTiming) as? Bool ?? false
        self.enableBrightnessSync = defaults.object(forKey: Keys.enableBrightnessSync) as? Bool ?? false

        self.enableAppearanceAutoScene = defaults.object(forKey: Keys.enableAppearanceAutoScene) as? Bool ?? false
        self.lightAppearancePresetID = Self.loadUUID(forKey: Keys.lightAppearancePresetID, in: defaults, fallback: Self.defaultDayPresetID)
        self.darkAppearancePresetID = Self.loadUUID(forKey: Keys.darkAppearancePresetID, in: defaults, fallback: Self.defaultNightPresetID)

        self.enableScheduledAutoScene = defaults.object(forKey: Keys.enableScheduledAutoScene) as? Bool ?? false
        self.daySceneHour = defaults.object(forKey: Keys.daySceneHour) as? Int ?? 8
        self.nightSceneHour = defaults.object(forKey: Keys.nightSceneHour) as? Int ?? 21
        self.dayScenePresetID = Self.loadUUID(forKey: Keys.dayScenePresetID, in: defaults, fallback: Self.defaultDayPresetID)
        self.nightScenePresetID = Self.loadUUID(forKey: Keys.nightScenePresetID, in: defaults, fallback: Self.defaultNightPresetID)

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    private static func loadUUID(forKey key: String, in defaults: UserDefaults, fallback: UUID) -> UUID {
        if let raw = defaults.string(forKey: key), let parsed = UUID(uuidString: raw) {
            return parsed
        }
        return fallback
    }
}
