//
//  DisplayManager.swift
//  LumaDialDisplay
//
//  Discovers external Apple Silicon displays, performs weighted CGDisplay <-> IOAVService binding,
//  and watches for Type-C / DP / HDMI hot-plug and wake events with safe lifecycle teardown.
//
//  Open-source reference (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — `Arm64DDC.swift`:
//    Weighted multi-attribute display-to-IOAVService matching and AirPlay/virtual display filtering.
//

import Foundation
import AppKit
import CoreGraphics
import LumaDialDDC

/// Discovers external Apple Silicon displays and watches for Type-C / DP / HDMI hot-plug and wake events.
@MainActor
@Observable
public final class DisplayManager {
    public let builtInDisplay = BuiltInDisplayController()
    public private(set) var displays: [ExternalDisplayController] = []
    public var selectedDisplayID: CGDirectDisplayID?
    public private(set) var isDiscovering: Bool = false
    public var forceConservativeTiming: Bool = false {
        didSet {
            for display in displays {
                display.applyTimingMode(forceConservative: forceConservativeTiming)
            }
        }
    }

    /// Invoked whenever the connected external display list changes (`true` when at least one external display is online).
    public var onDisplaysChanged: ((Bool) -> Void)?
    /// Invoked whenever newly attached external displays finish initial probing.
    public var onExternalDisplaysReady: (() -> Void)?

    private var wakeObserver: NSObjectProtocol?
    private var reconfigTask: Task<Void, Never>?
    private var isCallbackRegistered = false

