//
//  ExternalDisplayController.swift
//  LumaDialDisplay
//
//  Observable controller for a single connected external display backed by a serialized `DDCDisplayActor`,
//  with LG 0xF4 alternate input routing and graceful Software Dimming fallback when DDC/CI is unavailable or locked by HDR.
//
//  Open-source references (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — software dimming fallback & HDR lock awareness
//  - m1ddc (https://github.com/waydabber/m1ddc) — LG alternate input switching (`0xF4` via I²C address `0x50`)
//

import Foundation
import CoreGraphics
import LumaDialDDC

/// Internal async DDC/CI transport seam allowing controller-level simulated hardware tests.
protocol DDCDisplayTransport: Sendable {
    func updateTiming(_ timing: DDCTimingProfile) async
    func readCapabilities() async throws -> DDCCapabilities
    func readVCP(_ code: UInt8) async throws -> VCPValue
    func writeVCP(_ code: UInt8, value: UInt16, dataAddress: UInt32) async throws
}

extension DDCDisplayTransport {
    func writeVCP(_ code: UInt8, value: UInt16) async throws {
        try await writeVCP(code, value: value, dataAddress: DDCChannel.ddcWriteDataAddress)
    }
}

extension DDCDisplayActor: DDCDisplayTransport {}

/// Internal host-display bridge seam for HDR, DisplayServices brightness, and software dimming overlay.
struct ExternalDisplaySystemHooks {
    var invalidateHDRCache: @MainActor () -> Void
    var hdrStatus: @MainActor (CGDirectDisplayID) -> HDRController.HDRStatus
    var setHDREnabled: @MainActor (Bool, CGDirectDisplayID) -> Bool
    var canChangeSystemBrightness: @MainActor (CGDirectDisplayID) -> Bool
    var getSystemBrightness: @MainActor (CGDirectDisplayID) -> Int?
    var setSystemBrightness: @MainActor (Int, CGDirectDisplayID) -> Bool
    var setSoftwareDimming: @MainActor (Int, CGDirectDisplayID) -> Void
    var clearSoftwareDimming: @MainActor (CGDirectDisplayID) -> Void

    static let live = ExternalDisplaySystemHooks(
        invalidateHDRCache: { HDRController.invalidateCache() },
        hdrStatus: { HDRController.status(for: $0) },
        setHDREnabled: { HDRController.setHDREnabled($0, for: $1) },
        canChangeSystemBrightness: { DisplayServicesBridge.canChangeBrightness(for: $0) },
        getSystemBrightness: { DisplayServicesBridge.getBrightnessPercent(for: $0) },
        setSystemBrightness: { DisplayServicesBridge.setBrightnessPercent($0, for: $1) },
        setSoftwareDimming: { SoftwareDimmingOverlay.shared.setBrightness($0, for: $1) },
        clearSoftwareDimming: { SoftwareDimmingOverlay.shared.clear(for: $0) }
    )
}

/// Observable controller for a single connected external display backed by a serialized `DDCDisplayActor`
/// (with automatic Software Dimming fallback when DDC/CI is unavailable over a hub/adapter or locked by HDR).
@MainActor
@Observable
public final class ExternalDisplayController: Identifiable {
    public let id: CGDirectDisplayID
    public let vendorID: UInt32
    public let productID: UInt32
    public let serialNumber: UInt32
    public let edidName: String
    public private(set) var resolutionText: String
    public let pipelineName: String?
    /// False if the external monitor is attached through an adapter/dock without an Apple Silicon IOAVService DDC path.
    public let hasDDCChannel: Bool

    public enum DDCFallbackReason: Sendable, Equatable {
        case noChannel
        case noResponse
    }

    public struct OSDControlState: Sendable, Equatable {
        public let supportsHostControl: Bool
        public let isLocked: Bool
        public let powerButtonByte: UInt8

        public init(supportsHostControl: Bool, isLocked: Bool, powerButtonByte: UInt8) {
            self.supportsHostControl = supportsHostControl
            self.isLocked = isLocked
            self.powerButtonByte = powerButtonByte
        }
    }

    /// Decodes VESA MCCS 2.2a VCP `0xCA`: valid low-byte (`SL`) host-control states are
    /// `0x01` (locked), `0x02` (unlocked), and `0x03` (locked alternate).
    /// `0x00` (unsupported) and reserved/invalid values such as `0xFF` disable host control.
    /// High byte (`SH`) carries the power-button state.
    public nonisolated static func decodeOSDControl(_ rawValue: UInt16) -> OSDControlState {
        let sl = UInt8(rawValue & 0xFF)
        let sh = UInt8((rawValue >> 8) & 0xFF)
        guard sl == 0x01 || sl == 0x02 || sl == 0x03 else {
            return OSDControlState(supportsHostControl: false, isLocked: false, powerButtonByte: sh)
        }
        return OSDControlState(
            supportsHostControl: true,
            isLocked: (sl == 0x01 || sl == 0x03),
            powerButtonByte: sh
        )
    }

    /// Encodes VESA MCCS 2.2a VCP `0xCA` preserving the monitor's power-button high byte (`SH`).
    public nonisolated static func encodeOSDControl(locked: Bool, powerButtonByte: UInt8) -> UInt16 {
        let sl: UInt16 = locked ? 0x01 : 0x02
        return (UInt16(powerButtonByte) << 8) | sl
    }

    /// Decodes VESA MCCS 2.2a VCP `0xAE` (Vertical Frequency in 0.01 Hz units).
    /// `0x0000` and `0xFFFF` indicate the monitor cannot determine vertical frequency.
    public nonisolated static func decodeVerticalFrequencyHz(_ rawValue: UInt16) -> Double? {
        guard rawValue > 0 && rawValue < 0xFFFF else { return nil }
        return Double(rawValue) / 100.0
    }

    public private(set) var profile: MonitorProfile
    public private(set) var capabilities: DDCCapabilities?
    public private(set) var hasCompletedInitialProbe: Bool = false
    public private(set) var isReady: Bool = false
    public private(set) var isRefreshing: Bool = false
    public private(set) var isTogglingHDR: Bool = false
    public private(set) var lastRefreshDate: Date?
    public private(set) var lastExtendedRefreshDate: Date?
    private var lastRefreshedInHDR: Bool?
    public var activeSceneID: UUID?
    public private(set) var fallbackReason: DDCFallbackReason?

    public var lastErrorMessage: String? {
        switch fallbackReason {
        case .noChannel:
            return L10n.ui(
                "当前连接通道不支持硬件 DDC/CI（如部分扩展坞/转接器），已自动启用软件亮度调光。",
                en: "This connection does not expose hardware DDC/CI (e.g., certain hubs/adapters). Software dimming has been enabled automatically."
            )
        case .noResponse:
            return L10n.ui(
                "未收到显示器硬件 DDC/CI 响应，已自动回退至软件亮度调光（可在显示器机身菜单开启 DDC/CI）。",
                en: "No hardware DDC/CI response received. Falling back to software dimming (ensure DDC/CI is enabled in the monitor OSD)."
            )
        case nil:
            return nil
        }
    }

