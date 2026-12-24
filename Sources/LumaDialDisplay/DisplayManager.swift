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

/// Pure identity descriptor for a discovered CoreGraphics external display used during IOAVService matching.
public struct DisplayMatchCandidate: Sendable, Equatable {
    public let displayID: CGDirectDisplayID
    public let pipeline: String?
    public let vendorCode: String?
    public let productID: UInt32
    public let serialNumber: UInt32
    public let edidName: String
    public let edidUUID: String?

    public init(
        displayID: CGDirectDisplayID,
        pipeline: String?,
        vendorCode: String?,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        edidUUID: String?
    ) {
        self.displayID = displayID
        self.pipeline = pipeline
        self.vendorCode = vendorCode
        self.productID = productID
        self.serialNumber = serialNumber
        self.edidName = edidName
        self.edidUUID = edidUUID
    }
}

/// Pure identity descriptor for a discovered Apple Silicon IOAVService channel.
public struct AVServiceMatchCandidate: Sendable, Equatable {
    public let pipelineName: String?
    public let attributes: IOAVServiceDisplayAttributes

    public init(pipelineName: String?, attributes: IOAVServiceDisplayAttributes) {
        self.pipelineName = pipelineName
        self.attributes = attributes
    }
}

/// Discovers external Apple Silicon displays and watches for Type-C / DP / HDMI hot-plug and wake events.
@MainActor
@Observable
public final class DisplayManager {
    public let builtInDisplay = BuiltInDisplayController()
    public private(set) var displays: [ExternalDisplayController] = []
    public var selectedDisplayID: CGDirectDisplayID?
    public private(set) var isDiscovering: Bool = false
    public private(set) var discoveryFailed = false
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
    private var rediscoveryRequested = false
    private var reconfigTask: Task<Void, Never>?
    private var builtInModeRefreshTask: Task<Void, Never>?
    private var externalModeRefreshTasks: [CGDirectDisplayID: Task<Void, Never>] = [:]
    private var isCallbackRegistered = false

