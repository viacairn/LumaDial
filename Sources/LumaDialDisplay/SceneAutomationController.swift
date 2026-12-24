import Foundation
import AppKit

/// Independent Scene Automation controller supporting two separate optional rules (bound by stable preset UUID):
/// 1. Appearance-driven switching (macOS Light Mode / Dark Mode)
/// 2. Time-scheduled day/night switching (configurable day start hour & night start hour)
/// Automatically suspends its schedule timer when no external display is connected.
@MainActor
@Observable
public final class SceneAutomationController {
    private weak var displayManager: DisplayManager?
    private weak var presetStore: ScenePresetStore?
    private weak var preferences: AppPreferences?

    private var appearanceObserver: NSObjectProtocol?
    private var scheduleTimer: Timer?
    private var lastAppliedSchedulePeriod: SchedulePeriod?

    public enum SchedulePeriod: String, Sendable, Equatable {
        case day
        case night
    }

    public init() {}

    isolated deinit {
        stop()
    }

    public func configure(
        displayManager: DisplayManager,
        presetStore: ScenePresetStore,
        preferences: AppPreferences
    ) {
        self.displayManager = displayManager
        self.presetStore = presetStore
        self.preferences = preferences
        syncState(applyImmediately: false)
    }

    public func stop() {
        stopAppearanceObserver()
        stopScheduleTimer()
    }

    public func syncState(applyImmediately: Bool = false) {
        guard let preferences else { return }
        let hasExternal = !(displayManager?.displays.isEmpty ?? true)

        if preferences.enableAppearanceAutoScene {
            startAppearanceObserverIfNeeded()
            if applyImmediately && hasExternal {
                applyAppearanceScene()
            }
        } else {
            stopAppearanceObserver()
        }

        if preferences.enableScheduledAutoScene && hasExternal {
            startScheduleTimerIfNeeded()
            if applyImmediately {
                evaluateSchedule(forceApply: true)
            }
        } else {
            stopScheduleTimer()
        }
    }

    /// Invoked when newly attached external displays finish probing so active automation rules apply automatically.
    public func handleDisplaysConnected() {
        syncState(applyImmediately: false)
        guard let preferences else { return }
        if preferences.enableScheduledAutoScene {
            evaluateSchedule(forceApply: true)
        } else if preferences.enableAppearanceAutoScene {
            applyAppearanceScene()
        }
    }

    /// Ensures preferences referencing a deleted preset ID cleanly fall back to a valid existing preset.
    public func sanitizePresetReferences() {
        guard let preferences, let presetStore, let fallback = presetStore.presets.first?.id else { return }
        let validIDs = Set(presetStore.presets.map(\.id))
        if !validIDs.contains(preferences.lightAppearancePresetID) {
            preferences.lightAppearancePresetID = fallback
        }
        if !validIDs.contains(preferences.darkAppearancePresetID) {
            preferences.darkAppearancePresetID = fallback
        }
        if !validIDs.contains(preferences.dayScenePresetID) {
            preferences.dayScenePresetID = fallback
        }
        if !validIDs.contains(preferences.nightScenePresetID) {
            preferences.nightScenePresetID = fallback
        }
    }

    /// Pure deterministic helper for unit testing day/night window classification.
    public nonisolated static func currentPeriod(hour: Int, dayStartHour: Int, nightStartHour: Int) -> SchedulePeriod {
        let h = ((hour % 24) + 24) % 24
        let dayH = ((dayStartHour % 24) + 24) % 24
        let nightH = ((nightStartHour % 24) + 24) % 24

        if dayH < nightH {
            return (h >= dayH && h < nightH) ? .day : .night
        } else if dayH > nightH {
            return (h >= nightH && h < dayH) ? .night : .day
        } else {
            return .day
        }
    }

    public static func isSystemDarkMode() -> Bool {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame
    }

    // MARK: - Appearance Observer

    private func startAppearanceObserverIfNeeded() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyAppearanceScene()
            }
        }
    }

    private func stopAppearanceObserver() {
        if let observer = appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            appearanceObserver = nil
        }
    }

    public func applyAppearanceScene() {
        guard let preferences, preferences.enableAppearanceAutoScene else { return }
        let isDark = Self.isSystemDarkMode()
        let targetID = isDark ? preferences.darkAppearancePresetID : preferences.lightAppearancePresetID
        applyPreset(id: targetID)
    }

    // MARK: - Scheduled Day/Night Timer

    private func startScheduleTimerIfNeeded() {
        guard scheduleTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateSchedule(forceApply: false)
            }
        }
        t.tolerance = 5.0
        self.scheduleTimer = t
    }

    private func stopScheduleTimer() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        lastAppliedSchedulePeriod = nil
    }

    public func evaluateSchedule(forceApply: Bool, now: Date = Date()) {
        guard let preferences, preferences.enableScheduledAutoScene else { return }
        let hour = Calendar.current.component(.hour, from: now)
        let period = Self.currentPeriod(
            hour: hour,
            dayStartHour: preferences.daySceneHour,
            nightStartHour: preferences.nightSceneHour
        )
        if !forceApply && period == lastAppliedSchedulePeriod {
            return
        }
        lastAppliedSchedulePeriod = period
        let targetID = (period == .day) ? preferences.dayScenePresetID : preferences.nightScenePresetID
        applyPreset(id: targetID)
    }

    private func applyPreset(id: UUID) {
        guard let displayManager, let presetStore,
              !displayManager.displays.isEmpty,
              let preset = presetStore.presets.first(where: { $0.id == id }) ?? presetStore.presets.first else {
            return
        }
        for display in displayManager.displays {
            display.applyScene(preset)
        }
    }
}