    /// Computes the software dimming overlay percentage (`0...100`) needed to dim a display
    /// from its current hardware ceiling (`1...100`) down to a lower `target` (`0..<ceiling`).
    public nonisolated static func relativeOverlayPercent(target: Int, ceiling: Int) -> Int {
        guard ceiling > 0 else { return 100 }
        let clampedTarget = min(max(0, target), ceiling)
        return min(max(Int((Double(clampedTarget) / Double(ceiling) * 100.0).rounded()), 0), 100)
    }

    // HDR & Dimming Mode
    public private(set) var supportsHDR: Bool = false
    public private(set) var isHDREnabled: Bool = false
    /// True when hardware DDC brightness (`0x10`) responded during the latest SDR probe.
    /// Kept distinct from `isReady` so metadata-only VCP responses (`0xDF`/`0xC9`) do not disable brightness fallback.
    public private(set) var supportsHardwareBrightness: Bool = false
    /// True when hardware DDC audio volume (`0x62`) responded on the latest probe.
    public private(set) var supportsHardwareAudioVolume: Bool = false
    /// True when hardware DDC audio mute (`0x8D`) responded on the latest probe.
    public private(set) var supportsHardwareAudioMute: Bool = false
    /// True when macOS natively exposes DisplayServices brightness for this external display (e.g. HDR/EDR mode or Apple Displays).
    public private(set) var usesSystemBrightness: Bool = false
    private var nativeBrightnessWriteFailed: Bool = false
    private var nativeBrightnessCeiling: Int?
    private var pendingBrightnessPercent: Int?
    private var pendingScene: ScenePreset?
    private var audioRevision: UInt64 = 0
    private var volumeTask: Task<Bool, Never>?
    private var needsSDRProbe = false
    public private(set) var isChangingPicture = false
    public private(set) var isResetting = false
    private(set) var isRetired = false
    public enum WriteFailure: Sendable, Equatable {
        case hdrToggleFailed
        case controlWriteFailed(code: UInt8, detail: String)
    }

    public private(set) var writeFailure: WriteFailure?

    public var lastWriteError: String? {
        switch writeFailure {
        case .hdrToggleFailed:
            return L10n.ui("无法切换 HDR 模式。", en: "Unable to change HDR mode.")
        case .controlWriteFailed(let code, let detail):
            return "\(MonitorProfile.standardName(for: code)) · \(detail)"
        case nil:
            return nil
        }
    }
    private var controlWrites: [UInt8: Task<Bool, Never>] = [:]
    private var modifiedDuringRefresh: Set<UInt8> = []
    private var forceConservativeTiming = false
    private var pendingRelativeBrightnessPercentDelta: Int = 0
    public var systemBrightness: Int = 100
    public var softwareBrightness: Int = 100

    struct SoftwareDimmingStateSnapshot: Sendable, Equatable {
        let wasHDR: Bool
        let softwareBrightness: Int
        let nativeBrightnessWriteFailed: Bool
        let nativeBrightnessCeiling: Int?
    }

    var softwareDimmingSnapshot: SoftwareDimmingStateSnapshot {
        SoftwareDimmingStateSnapshot(
            wasHDR: isHDREnabled,
            softwareBrightness: softwareBrightness,
            nativeBrightnessWriteFailed: nativeBrightnessWriteFailed,
            nativeBrightnessCeiling: nativeBrightnessCeiling
        )
    }

    func restoreSoftwareDimmingSnapshot(_ snapshot: SoftwareDimmingStateSnapshot) {
        isHDREnabled = snapshot.wasHDR
        softwareBrightness = snapshot.softwareBrightness
        nativeBrightnessWriteFailed = snapshot.nativeBrightnessWriteFailed
        nativeBrightnessCeiling = snapshot.nativeBrightnessCeiling
    }

    /// True once a real brightness reading and scale are available (initial DDC probe finished
    /// or native macOS DisplayServices brightness is active), making relative brightness adjustments safe.
    public var isBrightnessReadyForRelativeAdjustment: Bool {
        !isRetired && !isTogglingHDR && !needsSDRProbe && !isChangingPicture && !isResetting
            && (hasCompletedInitialProbe || usesSystemBrightness)
    }

    /// True only when the monitor has no IOAVService channel OR failed to respond after initial DDC probing completed.
    public var isSoftwareDimmingOnly: Bool {
        !hasDDCChannel || (hasCompletedInitialProbe && !isReady)
    }

    /// True when this display supports at least one hardware DDC audio control (`0x62` volume or `0x8D` mute).
    public var supportsHardwareAudio: Bool {
        !isSoftwareDimmingOnly && (supportsHardwareAudioVolume || supportsHardwareAudioMute)
    }

    /// True when hardware picture VCPs (`0x12`/`0x14`/`0xDC`) cannot be used (HDR active or no DDC channel).
    public var isHardwarePictureLocked: Bool {
        !hasCompletedInitialProbe || isHDREnabled || isSoftwareDimmingOnly || isTogglingHDR || needsSDRProbe || isResetting || isRetired
    }

    /// True when hardware DDC brightness (`0x10`) cannot be used (HDR active, DDC unreachable,
    /// or `0x10` failed while only metadata/non-brightness VCPs responded).
    public var isHardwareBrightnessLocked: Bool {
        isHDREnabled || isSoftwareDimmingOnly || (hasCompletedInitialProbe && !supportsHardwareBrightness)
    }

    /// True only when neither hardware DDC brightness nor native macOS DisplayServices brightness is available,
    /// requiring the fallback black dimming overlay window.
    public var usesSoftwareDimmingOverlay: Bool {
        isHardwareBrightnessLocked && !usesSystemBrightness && !isTogglingHDR
    }

    public var effectiveBrightness: Int {
        if let pendingBrightnessPercent {
            return Self.valueFromPercent(pendingBrightnessPercent, maxValue: effectiveMaxBrightness)
        }
        if usesSystemBrightness {
            return systemBrightness
        }
        return isHardwareBrightnessLocked ? softwareBrightness : brightness
    }

    public var effectiveMaxBrightness: Int {
        (usesSystemBrightness || isHardwareBrightnessLocked) ? 100 : maxBrightness
    }

    /// Normalized `0...100` percentage suitable for UI readouts & OSD HUD across any VCP max scale (e.g. 100, 255, 1000).
    public var brightnessPercent: Int {
        Self.percentage(value: effectiveBrightness, maxValue: effectiveMaxBrightness)
    }

    public var contrastPercent: Int {
        Self.percentage(value: contrast, maxValue: maxContrast)
    }

    public var audioVolumePercent: Int {
        Self.percentage(value: audioVolume, maxValue: maxAudioVolume)
    }