    private nonisolated static let reconfigCallback: CGDisplayReconfigurationCallBack = { displayID, flags, rawUserInfo in
        guard let rawUserInfo, !flags.contains(.beginConfigurationFlag) else { return }
        let topologyFlags: CGDisplayChangeSummaryFlags = [
            .addFlag,
            .removeFlag,
            .enabledFlag,
            .disabledFlag
        ]
        if !flags.intersection(topologyFlags).isEmpty {
            let manager = Unmanaged<DisplayManager>.fromOpaque(rawUserInfo).takeUnretainedValue()
            Task { @MainActor in
                guard manager.isCallbackRegistered else { return }
                manager.scheduleRediscovery(delaySeconds: 1.5)
            }
        } else if flags.contains(.setModeFlag) {
            let manager = Unmanaged<DisplayManager>.fromOpaque(rawUserInfo).takeUnretainedValue()
            Task { @MainActor in
                guard manager.isCallbackRegistered else { return }
                manager.handleDisplayModeChange(for: displayID)
            }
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
                    guard self?.wakeObserver != nil else { return }
                    self?.scheduleRediscovery(delaySeconds: 1.5)
                }
            }
        }
        scheduleRediscovery(delaySeconds: 0)
    }

    public func stopMonitoring() {
        rediscoveryRequested = false
        for display in displays { display.retire() }
        reconfigTask?.cancel()
        reconfigTask = nil
        builtInModeRefreshTask?.cancel()
        builtInModeRefreshTask = nil
        for task in externalModeRefreshTasks.values {
            task.cancel()
        }
        externalModeRefreshTasks.removeAll()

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

    /// Handles CoreGraphics `.setModeFlag` notifications for both built-in (scaled resolution)
    /// and external (HDR ↔ SDR / resolution / refresh rate) displays without triggering full topology rediscovery.
    public func handleDisplayModeChange(for displayID: CGDirectDisplayID, delayMilliseconds: Int = 150) {
        if CGDisplayIsBuiltin(displayID) != 0 || displayID == builtInDisplay.displayID {
            scheduleBuiltInRefresh(delayMilliseconds: delayMilliseconds)
            return
        }
        guard let external = displays.first(where: { $0.id == displayID }) else { return }
        external.updateResolutionText(formatResolution(for: displayID))
        external.invalidateExtendedRefreshCache()
        external.refreshSystemBrightness()
        externalModeRefreshTasks[displayID]?.cancel()
        externalModeRefreshTasks[displayID] = Task { @MainActor [weak self, weak external] in
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            }
            guard let external, !Task.isCancelled else { return }
            if let self {
                external.updateResolutionText(self.formatResolution(for: displayID))
            }
            await external.refreshIfStale(minInterval: 0.0, includeExtended: true)
            if !Task.isCancelled { self?.externalModeRefreshTasks.removeValue(forKey: displayID) }
        }
    }

    public func scheduleBuiltInRefresh(delayMilliseconds: Int = 150) {
        builtInModeRefreshTask?.cancel()
        builtInModeRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard let self, !Task.isCancelled else { return }
            self.builtInDisplay.refresh()
        }
    }

    public func scheduleRediscovery(delaySeconds: Double = 1.2) {
        reconfigTask?.cancel()
        reconfigTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            self?.reconfigTask = nil
            await self?.rediscoverDisplays()
        }
    }

    public func rediscoverDisplays() async {
        await rediscoverDisplays(using: discoverExternalDisplays)
    }

    func rediscoverDisplays(using discover: () -> [ExternalDisplayController]) async {
        if isDiscovering {
            rediscoveryRequested = true
            return
        }
        isDiscovering = true
        defer { isDiscovering = false }
        let initial = displays
        repeat {
            rediscoveryRequested = false
            for task in externalModeRefreshTasks.values { task.cancel() }
            externalModeRefreshTasks.removeAll()
            let previous = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0) })
            for display in displays { display.retire() }

            let discovered = discover()
            var retainedIDs = Set<CGDirectDisplayID>()
            for controller in discovered {
                if let old = previous[controller.id], controller.matchesIdentity(of: old) {
                    retainedIDs.insert(controller.id)
                    controller.restoreSoftwareDimmingSnapshot(old.softwareDimmingSnapshot)
                }
            }
            for removedID in Set(previous.keys).subtracting(retainedIDs) {
                SoftwareDimmingOverlay.shared.clear(for: removedID)
            }

            displays = discovered
            if !discovered.contains(where: { $0.id == selectedDisplayID }) {
                selectedDisplayID = discovered.first?.id
            }
            onDisplaysChanged?(!discovered.isEmpty)
            for display in discovered {
                if rediscoveryRequested || display.isRetired { break }
                await display.refreshAll(includeCapabilities: true)
            }
        } while rediscoveryRequested

        // A hot-plug during probing can cause multiple passes for the same newly attached screen.
        let added = displays.contains { current in
            !initial.contains { current.matchesIdentity(of: $0) }
        }
        if added && displays.allSatisfy({ !$0.isRetired }) { onExternalDisplaysReady?() }
    }

    static func onlineDisplayIDs() -> [CGDirectDisplayID]? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
        return Array(ids.prefix(Int(count)))
    }

    private func discoverExternalDisplays() -> [ExternalDisplayController] {
        HDRController.invalidateCache()
        builtInDisplay.refresh()
        guard let ids = Self.onlineDisplayIDs() else {
            // Retire the prior topology rather than writing to a display we cannot verify.
            discoveryFailed = true
            SoftwareDimmingOverlay.shared.clearAll()
            return []
        }
        discoveryFailed = false
        let externalIDs = ids.filter { CGDisplayIsBuiltin($0) == 0 }
        let avServices = IOAVServiceHandle.discoverExternalServices()

        struct PendingExternalDisplay {
            let candidate: DisplayMatchCandidate
            let vendor: UInt32
            let model: UInt32
            let serial: UInt32
            let resolution: String
        }

        var pendingDisplays: [PendingExternalDisplay] = []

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

            let candidate = DisplayMatchCandidate(
                displayID: displayID,
                pipeline: pipeline,
                vendorCode: vendorCode,
                productID: model,
                serialNumber: serial,
                edidName: edidName,
                edidUUID: edidUUID
            )
            pendingDisplays.append(PendingExternalDisplay(
                candidate: candidate,
                vendor: vendor,
                model: model,
                serial: serial,
                resolution: resolution
            ))
        }

        let serviceCandidates = avServices.map {
            AVServiceMatchCandidate(pipelineName: $0.pipelineName, attributes: $0.attributes)
        }
        let serviceAssignments = Self.assignAVServices(
            displays: pendingDisplays.map(\.candidate),
            services: serviceCandidates
        )

        var discovered: [ExternalDisplayController] = []
        for (idx, item) in pendingDisplays.enumerated() {
            let matchedHandle = serviceAssignments[idx].map { avServices[$0] }
            let controller = ExternalDisplayController(
                displayID: item.candidate.displayID,
                vendorID: item.vendor,
                productID: item.model,
                serialNumber: item.serial,
                edidName: item.candidate.edidName,
                resolutionText: item.resolution,
                pipelineName: item.candidate.pipeline ?? matchedHandle?.pipelineName,
                avHandle: matchedHandle,
                forceConservativeTiming: forceConservativeTiming
            )
            discovered.append(controller)
        }
        return discovered
    }

    /// Detects explicit hardware identity conflicts between a CGDisplay and an IOAVService channel
    /// so a non-DDC display can never steal another monitor's IOAVService handle via fallback matching.
    public nonisolated static func hasExplicitIdentityConflict(
        display: DisplayMatchCandidate,
        service: AVServiceMatchCandidate
    ) -> Bool {
        if let dPipe = display.pipeline, !dPipe.isEmpty,
           let sPipe = service.pipelineName, !sPipe.isEmpty,
           dPipe.caseInsensitiveCompare(sPipe) != .orderedSame {
            return true
        }
        if let dUUID = display.edidUUID, !dUUID.isEmpty,
           let sUUID = service.attributes.edidUUID, !sUUID.isEmpty,
           dUUID.caseInsensitiveCompare(sUUID) != .orderedSame {
            return true
        }
        if let dVendor = display.vendorCode, !dVendor.isEmpty,
           let sVendor = service.attributes.manufacturerID, !sVendor.isEmpty,
           dVendor.caseInsensitiveCompare(sVendor) != .orderedSame {
            return true
        }
        if display.productID != 0,
           let sProduct = service.attributes.productID, sProduct != 0,
           display.productID != sProduct {
            return true
        }
        if display.serialNumber != 0,
           let sSerial = service.attributes.serialNumber, sSerial != 0,
           display.serialNumber != sSerial {
            return true
        }
        return false
    }

    /// Two-phase global bipartite matcher between external displays and Apple Silicon IOAVService handles.
    /// Phase 1 assigns highest-scoring non-conflicting pairs globally across all displays.
    /// Phase 2 permits a zero-score fallback ONLY when exactly one display and one service remain with zero identity conflicts.
    public nonisolated static func assignAVServices(
        displays: [DisplayMatchCandidate],
        services: [AVServiceMatchCandidate]
    ) -> [Int: Int] {
        guard !displays.isEmpty, !services.isEmpty else { return [:] }

        struct ScoredEdge {
            let displayIndex: Int
            let serviceIndex: Int
            let score: Int
        }

        var edges: [ScoredEdge] = []
        for (dIdx, display) in displays.enumerated() {
            for (sIdx, service) in services.enumerated() {
                guard !hasExplicitIdentityConflict(display: display, service: service) else {
                    continue
                }
                let score = IOAVServiceHandle.computeMatchScore(
                    pipeline: display.pipeline,
                    vendorCode: display.vendorCode,
                    productID: display.productID,
                    serialNumber: display.serialNumber,
                    edidName: display.edidName,
                    edidUUID: display.edidUUID,
                    servicePipeline: service.pipelineName,
                    serviceAttributes: service.attributes
                )
                if score > 0 {
                    edges.append(ScoredEdge(displayIndex: dIdx, serviceIndex: sIdx, score: score))
                }
            }
        }

        var assignments: [Int: Int] = [:]
        var usedServices = Set<Int>()
        // Resolve only mutually unique best matches. A tie is not evidence of physical identity.
        while !edges.isEmpty {
            let matches = edges.filter { candidate in
                !edges.contains { other in
                    let sameDisplay = other.displayIndex == candidate.displayIndex
                    let sameService = other.serviceIndex == candidate.serviceIndex
                    return sameDisplay != sameService && other.score >= candidate.score
                }
            }
            guard !matches.isEmpty else { break }
            for edge in matches {
                assignments[edge.displayIndex] = edge.serviceIndex
                usedServices.insert(edge.serviceIndex)
            }
            edges.removeAll { assignments[$0.displayIndex] != nil || usedServices.contains($0.serviceIndex) }
        }

        let unmatchedDisplays = displays.indices.filter { assignments[$0] == nil }
        let unmatchedServices = services.indices.filter { !usedServices.contains($0) }
        if unmatchedDisplays.count == 1, unmatchedServices.count == 1 {
            let dIdx = unmatchedDisplays[0]
            let sIdx = unmatchedServices[0]
            if !hasExplicitIdentityConflict(display: displays[dIdx], service: services[sIdx]) {
                assignments[dIdx] = sIdx
            }
        }

        return assignments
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
        isCallbackRegistered = CGDisplayRegisterReconfigurationCallback(Self.reconfigCallback, userInfo) == .success
    }
}
