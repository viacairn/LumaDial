import Foundation
import CoreGraphics
import AppKit
import LumaDialDDC

/// Represents a selectable HiDPI scaled resolution mode for the MacBook built-in Liquid Retina display.
public struct BuiltInScaledModeOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshRate: Double

    public var title: String {
        "\(width) × \(height)"
    }

    public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, refreshRate: Double) {
        self.id = "\(width)x\(height)"
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
    }
}

/// Controls the MacBook built-in Liquid Retina display:
/// - Brightness (`DisplayServices.framework`)
/// - True Tone & Night Shift (`CoreBrightness.framework`)
/// - HiDPI Scaled Resolution switching (`CoreGraphics` public API)
/// - Live Hardware Specifications (resolution, refresh rate / ProMotion, Display P3, EDR headroom, display role)
@MainActor
@Observable
public final class BuiltInDisplayController {
    public private(set) var displayID: CGDirectDisplayID?
    public private(set) var displayName: String = L10n.tr("内置视网膜显示器", en: "Built-in Retina Display")
    public private(set) var resolutionText: String = "Liquid Retina"
    public private(set) var pixelResolutionText: String = ""
    public private(set) var backingScaleText: String = "2× Retina"
    public private(set) var refreshRateText: String = "60 Hz"
    public private(set) var colorGamutText: String = "Display P3"
    public private(set) var currentEDRHeadroom: Double = 1.0
    public private(set) var potentialEDRHeadroom: Double = 1.0
    public private(set) var isMainDisplay: Bool = true

    // Brightness
    public var brightness: Int = 50
    private(set) var measuredBrightness: Int?

    // True Tone & Night Shift
    public private(set) var supportsTrueTone: Bool = false
    public var isTrueToneEnabled: Bool = false
    public private(set) var supportsNightShift: Bool = false
    public var isNightShiftEnabled: Bool = false
    public var nightShiftStrength: Int = 50

    // HiDPI Scaled Resolution Modes
    public private(set) var availableScaledModes: [BuiltInScaledModeOption] = []
    public var currentScaledModeID: String = ""
    private var modeLookup: [String: CGDisplayMode] = [:]
    private var modeRefreshTask: Task<Void, Never>?

    public var isAvailable: Bool { displayID != nil && DisplayServicesBridge.isAvailable }

    public var hardwareSpecSummary: String {
        var parts: [String] = []
        if !resolutionText.isEmpty {
            parts.append("\(resolutionText) (\(backingScaleText))")
        }
        if !refreshRateText.isEmpty {
            parts.append(refreshRateText)
        }
        if !colorGamutText.isEmpty {
            parts.append(colorGamutText)
        }
        return parts.joined(separator: " · ")
    }

    public var hardwareSpecDetailCaption: String {
        var parts: [String] = []
        if !pixelResolutionText.isEmpty {
            parts.append(L10n.ui("像素 \(pixelResolutionText)", en: "Pixels \(pixelResolutionText)"))
        }
        if potentialEDRHeadroom > 1.05 {
            parts.append(L10n.ui(
                String(format: "EDR %.2f×（峰值 %.2f×）", currentEDRHeadroom, potentialEDRHeadroom),
                en: String(format: "EDR %.2f× (Peak %.2f×)", currentEDRHeadroom, potentialEDRHeadroom)
            ))
        }
        parts.append(isMainDisplay
            ? L10n.ui("主显示器", en: "Main Display")
            : L10n.ui("扩展显示器", en: "Extended Display"))
        return parts.joined(separator: " · ")
    }

    public init() {
        refresh()
    }

    isolated deinit {
        modeRefreshTask?.cancel()
    }

    /// Lightweight brightness-only read used by 1 Hz dual-display brightness sync
    /// to avoid recurring CoreBrightness XPC and CoreGraphics display-mode enumeration.
    public func refreshBrightnessOnly() {
        guard let builtinID = displayID else {
            refresh()
            return
        }
        measuredBrightness = DisplayServicesBridge.getBrightnessPercent(for: builtinID)
        if let measuredBrightness { brightness = measuredBrightness }
    }

    public func refresh() {
        guard let ids = DisplayManager.onlineDisplayIDs(),
              let builtinID = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) else {
            displayID = nil
            measuredBrightness = nil
            return
        }
        displayID = builtinID
        isMainDisplay = (CGDisplayIsMain(builtinID) != 0)

        let currentMode = CGDisplayCopyDisplayMode(builtinID)
        if let screen = HDRController.screen(for: builtinID) {
            displayName = screen.localizedName
            let w = Int(screen.frame.width)
            let h = Int(screen.frame.height)
            resolutionText = "\(w) × \(h)"

            let scale = screen.backingScaleFactor
            backingScaleText = scale >= 1.9 ? "\(Int(scale.rounded()))× Retina" : "\(Int(scale.rounded()))×"

            if let mode = currentMode {
                pixelResolutionText = "\(mode.pixelWidth) × \(mode.pixelHeight)"
                currentScaledModeID = "\(mode.width)x\(mode.height)"
            } else {
                pixelResolutionText = "\(Int(screen.frame.width * scale)) × \(Int(screen.frame.height * scale))"
                currentScaledModeID = "\(w)x\(h)"
            }

            let minHz = screen.maximumRefreshInterval > 0 ? Int((1.0 / screen.maximumRefreshInterval).rounded()) : 0
            let maxHz = screen.minimumRefreshInterval > 0 ? Int((1.0 / screen.minimumRefreshInterval).rounded()) : 0
            if maxHz > minHz && maxHz >= 100 {
                refreshRateText = "ProMotion \(minHz)–\(maxHz) Hz"
            } else if let mode = currentMode, mode.refreshRate > 1 {
                refreshRateText = "\(Int(mode.refreshRate.rounded())) Hz"
            } else if maxHz > 0 {
                refreshRateText = "\(maxHz) Hz"
            }

            colorGamutText = screen.canRepresent(.p3) ? "Display P3" : "sRGB"
            currentEDRHeadroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
            potentialEDRHeadroom = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
        }

