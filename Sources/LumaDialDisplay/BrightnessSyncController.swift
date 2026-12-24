import Foundation
import CoreGraphics

/// Independent Dual-Display Brightness Sync service:
/// Watches MacBook built-in brightness (including ambient auto-brightness & F1/F2) and applies
/// relative brightness deltas to connected external displays so each screen's preferred offset is preserved.
/// Automatically suspends polling whenever no external display is connected (zero idle wakeups on battery).
@MainActor
@Observable
public final class BrightnessSyncController {
    public private(set) var isSyncing: Bool = false

    private weak var displayManager: DisplayManager?
    private weak var preferences: AppPreferences?
    private var timer: Timer?
    private var lastObservedBuiltInBrightness: Int?

    public init() {}

    isolated deinit {
        stop()
    }

    public func configure(displayManager: DisplayManager, preferences: AppPreferences) {
        self.displayManager = displayManager
        self.preferences = preferences
        syncState()
    }

    public func syncState() {
        let enabled = preferences?.enableBrightnessSync ?? false
        let hasExternal = !(displayManager?.displays.isEmpty ?? true)
        let hasBuiltIn = displayManager?.builtInDisplay.isAvailable ?? false

        if !enabled || !hasExternal || !hasBuiltIn {
            stop()
            return
        }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        displayManager?.builtInDisplay.refresh()
        lastObservedBuiltInBrightness = displayManager?.builtInDisplay.measuredBrightness
        isSyncing = true

        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        t.tolerance = 0.25
        self.timer = t
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        lastObservedBuiltInBrightness = nil
        isSyncing = false
    }

    /// Applies a relative built-in brightness delta (`-100...100`) to an external display,
    /// preserving the user's preferred brightness offset between built-in and external monitors.
    public nonisolated static func adjustedExternalBrightness(
        currentExternal: Int,
        builtInDelta: Int,
        externalMax: Int
    ) -> Int {
        let maxVal = max(1, externalMax)
        let scaledDelta = (Double(builtInDelta) / 100.0) * Double(maxVal)
        let next = currentExternal + Int(scaledDelta.rounded())
        return min(max(0, next), maxVal)
    }

    private func tick() {
        guard preferences?.enableBrightnessSync == true,
              let displayManager,
              displayManager.builtInDisplay.isAvailable,
              !displayManager.displays.isEmpty else {
            stop()
            return
        }

        displayManager.builtInDisplay.refreshBrightnessOnly()
        guard let currentBuiltIn = displayManager.builtInDisplay.measuredBrightness else {
            lastObservedBuiltInBrightness = nil
            return
        }

        guard let previous = lastObservedBuiltInBrightness else {
            lastObservedBuiltInBrightness = currentBuiltIn
            return
        }

        let delta = currentBuiltIn - previous
        guard abs(delta) >= 1 else { return }
        lastObservedBuiltInBrightness = currentBuiltIn

        for external in displayManager.displays {
            external.syncLiveSystemBrightnessIfNeeded()
            if !external.isBrightnessReadyForRelativeAdjustment {
                external.queueRelativeBrightnessPercentDelta(delta)
                continue
            }
            let target = Self.adjustedExternalBrightness(
                currentExternal: external.effectiveBrightness,
                builtInDelta: delta,
                externalMax: external.effectiveMaxBrightness
            )
            if target != external.effectiveBrightness {
                external.setBrightness(target)
            }
        }
    }
}