    public nonisolated static func percentage(value: Int, maxValue: Int) -> Int {
        let denom = max(1, maxValue)
        let clamped = min(max(0, value), denom)
        return Int((Double(clamped) / Double(denom) * 100.0).rounded())
    }

    public nonisolated static func valueFromPercent(_ percent: Int, maxValue: Int) -> Int {
        let clamped = min(max(0, percent), 100)
        let denom = max(1, maxValue)
        return Int((Double(clamped) / 100.0 * Double(denom)).rounded())
    }

    public nonisolated static func scaledStep(maxValue: Int, fine: Bool) -> Int {
        let denom = max(1, maxValue)
        let ratio = fine ? 0.02 : 0.06
        return max(1, Int((Double(denom) * ratio).rounded()))
    }

    // Continuous Picture & Sound values
    public var brightness: Int = 50
    public var maxBrightness: Int = 100
    public private(set) var supportsContrast = false
    public var contrast: Int = 50
    public var maxContrast: Int = 100
    public var audioVolume: Int = 50
    public var maxAudioVolume: Int = 100
    public var isMuted: Bool = false

    // Discrete OSD Controls
    public var inputSource: UInt8 = 0x15
    public var colorPreset: UInt8 = 0x05
    public var redGain: Int = 50
    public var greenGain: Int = 50
    public var blueGain: Int = 50
    public var redBlackLevel: Int = 50
    public var greenBlackLevel: Int = 50
    public var blueBlackLevel: Int = 50
    private var rgbRanges: [UInt8: Int] = [:]
    public var supportsBlackLevel: Bool {
        [VCPCode.redBlackLevel, VCPCode.greenBlackLevel, VCPCode.blueBlackLevel].allSatisfy { rgbRanges[$0] != nil }
    }

    public func supportsRGBControl(_ code: UInt8) -> Bool {
        rgbRanges[code] != nil
    }

    private func updateRGB(_ code: UInt8, _ value: VCPValue?) {
        guard let value, Self.validResponse(value) else {
            rgbRanges[code] = nil
            return
        }
        rgbRanges[code] = Int(value.max)
        let percent = Self.percentage(value: Int(value.current), maxValue: Int(value.max))
        switch code {
        case VCPCode.redGain: redGain = percent
        case VCPCode.greenGain: greenGain = percent
        case VCPCode.blueGain: blueGain = percent
        case VCPCode.redBlackLevel: redBlackLevel = percent
        case VCPCode.greenBlackLevel: greenBlackLevel = percent
        case VCPCode.blueBlackLevel: blueBlackLevel = percent
        default: preconditionFailure("Unexpected RGB control")
        }
    }

    public var displayMode: UInt8 = 0x00
    public var displayScaling: UInt8 = 0x02
    public private(set) var supportsScaling: Bool = false
    public var osdLocked: Bool = false
    public private(set) var supportsOSDLock: Bool = false
    private var osdPowerButtonByte: UInt8 = 0x00
    public var osdLanguage: UInt8 = 0x0D
    public private(set) var supportsOSDLanguage: Bool = false
    public var powerMode: UInt8 = 0x01

    // Read-only Hardware Info
    public private(set) var refreshRateHz: Double?
    public private(set) var usageHours: Int?
    public private(set) var firmwareLevel: UInt16?
    public private(set) var mccsVersion: String?

    private let ddcActor: (any DDCDisplayTransport)?
    private let systemHooks: ExternalDisplaySystemHooks
    private var isRunningExtendedRefresh: Bool = false
    private var pendingExtendedRefresh: Bool = false
    private var sceneApplyTask: Task<Void, Never>?
    private var modeReadbackTask: Task<Void, Never>?
    private var hdrRefreshTask: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?

    public var displayName: String {
        profile.friendlyName ?? capabilities?.modelName ?? edidName
    }

    public var subtitleText: String {
        var items: [String] = [resolutionText]
        if usesSoftwareDimmingOverlay {
            items.append(L10n.ui("软件调光", en: "Software Dimming"))
        } else if let inputTitle = profile.inputSources[inputSource]?.localizedTitle {
            items.append(inputTitle)
        }
        items.append(isHDREnabled ? "HDR" : "SDR")
        return items.joined(separator: " · ")
    }