        refreshBrightnessOnly()

        // True Tone & Night Shift
        let tone = CoreBrightnessBridge.isTrueToneSupported() ? CoreBrightnessBridge.isTrueToneEnabled() : nil
        supportsTrueTone = tone != nil
        if let tone { isTrueToneEnabled = tone }

        let night = CoreBrightnessBridge.isNightShiftSupported() ? CoreBrightnessBridge.nightShiftStatus() : nil
        supportsNightShift = night != nil
        if let night {
            isNightShiftEnabled = night.isEnabled
            nightShiftStrength = night.strengthPercent
        }

        refreshScaledModes(for: builtinID, currentMode: currentMode)
    }

    public func setBrightness(_ percent: Int) {
        let clamped = min(max(0, percent), 100)
        guard let id = displayID else { return }
        if DisplayServicesBridge.setBrightnessPercent(clamped, for: id) {
            brightness = clamped
        } else {
            refreshBrightnessOnly()
        }
    }

    public func setTrueToneEnabled(_ enabled: Bool) {
        guard supportsTrueTone else { return }
        let previous = isTrueToneEnabled
        isTrueToneEnabled = enabled
        if !CoreBrightnessBridge.setTrueToneEnabled(enabled) {
            isTrueToneEnabled = previous
        }
    }

    public func setNightShiftEnabled(_ enabled: Bool) {
        guard supportsNightShift else { return }
        let previous = isNightShiftEnabled
        isNightShiftEnabled = enabled
        if !CoreBrightnessBridge.setNightShiftEnabled(enabled) {
            isNightShiftEnabled = previous
        }
    }

    public func setNightShiftStrength(_ percent: Int) {
        guard supportsNightShift else { return }
        let clamped = min(max(0, percent), 100)
        if CoreBrightnessBridge.setNightShiftStrength(clamped, commit: true) {
            nightShiftStrength = clamped
        }
    }

    public func setScaledMode(id modeID: String) {
        guard let displayID,
              modeID != currentScaledModeID,
              let targetMode = modeLookup[modeID] else {
            return
        }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }

        guard CGConfigureDisplayWithDisplayMode(config, displayID, targetMode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return
        }

        // CGCompleteDisplayConfiguration invalidates `config` unconditionally on return (including failure).
        guard CGCompleteDisplayConfiguration(config, .permanently) == .success else {
            return
        }

        currentScaledModeID = modeID
        refresh()
        modeRefreshTask?.cancel()
        modeRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.refresh()
        }
    }

    // MARK: - HiDPI Mode Filtering

    private func refreshScaledModes(for displayID: CGDirectDisplayID, currentMode: CGDisplayMode?) {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanFalse] as CFDictionary
        guard let allModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            availableScaledModes = []
            modeLookup = [:]
            return
        }

        let currentRefresh = currentMode?.refreshRate ?? 60.0
        var candidates: [BuiltInScaledModeOption] = []
        var bestCGByID: [String: CGDisplayMode] = [:]

        for mode in allModes {
            guard mode.pixelWidth > mode.width, mode.width >= 960, mode.height >= 600 else { continue }
            let opt = BuiltInScaledModeOption(
                width: mode.width,
                height: mode.height,
                pixelWidth: mode.pixelWidth,
                pixelHeight: mode.pixelHeight,
                refreshRate: mode.refreshRate
            )
            candidates.append(opt)

            if let existing = bestCGByID[opt.id] {
                let existingDiff = abs(existing.refreshRate - currentRefresh)
                let newDiff = abs(mode.refreshRate - currentRefresh)
                if newDiff < existingDiff || (newDiff == existingDiff && mode.refreshRate > existing.refreshRate) {
                    bestCGByID[opt.id] = mode
                }
            } else {
                bestCGByID[opt.id] = mode
            }
        }

        let activeID = currentMode.map { "\($0.width)x\($0.height)" }
        let filtered = Self.selectNativeHiDPIModes(from: candidates, activeModeID: activeID)
        self.availableScaledModes = filtered
        self.modeLookup = bestCGByID
    }

    /// Filters HiDPI modes to the panel's native aspect ratio (matching macOS System Settings → Displays),
    /// deduplicates by logical dimensions, always retains `activeModeID`, and sorts ascending by width.
    public nonisolated static func selectNativeHiDPIModes(
        from candidates: [BuiltInScaledModeOption],
        activeModeID: String?
    ) -> [BuiltInScaledModeOption] {
        guard !candidates.isEmpty else { return [] }

        // Deduplicate by logical size, preferring highest refresh rate
        var uniqueByID: [String: BuiltInScaledModeOption] = [:]
        for item in candidates {
            if let existing = uniqueByID[item.id] {
                if item.refreshRate > existing.refreshRate {
                    uniqueByID[item.id] = item
                }
            } else {
                uniqueByID[item.id] = item
            }
        }
        let unique = Array(uniqueByID.values)

        // Largest HiDPI mode represents the full native panel aspect (including notched Retina aspect)
        guard let largest = unique.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) else {
            return []
        }
        let nativeAspect = Double(largest.width) / Double(max(1, largest.height))

        let filtered = unique.filter { item in
            if item.id == activeModeID { return true }
            let aspect = Double(item.width) / Double(max(1, item.height))
            return abs(aspect - nativeAspect) <= 0.02
        }

        return filtered.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            return lhs.height < rhs.height
        }
    }
}
