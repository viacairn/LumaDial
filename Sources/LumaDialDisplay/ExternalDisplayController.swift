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
    public let resolutionText: String
    public let pipelineName: String?
    /// False if the external monitor is attached through an adapter/dock without an Apple Silicon IOAVService DDC path.
    public let hasDDCChannel: Bool

    public enum DDCFallbackReason: Sendable, Equatable {
        case noChannel
        case noResponse
    }

    public private(set) var profile: MonitorProfile
    public private(set) var capabilities: DDCCapabilities?
    public private(set) var hasCompletedInitialProbe: Bool = false
    public private(set) var isReady: Bool = false
    public private(set) var isRefreshing: Bool = false
    public private(set) var isTogglingHDR: Bool = false
    public private(set) var lastRefreshDate: Date?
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

    // HDR & Dimming Mode
    public private(set) var supportsHDR: Bool = false
    public private(set) var isHDREnabled: Bool = false
    public var softwareBrightness: Int = 100

    /// True only when the monitor has no IOAVService channel OR failed to respond after initial DDC probing completed.
    public var isSoftwareDimmingOnly: Bool {
        !hasDDCChannel || (hasCompletedInitialProbe && !isReady)
    }

    /// True when hardware picture VCPs (`0x10`/`0x12`/`0x14`/`0xDC`) cannot be used and software dimming handles brightness.
    public var isHardwarePictureLocked: Bool {
        isHDREnabled || isSoftwareDimmingOnly
    }

    public var effectiveBrightness: Int {
        isHardwarePictureLocked ? softwareBrightness : brightness
    }

    public var effectiveMaxBrightness: Int {
        isHardwarePictureLocked ? 100 : maxBrightness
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
    public var displayMode: UInt8 = 0x00
    public var powerMode: UInt8 = 0x01

    // Read-only Hardware Info
    public private(set) var usageHours: Int?
    public private(set) var firmwareLevel: UInt16?
    public private(set) var mccsVersion: String?

    private let ddcActor: DDCDisplayActor?
    private var sceneApplyTask: Task<Void, Never>?
    private var modeReadbackTask: Task<Void, Never>?
    private var hdrRefreshTask: Task<Void, Never>?

    public var displayName: String {
        profile.friendlyName ?? capabilities?.modelName ?? edidName
    }

    public var subtitleText: String {
        var items: [String] = [resolutionText]
        if isSoftwareDimmingOnly {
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

    public var colorPresetOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly else { return [] }
        return profile.resolvedOptions(for: VCPCode.colorPreset, capabilities: capabilities)
    }

    public var displayModeOptions: [VCPOption] {
        guard !isSoftwareDimmingOnly else { return [] }
        return profile.resolvedOptions(for: VCPCode.displayMode, capabilities: capabilities)
    }

    public init(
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
        self.id = displayID
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.edidName = edidName
        self.resolutionText = resolutionText
        self.pipelineName = pipelineName
        self.hasDDCChannel = (avHandle != nil)

        let matchedProfile = MonitorProfile.match(
            vendorID: vendorID,
            productID: productID,
            edidName: edidName,
            capabilitiesModel: nil
        )
        self.profile = matchedProfile

        if let avHandle {
            let timing = forceConservativeTiming ? .conservative : matchedProfile.preferredTiming
            self.ddcActor = DDCDisplayActor(channel: DDCChannel(handle: avHandle, timing: timing))
        } else {
            self.ddcActor = nil
        }
    }

    public func applyTimingMode(forceConservative: Bool) {
        guard let ddcActor else { return }
        let targetTiming = forceConservative ? .conservative : profile.preferredTiming
        Task {
            await ddcActor.updateTiming(targetTiming)
        }
    }

    // MARK: - Initial Probe & Throttled Refresh

    /// Refreshes hardware VCP state only when the previous refresh is older than `minInterval` seconds,
    /// avoiding redundant full-bus I²C storms when the user toggles the menu bar panel rapidly.
    public func refreshIfStale(minInterval: TimeInterval = 10.0) async {
        guard !isRefreshing else { return }
        if let lastRefreshDate, Date().timeIntervalSince(lastRefreshDate) < minInterval {
            return
        }
        await refreshAll(includeCapabilities: false)
    }

    public func refreshAll(includeCapabilities: Bool = true) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        fallbackReason = nil
        defer {
            isRefreshing = false
            lastRefreshDate = Date()
        }

        let hdr = HDRController.status(for: id)
        supportsHDR = hdr.supportsHDR
        isHDREnabled = hdr.isHDREnabled

        guard let ddcActor else {
            isReady = false
            hasCompletedInitialProbe = true
            fallbackReason = .noChannel
            return
        }

        if includeCapabilities || capabilities == nil {
            if let caps = try? await ddcActor.readCapabilities() {
                capabilities = caps
                let updatedProfile = MonitorProfile.match(
                    vendorID: vendorID,
                    productID: productID,
                    edidName: edidName,
                    capabilitiesModel: caps.modelName
                )
                profile = updatedProfile
            }
        }

        var readSuccessCount = 0

        if let v = try? await ddcActor.readVCP(VCPCode.brightness) {
            brightness = Int(v.current)
            maxBrightness = max(1, Int(v.max))
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.contrast) {
            contrast = Int(v.current)
            maxContrast = max(1, Int(v.max))
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.audioVolume) {
            audioVolume = Int(v.current)
            maxAudioVolume = max(1, Int(v.max))
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.audioMute) {
            isMuted = (v.current == 0x01)
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.inputSource) {
            inputSource = UInt8(v.current & 0xFF)
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.colorPreset) {
            colorPreset = UInt8(v.current & 0xFF)
            readSuccessCount += 1
        }
        if let v = try? await ddcActor.readVCP(VCPCode.redGain) {
            redGain = Int(v.current)
        }
        if let v = try? await ddcActor.readVCP(VCPCode.greenGain) {
            greenGain = Int(v.current)
        }
        if let v = try? await ddcActor.readVCP(VCPCode.blueGain) {
            blueGain = Int(v.current)
        }
        if let v = try? await ddcActor.readVCP(VCPCode.displayMode) {
            displayMode = UInt8(v.current & 0xFF)
        }
        if let v = try? await ddcActor.readVCP(VCPCode.powerMode) {
            powerMode = UInt8(v.current & 0xFF)
        }

        // Static hardware metadata only needs to be queried during initial probe or capabilities refresh.
        if includeCapabilities || firmwareLevel == nil {
            if let v = try? await ddcActor.readVCP(VCPCode.displayUsageTime) {
                usageHours = Int(v.current)
            }
            if let v = try? await ddcActor.readVCP(VCPCode.firmwareLevel) {
                firmwareLevel = v.current
            }
            if let v = try? await ddcActor.readVCP(VCPCode.vcpVersion) {
                let major = (v.current >> 8) & 0xFF
                let minor = v.current & 0xFF
                mccsVersion = "\(major).\(minor)"
            }
        }

        isReady = readSuccessCount > 0
        hasCompletedInitialProbe = true
        if isReady && !isHDREnabled {
            softwareBrightness = 100
            SoftwareDimmingOverlay.shared.clear(for: id)
        }
        if !isReady {
            fallbackReason = .noResponse
        }
    }

    // MARK: - Controls

    public func setHDREnabled(_ enabled: Bool) {
        guard supportsHDR, !isTogglingHDR else { return }
        isTogglingHDR = true
        let ok = HDRController.setHDREnabled(enabled, for: id)
        if !ok {
            isTogglingHDR = false
            return
        }
        isHDREnabled = enabled
        if !enabled && !isSoftwareDimmingOnly {
            softwareBrightness = 100
            SoftwareDimmingOverlay.shared.clear(for: id)
        }
        hdrRefreshTask?.cancel()
        hdrRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            HDRController.invalidateCache()
            self.isTogglingHDR = false
            await self.refreshAll(includeCapabilities: false)
        }
    }

    public func setBrightness(_ value: Int) {
        sceneApplyTask?.cancel()
        if isHardwarePictureLocked {
            let clamped = min(max(0, value), 100)
            softwareBrightness = clamped
            activeSceneID = nil
            SoftwareDimmingOverlay.shared.setBrightness(clamped, for: id)
            return
        }

        guard let ddcActor else { return }
        let clamped = min(max(0, value), maxBrightness)
        brightness = clamped
        activeSceneID = nil
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.brightness, value: UInt16(clamped))
        }
    }

    public func setContrast(_ value: Int) {
        sceneApplyTask?.cancel()
        guard let ddcActor else { return }
        let clamped = min(max(0, value), maxContrast)
        contrast = clamped
        activeSceneID = nil
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.contrast, value: UInt16(clamped))
        }
    }

    public func setAudioVolume(_ value: Int) {
        guard let ddcActor else { return }
        let clamped = min(max(0, value), maxAudioVolume)
        audioVolume = clamped
        if clamped > 0 && isMuted {
            isMuted = false
            Task {
                await ddcActor.scheduleCoalescedWrite(VCPCode.audioMute, value: 0x02)
            }
        }
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.audioVolume, value: UInt16(clamped))
        }
    }

    public func toggleMute() {
        guard let ddcActor else { return }
        let previousMuted = isMuted
        let targetMuted = !previousMuted
        isMuted = targetMuted
        let codeValue: UInt16 = targetMuted ? 0x01 : 0x02
        Task {
            do {
                try await ddcActor.writeVCP(VCPCode.audioMute, value: codeValue)
            } catch {
                // Roll back optimistic state if the monitor rejected or dropped the mute write.
                if self.isMuted == targetMuted {
                    self.isMuted = previousMuted
                }
            }
        }
    }

    public func setInputSource(_ value: UInt8) {
        guard let ddcActor else { return }
        let previousSource = inputSource
        inputSource = value
        let useLGAlt = profile.supportsLGAlternateInput && (value >= 0x90)
        Task {
            do {
                if useLGAlt {
                    // LG alternate input switching: VCP 0xF4 over I²C address 0x50 (`m1ddc` input-alt, MIT).
                    try await ddcActor.writeVCP(
                        VCPCode.lgAlternateInputSource,
                        value: UInt16(value),
                        dataAddress: DDCChannel.ddcAlternateLGDataAddress
                    )
                } else {
                    try await ddcActor.writeVCP(VCPCode.inputSource, value: UInt16(value))
                }
            } catch {
                if self.inputSource == value {
                    self.inputSource = previousSource
                }
            }
        }
    }

    public func setColorPreset(_ value: UInt8) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        guard let ddcActor else { return }
        colorPreset = value
        activeSceneID = nil
        modeReadbackTask = Task { [weak self] in
            try? await ddcActor.writeVCP(VCPCode.colorPreset, value: UInt16(value))
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled else { return }
            if let r = try? await ddcActor.readVCP(VCPCode.redGain), !Task.isCancelled { self.redGain = Int(r.current) }
            if let g = try? await ddcActor.readVCP(VCPCode.greenGain), !Task.isCancelled { self.greenGain = Int(g.current) }
            if let b = try? await ddcActor.readVCP(VCPCode.blueGain), !Task.isCancelled { self.blueGain = Int(b.current) }
        }
    }

    public func setRedGain(_ value: Int) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        guard let ddcActor else { return }
        let clamped = min(max(0, value), 100)
        redGain = clamped
        colorPreset = 0x0B
        activeSceneID = nil
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.redGain, value: UInt16(clamped))
        }
    }

    public func setGreenGain(_ value: Int) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        guard let ddcActor else { return }
        let clamped = min(max(0, value), 100)
        greenGain = clamped
        colorPreset = 0x0B
        activeSceneID = nil
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.greenGain, value: UInt16(clamped))
        }
    }

    public func setBlueGain(_ value: Int) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        guard let ddcActor else { return }
        let clamped = min(max(0, value), 100)
        blueGain = clamped
        colorPreset = 0x0B
        activeSceneID = nil
        Task {
            await ddcActor.scheduleCoalescedWrite(VCPCode.blueGain, value: UInt16(clamped))
        }
    }

    public func setDisplayMode(_ value: UInt8) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        guard let ddcActor else { return }
        displayMode = value
        activeSceneID = nil
        modeReadbackTask = Task { [weak self] in
            try? await ddcActor.writeVCP(VCPCode.displayMode, value: UInt16(value))
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled else { return }
            if let b = try? await ddcActor.readVCP(VCPCode.brightness), !Task.isCancelled { self.brightness = Int(b.current) }
            if let c = try? await ddcActor.readVCP(VCPCode.contrast), !Task.isCancelled { self.contrast = Int(c.current) }
        }
    }

    public func setPowerOn() {
        guard let ddcActor else { return }
        let previousPower = powerMode
        powerMode = 0x01
        Task {
            do {
                try await ddcActor.writeVCP(VCPCode.powerMode, value: 0x01)
            } catch {
                if self.powerMode == 0x01 {
                    self.powerMode = previousPower
                }
            }
        }
    }

    public func setStandby() {
        guard let ddcActor else { return }
        let previousPower = powerMode
        powerMode = 0x05
        Task {
            do {
                try await ddcActor.writeVCP(VCPCode.powerMode, value: 0x05)
            } catch {
                if self.powerMode == 0x05 {
                    self.powerMode = previousPower
                }
            }
        }
    }

    public func triggerReset(_ resetCode: UInt8) {
        guard let ddcActor else { return }
        Task {
            try? await ddcActor.writeVCP(resetCode, value: 0x01)
            try? await Task.sleep(for: .milliseconds(500))
            await refreshAll(includeCapabilities: false)
        }
    }

    public func applyScene(_ scene: ScenePreset) {
        sceneApplyTask?.cancel()
        modeReadbackTask?.cancel()
        activeSceneID = scene.id
        if isHardwarePictureLocked {
            if let b = scene.brightness {
                softwareBrightness = min(max(0, b), 100)
                SoftwareDimmingOverlay.shared.setBrightness(softwareBrightness, for: id)
            }
            if !isSoftwareDimmingOnly, let vol = scene.audioVolume {
                setAudioVolume(vol)
            }
            return
        }

        guard let ddcActor else { return }
        let supportedMode: UInt8? = scene.displayMode.flatMap { mode in
            profile.isValueSupported(mode, for: VCPCode.displayMode, capabilities: capabilities) ? mode : nil
        }
        let supportedColor: UInt8? = scene.colorPreset.flatMap { cp in
            profile.isValueSupported(cp, for: VCPCode.colorPreset, capabilities: capabilities) ? cp : nil
        }

        let targetBrightness = scene.brightness.map { Self.valueFromPercent($0, maxValue: maxBrightness) }
        let targetContrast = scene.contrast.map { Self.valueFromPercent($0, maxValue: maxContrast) }
        let targetVolume = scene.audioVolume.map { Self.valueFromPercent($0, maxValue: maxAudioVolume) }

        if let mode = supportedMode { displayMode = mode }
        if let cp = supportedColor { colorPreset = cp }
        if let clamped = targetBrightness { brightness = clamped }
        if let clamped = targetContrast { contrast = clamped }
        if let clamped = targetVolume { audioVolume = clamped }

        sceneApplyTask = Task {
            if let mode = supportedMode {
                try? await ddcActor.writeVCP(VCPCode.displayMode, value: UInt16(mode))
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
            }
            if let cp = supportedColor {
                try? await ddcActor.writeVCP(VCPCode.colorPreset, value: UInt16(cp))
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
            }
            if let clamped = targetBrightness {
                guard !Task.isCancelled else { return }
                try? await ddcActor.writeVCP(VCPCode.brightness, value: UInt16(clamped))
            }
            if let clamped = targetContrast {
                guard !Task.isCancelled else { return }
                try? await ddcActor.writeVCP(VCPCode.contrast, value: UInt16(clamped))
            }
            if let clamped = targetVolume {
                guard !Task.isCancelled else { return }
                try? await ddcActor.writeVCP(VCPCode.audioVolume, value: UInt16(clamped))
            }
        }
    }
}