    private nonisolated static let reconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, rawUserInfo in
        let interestingFlags: CGDisplayChangeSummaryFlags = [
            .addFlag,
            .removeFlag,
            .enabledFlag,
            .disabledFlag
        ]
        guard !flags.intersection(interestingFlags).isEmpty, let rawUserInfo else { return }
        let manager = Unmanaged<DisplayManager>.fromOpaque(rawUserInfo).takeUnretainedValue()
        Task { @MainActor in
            manager.scheduleRediscovery(delaySeconds: 1.5)
        }
    }

    public var selectedDisplay: ExternalDisplayController? {
        if let id = selectedDisplayID, let match = displays.first(where: { $0.id == id }) {
            return match
        }
        return displays.first
    }

    public init() {}

    isolated deinit {
        stopMonitoring()
    }

    public func startMonitoring() {
        registerDisplayReconfigurationCallback()
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleRediscovery(delaySeconds: 1.5)
                }
            }
        }
        Task {
            await rediscoverDisplays()
        }
    }

    public func stopMonitoring() {
        reconfigTask?.cancel()
        reconfigTask = nil

        if isCallbackRegistered {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigCallback, userInfo)
            isCallbackRegistered = false
        }

        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }

    public func scheduleRediscovery(delaySeconds: Double = 1.2) {
        reconfigTask?.cancel()
        reconfigTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            await self?.rediscoverDisplays()
        }
    }

    public func rediscoverDisplays() async {
        guard !isDiscovering else { return }
        isDiscovering = true
        defer { isDiscovering = false }

        HDRController.invalidateCache()
        builtInDisplay.refresh()

        let previousIDs = Set(displays.map(\.id))

        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 0 else {
            SoftwareDimmingOverlay.shared.clearAll()
            displays = []
            selectedDisplayID = nil
            onDisplaysChanged?(false)
            return
        }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)

        let externalIDs = ids.filter { CGDisplayIsBuiltin($0) == 0 }
        let avServices = IOAVServiceHandle.discoverExternalServices()

        var remainingServices = avServices
        var discovered: [ExternalDisplayController] = []

        for displayID in externalIDs {
            let vendor = CGDisplayVendorNumber(displayID)
            let model = CGDisplayModelNumber(displayID)
            let serial = CGDisplaySerialNumber(displayID)
            let info = IOAVServiceHandle.coreDisplayInfo(for: displayID)

            let edidName = extractDisplayName(from: info) ?? L10n.tr("外接显示器", en: "External Display")
            let ioLocation = info?["IODisplayLocation"] as? String ?? ""
            let edidUUID = info?["EDID UUID"] as? String

            // Skip virtual, AirPlay, and Sidecar screens (reference: MonitorControl Arm64DDC guardrails, MIT).
            if isVirtualOrWirelessDisplay(edidName: edidName, ioLocation: ioLocation, vendorID: vendor) {
                continue
            }

            let pipeline = IOAVServiceHandle.extractPipelineName(from: ioLocation)
            let vendorCode = IOAVServiceHandle.decodePnPVendorCode(vendor)
            let resolution = formatResolution(for: displayID)

            let matchedHandle: IOAVServiceHandle?
            if let matchedIndex = matchBestAVServiceIndex(
                pipeline: pipeline,
                vendorCode: vendorCode,
                productID: model,
                serialNumber: serial,
                edidName: edidName,
                edidUUID: edidUUID,
                in: remainingServices
            ) {
                matchedHandle = remainingServices.remove(at: matchedIndex)
            } else {
                // Keep non-DDC external display controllable via Software Dimming fallback instead of dropping it.
                matchedHandle = nil
            }

            let controller = ExternalDisplayController(
                displayID: displayID,
                vendorID: vendor,
                productID: model,
                serialNumber: serial,
                edidName: edidName,
                resolutionText: resolution,
                pipelineName: pipeline ?? matchedHandle?.pipelineName,
                avHandle: matchedHandle,
                forceConservativeTiming: forceConservativeTiming
            )
            discovered.append(controller)
        }

        let currentIDs = Set(discovered.map(\.id))
        for removedID in previousIDs.subtracting(currentIDs) {
            SoftwareDimmingOverlay.shared.clear(for: removedID)
        }
        let addedAnyNewDisplay = !currentIDs.subtracting(previousIDs).isEmpty

        displays = discovered
        if let current = selectedDisplayID, discovered.contains(where: { $0.id == current }) {
            selectedDisplayID = current
        } else {
            selectedDisplayID = discovered.first?.id
        }

        onDisplaysChanged?(!discovered.isEmpty)

        for display in discovered {
            await display.refreshAll(includeCapabilities: true)
        }

        if addedAnyNewDisplay && !discovered.isEmpty {
            onExternalDisplaysReady?()
        }
    }

    /// Weighted multi-attribute matcher adapted from MonitorControl's `Arm64DDC.swift` (MIT License).
    private func matchBestAVServiceIndex(
        pipeline: String?,
        vendorCode: String?,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        edidUUID: String?,
        in services: [IOAVServiceHandle]
    ) -> Int? {
        guard !services.isEmpty else { return nil }

        var bestIndex: Int?
        var bestScore = 0

        for (idx, service) in services.enumerated() {
            let score = IOAVServiceHandle.computeMatchScore(
                pipeline: pipeline,
                vendorCode: vendorCode,
                productID: productID,
                serialNumber: serialNumber,
                edidName: edidName,
                edidUUID: edidUUID,
                service: service
            )
            if score > bestScore {
                bestScore = score
                bestIndex = idx
            }
        }

        if let bestIndex, bestScore > 0 {
            return bestIndex
        }
        // Only fall back to index 0 when exactly one unmatched external IOAVService remains.
        return services.count == 1 ? 0 : nil
    }

    private func isVirtualOrWirelessDisplay(edidName: String, ioLocation: String, vendorID: UInt32) -> Bool {
        let upperName = edidName.uppercased()
        let upperLoc = ioLocation.uppercased()
        if upperLoc.contains("AIRPLAY") || upperLoc.contains("VIRTUAL") || upperLoc.contains("SIDECAR") {
            return true
        }
        if upperName.contains("SIDECAR") || upperName.contains("AIRPLAY") || upperName.contains("VIRTUAL") {
            return true
        }
        // Apple virtual displays report vendor 0x0610 with no physical IOAVService path.
        if vendorID == 0x0610 && upperName.contains("IPAD") {
            return true
        }
        return false
    }

    private func extractDisplayName(from info: [String: Any]?) -> String? {
        guard let names = info?["DisplayProductName"] as? [String: String] else { return nil }
        if L10n.current == .en {
            return names["en_US"] ?? names["zh_CN"] ?? names.values.first
        }
        return names["zh_CN"] ?? names["en_US"] ?? names.values.first
    }

    private func formatResolution(for displayID: CGDirectDisplayID) -> String {
        guard let mode = CGDisplayCopyDisplayMode(displayID) else {
            return L10n.tr("外接屏", en: "External")
        }
        let pw = mode.pixelWidth
        let ph = mode.pixelHeight
        if pw >= 3840 && ph >= 2160 {
            return "4K"
        } else if pw >= 2560 && ph >= 1440 {
            return "2K"
        }
        return "\(pw)×\(ph)"
    }

    private func registerDisplayReconfigurationCallback() {
        guard !isCallbackRegistered else { return }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(Self.reconfigCallback, userInfo)
        isCallbackRegistered = true
    }
}