    public var inputSourceOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly else { return [] }
        return profile.resolvedOptions(for: VCPCode.inputSource, capabilities: capabilities)
    }

    private var observedColorPreset = false
    private var observedDisplayMode = false

    public var colorPresetOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly,
              observedColorPreset || capabilities?.supports(vcp: VCPCode.colorPreset) != false else { return [] }
        return profile.resolvedOptions(for: VCPCode.colorPreset, capabilities: capabilities)
    }

    public var displayModeOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly,
              observedDisplayMode || capabilities?.supports(vcp: VCPCode.displayMode) != false else { return [] }
        return profile.resolvedOptions(for: VCPCode.displayMode, capabilities: capabilities)
    }

    public var scalingOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly, supportsScaling else { return [] }
        return profile.resolvedOptions(for: VCPCode.displayScaling, capabilities: capabilities)
    }

    public var osdLanguageOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly, supportsOSDLanguage else { return [] }
        return profile.resolvedOptions(for: VCPCode.osdLanguage, capabilities: capabilities)
    }

    public convenience init(
        displayID: CGDirectDisplayID,
        vendorID: UInt32,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        resolutionText: String,
        pipelineName: String?,
        avHandle: IOAVServiceHandle?,
        forceConservativeTiming: Bool = false
    ) {
        let matchedProfile = MonitorProfile.match(
            vendorID: vendorID,
            productID: productID,
            edidName: edidName,
            capabilitiesModel: nil
        )
        let transport: (any DDCDisplayTransport)?
        if let avHandle {
            let timing = forceConservativeTiming ? .conservative : matchedProfile.preferredTiming
            transport = DDCDisplayActor(channel: DDCChannel(handle: avHandle, timing: timing))
        } else {
            transport = nil
        }
        self.init(
            displayID: displayID,
            vendorID: vendorID,
            productID: productID,
            serialNumber: serialNumber,
            edidName: edidName,
            resolutionText: resolutionText,
            pipelineName: pipelineName,
            ddcTransport: transport,
            systemHooks: .live
        )
        self.forceConservativeTiming = forceConservativeTiming
    }

    init(
        displayID: CGDirectDisplayID,
        vendorID: UInt32,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        resolutionText: String,
        pipelineName: String?,
        ddcTransport: (any DDCDisplayTransport)?,
        systemHooks: ExternalDisplaySystemHooks = .live
    ) {
        self.id = displayID
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.edidName = edidName
        self.resolutionText = resolutionText
        self.pipelineName = pipelineName
        self.hasDDCChannel = (ddcTransport != nil)
        self.profile = MonitorProfile.match(
            vendorID: vendorID,
            productID: productID,
            edidName: edidName,
            capabilitiesModel: nil
        )
        self.ddcActor = ddcTransport
        self.systemHooks = systemHooks
    }

    func matchesIdentity(of old: ExternalDisplayController) -> Bool {
        id == old.id && vendorID == old.vendorID && productID == old.productID
            && serialNumber == old.serialNumber && edidName == old.edidName
    }

    isolated deinit {
        retire()
    }

    func retire() {
        isRetired = true
        volumeTask?.cancel()
        for task in controlWrites.values { task.cancel() }
        controlWrites.removeAll()
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        hdrRefreshTask?.cancel()
        resetTask?.cancel()
    }

    public func updateResolutionText(_ text: String) {
        resolutionText = text
    }

    public func invalidateExtendedRefreshCache() {
        lastExtendedRefreshDate = nil
        if isRefreshing { pendingExtendedRefresh = true }
    }

    public func queueRelativeBrightnessPercentDelta(_ percentDelta: Int) {
        guard !isRetired, percentDelta != 0 else { return }
        cancelScene()
        let percentDelta = min(max(percentDelta, -100), 100)
        pendingRelativeBrightnessPercentDelta = min(max(pendingRelativeBrightnessPercentDelta + percentDelta, -100), 100)
    }

    /// Steps brightness up or down by one coarse (6%) or fine (2%) increment for F1/F2 media keys.
    /// Before initial hardware probing finishes, queues the percentage delta instead of writing
    /// against the unverified `50/100` placeholder and returns `false`.
    @discardableResult
    public func stepBrightness(up: Bool, fine: Bool) -> Bool {
        syncLiveSystemBrightnessIfNeeded()
        let percentStep = fine ? 2 : 6
        let signedPercentDelta = up ? percentStep : -percentStep
        guard isBrightnessReadyForRelativeAdjustment else {
            queueRelativeBrightnessPercentDelta(signedPercentDelta)
            return false
        }
        let step = Self.scaledStep(maxValue: effectiveMaxBrightness, fine: fine)
        let delta = up ? step : -step
        let nextVal = min(max(0, effectiveBrightness + delta), effectiveMaxBrightness)
        setBrightness(nextVal)
        return true
    }

    public func applyTimingMode(forceConservative: Bool) {
        guard let ddcActor else { return }
        forceConservativeTiming = forceConservative
        let targetTiming = forceConservative ? .conservative : profile.preferredTiming
        Task {
            await ddcActor.updateTiming(targetTiming)
        }
    }

    // MARK: - Initial Probe & Throttled Refresh

    /// Instantaneously syncs HDR status and native macOS DisplayServices brightness without touching the DDC I²C bus.
    /// Invalidates cached `MPDisplayMgr` first so HDR toggles made inside macOS System Settings are detected immediately.
    /// Preserves active software fallback after a failed native brightness write until writes genuinely succeed again.
    public func refreshSystemBrightness() {
        guard !isRetired else { return }
        systemHooks.invalidateHDRCache()
        let hdr = systemHooks.hdrStatus(id)
        let hdrModeChanged = (isHDREnabled != hdr.isHDREnabled)
        supportsHDR = hdr.supportsHDR
        isHDREnabled = hdr.isHDREnabled

        if hdrModeChanged {
            needsSDRProbe = !isHDREnabled && hasDDCChannel
            if isHDREnabled && hasCompletedInitialProbe { cancelPictureChanges() }
            nativeBrightnessWriteFailed = false
            nativeBrightnessCeiling = nil
        }

        let canChange = isHardwareBrightnessLocked && systemHooks.canChangeSystemBrightness(id)
        if canChange,
           let livePercent = systemHooks.getSystemBrightness(id) {
            systemBrightness = livePercent
            if nativeBrightnessWriteFailed {
                nativeBrightnessCeiling = livePercent
                usesSystemBrightness = false
                if !isTogglingHDR { applySoftwareDimmingBounded(target: softwareBrightness, ceiling: livePercent) }
            } else {
                usesSystemBrightness = true
                nativeBrightnessCeiling = nil
                systemHooks.clearSoftwareDimming(id)
            }
        } else {
            usesSystemBrightness = false
            if !canChange {
                nativeBrightnessWriteFailed = false
                nativeBrightnessCeiling = nil
            }
        }
    }

    /// Leaving HDR requires a new SDR range before the next relative adjustment.
    public func syncLiveSystemBrightnessIfNeeded() {
        refreshSystemBrightness()
        if needsSDRProbe && !isRefreshing && !isTogglingHDR {
            Task { [weak self] in
                guard let self, self.needsSDRProbe, !self.isRefreshing else { return }
                await self.refreshAll(includeCapabilities: false)
            }
        }
    }

    /// Determines whether a throttled refresh should hit the DDC I²C bus.
    /// Always refreshes when HDR mode changed externally (e.g. HDR ➔ SDR in System Settings),
    /// and tracks extended Settings-only refreshes independently of lightweight menu bar refreshes.
    public nonisolated static func shouldRunRefresh(
        now: Date,
        lastRefreshDate: Date?,
        lastExtendedRefreshDate: Date?,
        minInterval: TimeInterval,
        includeExtended: Bool,
        currentHDR: Bool,
        lastRefreshedInHDR: Bool?
    ) -> Bool {
        if let lastHDR = lastRefreshedInHDR, lastHDR != currentHDR {
            return true
        }
        let referenceDate = includeExtended ? lastExtendedRefreshDate : lastRefreshDate
        guard let referenceDate else { return true }
        return now.timeIntervalSince(referenceDate) >= minInterval
    }

    /// Refreshes hardware VCP state only when the previous refresh is older than `minInterval` seconds,
    /// avoiding redundant full-bus I²C storms when the user toggles the menu bar panel rapidly.
    /// If a lightweight menu-bar refresh is already running when Settings requests extended VCPs,
    /// queues one pending extended refresh so Settings telemetry is never silently dropped.
    public func refreshIfStale(minInterval: TimeInterval = 10.0, includeExtended: Bool = false) async {
        refreshSystemBrightness()
        if isRefreshing {
            if includeExtended && !isRunningExtendedRefresh {
                pendingExtendedRefresh = true
            }
            return
        }
        let hdrChanged = (lastRefreshedInHDR != nil && lastRefreshedInHDR != isHDREnabled)
        guard Self.shouldRunRefresh(
            now: Date(),
            lastRefreshDate: lastRefreshDate,
            lastExtendedRefreshDate: lastExtendedRefreshDate,
            minInterval: minInterval,
            includeExtended: includeExtended,
            currentHDR: isHDREnabled,
            lastRefreshedInHDR: lastRefreshedInHDR
        ) else {
            return
        }
        await refreshAll(includeCapabilities: false, includeExtended: includeExtended || hdrChanged)
    }

    public func refreshAll(includeCapabilities: Bool = true, includeExtended: Bool = true) async {
        guard !isRetired else { return }
        if isRefreshing {
            if includeExtended && !isRunningExtendedRefresh {
                pendingExtendedRefresh = true
            }
            return
        }
        if includeExtended { pendingExtendedRefresh = false }

        var currentIncludeCapabilities = includeCapabilities
        var currentIncludeExtended = includeExtended
        var hdrReprobeRemaining = 1

        while true {
            let startedInHDR = await performRefreshAll(
                includeCapabilities: currentIncludeCapabilities,
                includeExtended: currentIncludeExtended
            )
            currentIncludeCapabilities = false

            let hdrChangedDuringPoll = (isHDREnabled != startedInHDR)
            guard !isRetired else { return }
            let needsPendingExtended = pendingExtendedRefresh && hasDDCChannel

            if hdrChangedDuringPoll && hdrReprobeRemaining > 0 && hasDDCChannel {
                hdrReprobeRemaining -= 1
                let runExtended = currentIncludeExtended || pendingExtendedRefresh
                pendingExtendedRefresh = false
                currentIncludeExtended = runExtended
                continue
            }

            if needsPendingExtended {
                pendingExtendedRefresh = false
                currentIncludeExtended = true
                continue
            }

            break
        }

        applyPendingChanges()
    }

    private func applyPendingChanges() {
        guard isBrightnessReadyForRelativeAdjustment else { return }
        if let scene = pendingScene {
            pendingScene = nil
            applyScene(scene)
            return
        }
        guard pendingBrightnessPercent != nil || pendingRelativeBrightnessPercentDelta != 0 else { return }
        let target = BrightnessSyncController.adjustedExternalBrightness(
            currentExternal: effectiveBrightness,
            builtInDelta: pendingRelativeBrightnessPercentDelta,
            externalMax: effectiveMaxBrightness
        )
        pendingBrightnessPercent = nil
        pendingRelativeBrightnessPercentDelta = 0
        setBrightness(target)
    }

    private func reconcileDimming() {
        refreshSystemBrightness()
        if isTogglingHDR {
            systemHooks.clearSoftwareDimming(id)
        } else if !usesSoftwareDimmingOverlay {
            softwareBrightness = 100
            systemHooks.clearSoftwareDimming(id)
        } else {
            applySoftwareDimmingBounded(target: softwareBrightness, ceiling: nativeBrightnessCeiling ?? 100)
        }
    }

    private func performRefreshAll(includeCapabilities: Bool, includeExtended: Bool) async -> Bool {
        isRefreshing = true
        isRunningExtendedRefresh = includeExtended
        modifiedDuringRefresh = Set(controlWrites.keys)
        if isChangingPicture { protectPictureReads() }
        fallbackReason = nil

        refreshSystemBrightness()
        let startedInHDR = isHDREnabled

        defer {
            let now = Date()
            isRefreshing = false
            isRunningExtendedRefresh = false
            lastRefreshDate = now
            if includeExtended {
                lastExtendedRefreshDate = now
            }
            // Record the HDR mode that this pass actually polled so a mid-poll HDR -> SDR switch
            // can never falsely mark unpolled SDR VCPs as fresh.
            lastRefreshedInHDR = startedInHDR
        }

        guard let ddcActor else {
            isReady = false
            supportsHardwareBrightness = false
            supportsHardwareAudioVolume = false
            supportsHardwareAudioMute = false
            hasCompletedInitialProbe = true
            pendingExtendedRefresh = false
            fallbackReason = .noChannel
            reconcileDimming()
            return startedInHDR
        }

        var readCapabilitiesSuccessfully = false

        if includeCapabilities || capabilities == nil {
            if let caps = try? await ddcActor.readCapabilities() {
                capabilities = caps
                readCapabilitiesSuccessfully = true
                let updatedProfile = MonitorProfile.match(
                    vendorID: vendorID,
                    productID: productID,
                    edidName: edidName,
                    capabilitiesModel: caps.modelName
                )
                if profile.preferredTiming != updatedProfile.preferredTiming && !forceConservativeTiming {
                    await ddcActor.updateTiming(updatedProfile.preferredTiming)
                }
                profile = updatedProfile
            }
        }

        var codes = [VCPCode.audioVolume, VCPCode.audioMute, VCPCode.inputSource, VCPCode.powerMode]
        if !startedInHDR {
            codes += [VCPCode.brightness, VCPCode.contrast, VCPCode.colorPreset, VCPCode.displayMode]
            if includeExtended {
                codes += [VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain]
                if profile.supportsRGBBlackLevel {
                    codes += [VCPCode.redBlackLevel, VCPCode.greenBlackLevel, VCPCode.blueBlackLevel]
                }
            }
        }
        if includeExtended {
            codes += [VCPCode.displayScaling, VCPCode.osdControl, VCPCode.osdLanguage].filter {
                capabilities?.supports(vcp: $0) == true
            }
            codes.append(VCPCode.verticalFrequency)
        }
        if includeCapabilities || firmwareLevel == nil {
            codes += [VCPCode.displayUsageTime, VCPCode.firmwareLevel, VCPCode.vcpVersion]
        }

        // Commit one snapshot. A read which overlapped a manual write must not overwrite that write.
        var values: [UInt8: VCPValue] = [:]
        for code in codes {
            guard !isRetired else { return startedInHDR }
            if let value = try? await ddcActor.readVCP(code), Self.validResponse(value) {
                values[code] = value
            }
        }
        if values.isEmpty && !readCapabilitiesSuccessfully && !codes.contains(VCPCode.vcpVersion) {
            for code in [VCPCode.vcpVersion, VCPCode.firmwareLevel] {
                guard !isRetired else { return startedInHDR }
                if let value = try? await ddcActor.readVCP(code) {
                    values[code] = value
                    break
                }
            }
        }
        guard !isRetired else { return startedInHDR }
        isReady = readCapabilitiesSuccessfully || !values.isEmpty
        for code in modifiedDuringRefresh { values.removeValue(forKey: code) }

        if !modifiedDuringRefresh.contains(VCPCode.audioVolume) {
            supportsHardwareAudioVolume = values[VCPCode.audioVolume] != nil
            if let v = values[VCPCode.audioVolume] {
                audioVolume = Int(v.current)
                maxAudioVolume = Int(v.max)
            }
        }
        if !modifiedDuringRefresh.contains(VCPCode.audioMute) {
            supportsHardwareAudioMute = values[VCPCode.audioMute] != nil
            isMuted = values[VCPCode.audioMute]?.current == 1
        }
        if let v = values[VCPCode.inputSource] { inputSource = UInt8(truncatingIfNeeded: v.current) }
        if let v = values[VCPCode.powerMode] { powerMode = UInt8(truncatingIfNeeded: v.current) }
        if !startedInHDR {
            if !modifiedDuringRefresh.contains(VCPCode.brightness) {
                updateBrightnessRange(values[VCPCode.brightness])
                needsSDRProbe = false
            }
            if !modifiedDuringRefresh.contains(VCPCode.contrast) {
                updateContrastRange(values[VCPCode.contrast])
            }
            if !modifiedDuringRefresh.contains(VCPCode.colorPreset) {
                observedColorPreset = values[VCPCode.colorPreset] != nil
            }
            if !modifiedDuringRefresh.contains(VCPCode.displayMode) {
                observedDisplayMode = values[VCPCode.displayMode] != nil
            }
            if let v = values[VCPCode.colorPreset] { colorPreset = UInt8(truncatingIfNeeded: v.current) }
            if let v = values[VCPCode.displayMode] { displayMode = UInt8(truncatingIfNeeded: v.current) }
            if includeExtended {
                for code in [VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain,
                             VCPCode.redBlackLevel, VCPCode.greenBlackLevel, VCPCode.blueBlackLevel]
                where !modifiedDuringRefresh.contains(code) {
                    updateRGB(code, values[code])
                }
            }
        }
        if includeExtended {
            if !modifiedDuringRefresh.contains(VCPCode.displayScaling) {
                supportsScaling = values[VCPCode.displayScaling] != nil
                if let v = values[VCPCode.displayScaling] { displayScaling = UInt8(truncatingIfNeeded: v.current) }
            }
            if !modifiedDuringRefresh.contains(VCPCode.osdControl) {
                let state = Self.decodeOSDControl(values[VCPCode.osdControl]?.current ?? 0)
                osdPowerButtonByte = state.powerButtonByte
                supportsOSDLock = state.supportsHostControl
                osdLocked = state.isLocked
            }
            if !modifiedDuringRefresh.contains(VCPCode.osdLanguage) {
                supportsOSDLanguage = values[VCPCode.osdLanguage] != nil
                if let v = values[VCPCode.osdLanguage] { osdLanguage = UInt8(truncatingIfNeeded: v.current) }
            }
            refreshRateHz = values[VCPCode.verticalFrequency].flatMap { Self.decodeVerticalFrequencyHz($0.current) }
        }
        if let v = values[VCPCode.displayUsageTime] { usageHours = Int(v.current) }
        if let v = values[VCPCode.firmwareLevel] { firmwareLevel = v.current }
        if let v = values[VCPCode.vcpVersion] { mccsVersion = "\(v.current >> 8).\(v.current & 0xFF)" }
        hasCompletedInitialProbe = true
        reconcileDimming()
        if isReady {
            writeFailure = nil
        } else {
            fallbackReason = .noResponse
        }
        return startedInHDR
    }

    private static func validResponse(_ value: VCPValue) -> Bool {
        switch value.code {
        case VCPCode.brightness, VCPCode.contrast, VCPCode.audioVolume,
             VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain,
             VCPCode.redBlackLevel, VCPCode.greenBlackLevel, VCPCode.blueBlackLevel:
            return value.max > 0 && value.current <= value.max
        case VCPCode.audioMute: return value.current == 1 || value.current == 2
        case VCPCode.osdControl: return decodeOSDControl(value.current).supportsHostControl
        case VCPCode.verticalFrequency: return decodeVerticalFrequencyHz(value.current) != nil
        default: return true
        }
    }

    private func updateBrightnessRange(_ value: VCPValue?) {
        supportsHardwareBrightness = false
        guard let value, Self.validResponse(value) else { return }
        brightness = Int(value.current)
        maxBrightness = Int(value.max)
        supportsHardwareBrightness = true
    }

    private func updateContrastRange(_ value: VCPValue?) {
        supportsContrast = false
        guard let value, Self.validResponse(value) else { return }
        contrast = Int(value.current)
        maxContrast = Int(value.max)
        supportsContrast = true
    }

    // MARK: - Controls

    public func setHDREnabled(_ enabled: Bool) {
        guard supportsHDR, !isTogglingHDR, !isRetired, !isResetting else { return }
        isTogglingHDR = true
        let ok = systemHooks.setHDREnabled(enabled, id)
        if !ok {
            writeFailure = .hdrToggleFailed
            isTogglingHDR = false
            return
        }
        writeFailure = nil
        cancelPictureChanges()
        isHDREnabled = enabled
        needsSDRProbe = !enabled && hasDDCChannel
        nativeBrightnessWriteFailed = false
        nativeBrightnessCeiling = nil
        if !enabled && !isSoftwareDimmingOnly {
            usesSystemBrightness = false
            softwareBrightness = 100
            systemHooks.clearSoftwareDimming(id)
        }
        hdrRefreshTask?.cancel()
        hdrRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            await self.finishHDRToggleTransition()
        }
    }

    func finishHDRToggleTransition() async {
        guard isTogglingHDR, !isRetired else { return }
        isTogglingHDR = false
        invalidateExtendedRefreshCache()
        await refreshAll(includeCapabilities: false)
    }

    /// Writes native macOS DisplayServices brightness and verifies the result.
    /// On failure, restores the actual hardware readout, marks native writes as failed so panel reopens
    /// do not cancel fallback, and only applies software dimming when reducing below the actual hardware ceiling.
    private func applySystemBrightnessOrFallback(_ percent: Int) {
        let clamped = min(max(0, percent), 100)
        let previous = systemBrightness
        if systemHooks.setSystemBrightness(clamped, id) {
            nativeBrightnessWriteFailed = false
            nativeBrightnessCeiling = nil
            usesSystemBrightness = true
            systemBrightness = clamped
            softwareBrightness = 100
            writeFailure = nil
            systemHooks.clearSoftwareDimming(id)
            return
        }

        let actual = systemHooks.getSystemBrightness(id) ?? nativeBrightnessCeiling ?? previous
        systemBrightness = actual
        nativeBrightnessWriteFailed = true
        nativeBrightnessCeiling = actual
        usesSystemBrightness = false

        applySoftwareDimmingBounded(target: clamped, ceiling: actual)
    }

    /// Applies software dimming overlay without ever darkening the display when a brightness increase
    /// above the actual hardware luminance ceiling cannot be achieved.
    private func applySoftwareDimmingBounded(target: Int, ceiling: Int) {
        let clamped = min(max(0, target), 100)
        if clamped >= ceiling {
            softwareBrightness = ceiling
            systemHooks.clearSoftwareDimming(id)
        } else {
            softwareBrightness = clamped
            let overlayPercent = Self.relativeOverlayPercent(target: clamped, ceiling: ceiling)
            systemHooks.setSoftwareDimming(overlayPercent, id)
        }
    }

    // At most one write per control is in flight. While it runs, the property holds the
    // latest requested value. Roll back to the last successful write, not an intermediate drag.
    @discardableResult
    private func writeControl<Value: Equatable>(
        _ code: UInt8, _ key: ReferenceWritableKeyPath<ExternalDisplayController, Value>,
        _ value: Value, encode: @escaping (Value) -> UInt16
    ) -> Task<Bool, Never>? {
        guard !isRetired, !isResetting, let ddcActor else { return nil }
        modifiedDuringRefresh.insert(code)
        let previous = self[keyPath: key]
        self[keyPath: key] = value
        if let existing = controlWrites[code] {
            writeFailure = nil
            return existing
        }
        writeFailure = nil
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return false }
            defer {
                if !Task.isCancelled { self.controlWrites[code] = nil }
            }
            var confirmed = previous
            while !Task.isCancelled {
                let requested = self[keyPath: key]
                let raw = encode(requested)
                let lgInput = code == VCPCode.inputSource && self.profile.supportsLGAlternateInput && raw >= 0x90
                do {
                    try await ddcActor.writeVCP(
                        lgInput ? VCPCode.lgAlternateInputSource : code, value: raw,
                        dataAddress: lgInput ? DDCChannel.ddcAlternateLGDataAddress : DDCChannel.ddcWriteDataAddress
                    )
                    guard !Task.isCancelled else { return false }
                    confirmed = requested
                    self.writeFailure = nil
                    if [VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain].contains(code) && !self.isChangingPicture {
                        self.modifiedDuringRefresh.insert(VCPCode.colorPreset)
                        self.colorPreset = 0x0B
                    }
                } catch {
                    guard !Task.isCancelled else { return false }
                    if self[keyPath: key] != requested { continue }
                    self[keyPath: key] = confirmed
                    self.recordWriteFailure(error, code: code)
                    return false
                }
                if self[keyPath: key] == requested { return !Task.isCancelled }
            }
            return false
        }
        controlWrites[code] = task
        return task
    }

    private func recordWriteFailure(_ error: Error, code: UInt8) {
        writeFailure = .controlWriteFailed(code: code, detail: error.localizedDescription)
        lastRefreshDate = nil
        lastExtendedRefreshDate = nil
    }

    public func setBrightness(_ value: Int) {
        guard !isRetired else { return }
        cancelScene()
        pendingRelativeBrightnessPercentDelta = 0
        guard isBrightnessReadyForRelativeAdjustment else {
            pendingBrightnessPercent = Self.percentage(value: value, maxValue: effectiveMaxBrightness)
            return
        }
        pendingBrightnessPercent = nil
        applyBrightness(value)
    }

    @discardableResult
    private func applyBrightness(_ value: Int) -> Task<Bool, Never>? {
        if usesSystemBrightness || (nativeBrightnessWriteFailed && isHardwareBrightnessLocked && systemHooks.canChangeSystemBrightness(id)) {
            applySystemBrightnessOrFallback(value)
        } else if isHardwareBrightnessLocked {
            writeFailure = nil
            applySoftwareDimmingBounded(target: value, ceiling: nativeBrightnessCeiling ?? 100)
        } else {
            return writeControl(VCPCode.brightness, \.brightness, min(max(0, value), maxBrightness), encode: UInt16.init)
        }
        return nil
    }

    public func setContrast(_ value: Int) {
        guard supportsContrast, !isHardwarePictureLocked, !isChangingPicture else { return }
        cancelScene()
        writeControl(VCPCode.contrast, \.contrast, min(max(0, value), maxContrast), encode: UInt16.init)
    }

    public func setAudioVolume(_ value: Int) {
        guard supportsHardwareAudioVolume else { return }
        audioRevision &+= 1
        applyVolume(value)
    }

    @discardableResult
    private func applyVolume(_ value: Int) -> Task<Bool, Never>? {
        volumeTask?.cancel()
        let clamped = min(max(0, value), maxAudioVolume)
        let volume = writeControl(VCPCode.audioVolume, \.audioVolume, clamped, encode: UInt16.init)
        guard clamped > 0, isMuted, supportsHardwareAudioMute else {
            volumeTask = nil
            return volume
        }
        // Keep the device muted until the new level is confirmed, including for scene changes.
        let revision = audioRevision
        let task = Task { [weak self] in
            guard await volume?.value == true, !Task.isCancelled, let self else { return false }
            guard self.audioRevision == revision, self.isMuted, self.supportsHardwareAudioMute else { return true }
            let mute = self.writeControl(VCPCode.audioMute, \.isMuted, false) { $0 ? 1 : 2 }
            return await mute?.value == true
        }
        volumeTask = task
        return task
    }

    public func toggleMute() {
        guard supportsHardwareAudioMute else { return }
        audioRevision &+= 1
        writeControl(VCPCode.audioMute, \.isMuted, !isMuted) { $0 ? 1 : 2 }
    }

    public func setInputSource(_ value: UInt8) {
        guard inputSourceOptions.contains(where: { $0.value == value }) else { return }
        writeControl(VCPCode.inputSource, \.inputSource, value, encode: UInt16.init)
    }

    public func setColorPreset(_ value: UInt8) {
        guard !isHardwarePictureLocked, colorPresetOptions.contains(where: { $0.value == value }) else { return }
        cancelScene()
        changePicture(mode: nil, preset: value)
    }

    public func setDisplayMode(_ value: UInt8) {
        guard !isHardwarePictureLocked, displayModeOptions.contains(where: { $0.value == value }) else { return }
        cancelScene()
        changePicture(mode: value, preset: nil)
    }

    private func setRGB(_ code: UInt8, _ key: ReferenceWritableKeyPath<ExternalDisplayController, Int>, _ value: Int) {
        guard !isHardwarePictureLocked, !isChangingPicture, let maxValue = rgbRanges[code] else { return }
        cancelScene()
        let raw = Self.valueFromPercent(value, maxValue: maxValue)
        writeControl(code, key, Self.percentage(value: raw, maxValue: maxValue)) {
            UInt16(Self.valueFromPercent($0, maxValue: maxValue))
        }
    }

    public func setRedGain(_ value: Int) { setRGB(VCPCode.redGain, \.redGain, value) }
    public func setGreenGain(_ value: Int) { setRGB(VCPCode.greenGain, \.greenGain, value) }
    public func setBlueGain(_ value: Int) { setRGB(VCPCode.blueGain, \.blueGain, value) }
    public func setRedBlackLevel(_ value: Int) { setRGB(VCPCode.redBlackLevel, \.redBlackLevel, value) }
    public func setGreenBlackLevel(_ value: Int) { setRGB(VCPCode.greenBlackLevel, \.greenBlackLevel, value) }
    public func setBlueBlackLevel(_ value: Int) { setRGB(VCPCode.blueBlackLevel, \.blueBlackLevel, value) }

    public func setDisplayScaling(_ value: UInt8) {
        guard scalingOptions.contains(where: { $0.value == value }) else { return }
        writeControl(VCPCode.displayScaling, \.displayScaling, value, encode: UInt16.init)
    }

    public func setOSDLocked(_ locked: Bool) {
        guard supportsOSDLock else { return }
        writeControl(VCPCode.osdControl, \.osdLocked, locked) { [osdPowerButtonByte] in
            Self.encodeOSDControl(locked: $0, powerButtonByte: osdPowerButtonByte)
        }
    }

    public func setOSDLanguage(_ value: UInt8) {
        guard osdLanguageOptions.contains(where: { $0.value == value }) else { return }
        writeControl(VCPCode.osdLanguage, \.osdLanguage, value, encode: UInt16.init)
    }

    public func setPowerOn() {
        writeControl(VCPCode.powerMode, \.powerMode, 0x01, encode: UInt16.init)
    }

    public func setStandby() {
        writeControl(VCPCode.powerMode, \.powerMode, 0x05, encode: UInt16.init)
    }

    private func protectPictureReads() {
        modifiedDuringRefresh.formUnion([VCPCode.displayMode, VCPCode.colorPreset, VCPCode.brightness,
                                         VCPCode.contrast, VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain])
    }

    private func cancelScene() {
        sceneApplyTask?.cancel()
        pendingScene = nil
        activeSceneID = nil
    }

    private func cancelPictureChanges() {
        cancelScene()
        modeReadbackTask?.cancel()
        isChangingPicture = false
        for code in [VCPCode.brightness, VCPCode.contrast, VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain,
                     VCPCode.redBlackLevel, VCPCode.greenBlackLevel, VCPCode.blueBlackLevel] {
            controlWrites.removeValue(forKey: code)?.cancel()
        }
    }

    // Manual brightness cancels the scene tail, but the mode write and its range readback
    // must finish together before a percentage can be mapped to the new hardware scale.
    private func changePicture(mode: UInt8?, preset: UInt8?) {
        guard let ddcActor else { return }
        modeReadbackTask?.cancel()
        isChangingPicture = true
        protectPictureReads()
        writeFailure = nil
        modeReadbackTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.isChangingPicture = false
                    self.applyPendingChanges()
                }
            }
            for (code, target) in [(VCPCode.displayMode, mode), (VCPCode.colorPreset, preset)] {
                guard let target else { continue }
                guard !Task.isCancelled, !self.isHardwarePictureLocked else { return }
                do {
                    try await ddcActor.writeVCP(code, value: UInt16(target))
                } catch {
                    guard !Task.isCancelled else { return }
                    self.cancelScene()
                    self.recordWriteFailure(error, code: code)
                    await self.reconcilePictureModeReadback()
                    return
                }
                guard !Task.isCancelled else { return }
                if code == VCPCode.displayMode { self.displayMode = target }
                else { self.colorPreset = target }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled else { return }
            await self.reconcilePictureModeReadback()
        }
    }

    func reconcilePictureModeReadback() async {
        guard let ddcActor, !isHardwarePictureLocked else { return }
        let b = try? await ddcActor.readVCP(VCPCode.brightness)
        guard !Task.isCancelled, !isHardwarePictureLocked else { return }
        let c = try? await ddcActor.readVCP(VCPCode.contrast)
        guard !Task.isCancelled, !isHardwarePictureLocked else { return }
        updateBrightnessRange(b)
        updateContrastRange(c)
        if supportsHardwareBrightness {
            isReady = true
            fallbackReason = nil
        }
        reconcileDimming()
        for code in [VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain] {
            guard !Task.isCancelled, !isHardwarePictureLocked else { return }
            let value = try? await ddcActor.readVCP(code)
            guard !Task.isCancelled, !isHardwarePictureLocked else { return }
            updateRGB(code, value)
        }
    }

    public func triggerReset(_ resetCode: UInt8) {
        triggerResets([resetCode])
    }

    public func triggerResets(_ resetCodes: [UInt8]) {
        guard let ddcActor, !resetCodes.isEmpty, !isRetired, !isResetting, !isTogglingHDR else { return }
        cancelPictureChanges()
        isResetting = true
        writeFailure = nil
        pendingBrightnessPercent = nil
        pendingRelativeBrightnessPercentDelta = 0
        resetTask = Task { [weak self] in
            guard let self else { return }
            for (index, code) in resetCodes.enumerated() {
                guard !Task.isCancelled else { return }
                do {
                    try await ddcActor.writeVCP(code, value: 1)
                } catch {
                    self.recordWriteFailure(error, code: code)
                    break
                }
                if index + 1 < resetCodes.count {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self.isResetting = false
            self.invalidateExtendedRefreshCache()
            await self.refreshAll(includeCapabilities: false, includeExtended: true)
        }
    }

    func waitForPendingSceneApply() async {
        await sceneApplyTask?.value
    }

    func waitForPendingModeReadback() async {
        await modeReadbackTask?.value
    }

    func waitForControlWrites() async {
        for task in controlWrites.values { _ = await task.value }
        _ = await volumeTask?.value
    }

    public func applyScene(_ scene: ScenePreset) {
        guard !isRetired else { return }
        cancelScene()
        pendingRelativeBrightnessPercentDelta = 0
        pendingBrightnessPercent = nil
        syncLiveSystemBrightnessIfNeeded()
        guard hasCompletedInitialProbe, !isTogglingHDR, !needsSDRProbe, !isResetting else {
            pendingScene = scene
            return
        }
        activeSceneID = scene.id
        let mode = scene.displayMode.flatMap { value in
            displayModeOptions.contains { $0.value == value } ? value : nil
        }
        let preset = scene.colorPreset.flatMap { value in
            colorPresetOptions.contains { $0.value == value } ? value : nil
        }
        if !isHardwarePictureLocked && (mode != nil || preset != nil) {
            changePicture(mode: mode, preset: preset)
        }
        let readback = isChangingPicture ? modeReadbackTask : nil
        let revision = audioRevision
        let immediate = readback == nil && isHardwareBrightnessLocked
        if immediate, let b = scene.brightness { applyBrightness(b) }

        sceneApplyTask = Task { [weak self] in
            await readback?.value
            guard let self, !Task.isCancelled else { return }
            if !immediate, let b = scene.brightness {
                let target = Self.valueFromPercent(b, maxValue: self.effectiveMaxBrightness)
                if let write = self.applyBrightness(target), await !write.value {
                    if !Task.isCancelled { self.activeSceneID = nil }
                    return
                }
            }
            guard !Task.isCancelled else { return }
            if !self.isHardwarePictureLocked, self.supportsContrast, let c = scene.contrast {
                let target = Self.valueFromPercent(c, maxValue: self.maxContrast)
                let write = self.writeControl(VCPCode.contrast, \.contrast, target, encode: UInt16.init)
                guard await write?.value == true else {
                    if !Task.isCancelled { self.activeSceneID = nil }
                    return
                }
            }
            guard !Task.isCancelled, revision == self.audioRevision,
                  self.supportsHardwareAudioVolume, let vol = scene.audioVolume else { return }
            let target = Self.valueFromPercent(vol, maxValue: self.maxAudioVolume)
            let volume = self.applyVolume(target)
            if await volume?.value != true && !Task.isCancelled && revision == self.audioRevision {
                self.activeSceneID = nil
            }
        }
    }
}
