import CoreAudio
import Foundation
import Testing
@testable import LumaDialDDC
@testable import LumaDialDisplay

@Test("Identical monitors without distinguishing metadata must not inherit enumeration order")
func ambiguousChannels() {
    let displays = [1, 2].map {
        DisplayMatchCandidate(displayID: UInt32($0), pipeline: nil, vendorCode: "DEL",
                              productID: 42, serialNumber: 0, edidName: "Dell", edidUUID: nil)
    }
    let service = AVServiceMatchCandidate(pipelineName: nil, attributes: .init(productName: "Dell", manufacturerID: "DEL", productID: 42))
    #expect(DisplayManager.assignAVServices(displays: displays, services: [service]).isEmpty)
    #expect(DisplayManager.assignAVServices(displays: displays, services: [service, service]).isEmpty)
}

@MainActor
struct DisplayRegressionTests {
    private let env = MockSystemEnvironment()
    private let mock = MockDDCTransport(
        capabilities: CapabilitiesParser.parse("(vcp(10 12 14(01 05) 62 8D(01 02) 86(02 05) CA CC AE DC(00 0B)))"),
        vcpValues: [
            0x10: .init(code: 0x10, current: 200, max: 255),
            0x12: .init(code: 0x12, current: 60, max: 100),
            0x62: .init(code: 0x62, current: 25, max: 100),
            0x8D: .init(code: 0x8D, current: 2, max: 2),
            0x86: .init(code: 0x86, current: 2, max: 5),
            0xCA: .init(code: 0xCA, current: 2, max: 2),
            0xCC: .init(code: 0xCC, current: 2, max: 30),
            0xAE: .init(code: 0xAE, current: 6000, max: 65535),
            0xDC: .init(code: 0xDC, current: 11, max: 16)
        ]
    )

    private func display() -> ExternalDisplayController {
        ExternalDisplayController(displayID: 100, vendorID: 0x10AC, productID: 42, serialNumber: 9,
                                  edidName: "Monitor", resolutionText: "4K", pipelineName: nil,
                                  ddcTransport: mock, systemHooks: env.makeHooks())
    }

    @Test("A matching device name cannot override native volume or unrelated audio transports")
    func audioEligibility() async {
        let d = display()
        await d.refreshAll()
        for (transport, native) in [(kAudioDeviceTransportTypeHDMI, true), (kAudioDeviceTransportTypeBluetooth, false)] {
            let audio = DefaultAudioOutputInfo(deviceID: 1, name: "Monitor", transportType: transport, supportsNativeVolume: native)
            #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [d], audioOutput: audio) == nil)
        }
    }

    @Test("An absolute slider request before discovery uses the eventual hardware range")
    func initialSlider() async {
        let d = display()
        d.setBrightness(60)
        await d.refreshAll()
        #expect(d.brightness == 153)
        #expect(d.brightnessPercent == 60)
    }

    @Test("A scene requested before discovery waits for capabilities and hardware range")
    func initialScene() async {
        let d = display()
        d.applyScene(ScenePreset(name: "Desk", symbolName: "sun.max", brightness: 60, audioVolume: 75))
        await d.waitForPendingSceneApply()
        #expect(await mock.writeLog.isEmpty)
        await d.refreshAll()
        await d.waitForPendingSceneApply()
        #expect(d.brightness == 153)
        #expect(d.audioVolume == 75)
    }

    @Test("Brightness keys during HDR exit adjust the newly probed SDR value")
    func leavingHDR() async {
        env.isHDREnabled = true
        let d = display()
        await d.refreshAll()
        d.setHDREnabled(false)
        d.stepBrightness(up: true, fine: false)
        await d.finishHDRToggleTransition()
        #expect(d.brightness == 215)
    }

    @Test("Failed native writes and relative overlay survive rediscovery in the same HDR mode")
    func hdrRediscovery() async {
        env.isHDREnabled = true
        env.canChangeSystemBrightness = true
        env.systemBrightness = 60
        env.systemWriteSucceeds = false
        let first = display()
        await first.refreshAll()
        first.setBrightness(30)
        let second = display()
        second.restoreSoftwareDimmingSnapshot(first.softwareDimmingSnapshot)
        await second.refreshAll()
        #expect(second.effectiveBrightness == 30)
        #expect(env.softwareDimmingBrightness == 50)
    }

    @Test("Invalidating during an extended pass polls again after the mode change")
    func overlappingRefresh() async {
        let d = display()
        await mock.setOnReadVCP { [mock, weak d] code in
            if code == VCPCode.displayUsageTime {
                await mock.setOnReadVCP(nil)
                await mock.setVCPValue(0xAE, value: .init(code: 0xAE, current: 12000, max: 65535))
                await d?.invalidateExtendedRefreshCache()
                await d?.refreshIfStale(minInterval: 0, includeExtended: true)
            }
        }
        await d.refreshAll()
        #expect(d.refreshRateHz == 120)
    }

    @Test("An older DDC read cannot undo a newer slider request")
    func staleRead() async {
        let d = display()
        await d.refreshAll()
        await mock.setOnReadVCP { [weak d] code in
            if code == VCPCode.brightness { await d?.setBrightness(100) }
        }
        await d.refreshAll()
        #expect(d.brightness == 100)
    }

    @Test("An extended probe clears unavailable controls and telemetry")
    func lostFeatures() async {
        let d = display()
        await d.refreshAll()
        #expect(d.supportsScaling && d.supportsOSDLock && d.supportsOSDLanguage)
        for code: UInt8 in [0x86, 0xCA, 0xCC, 0xAE] { await mock.removeVCP(code) }
        await d.refreshAll()
        #expect(!d.supportsScaling)
        #expect(!d.supportsOSDLock)
        #expect(!d.supportsOSDLanguage)
        #expect(d.refreshRateHz == nil)
    }

    @Test("Impossible continuous ranges and reserved mute states cannot enable controls")
    func invalidResponses() async {
        let d = display()
        await mock.setVCPValue(0x10, value: .init(code: 0x10, current: 60, max: 0))
        await mock.setVCPValue(0x62, value: .init(code: 0x62, current: 255, max: 100))
        await mock.setVCPValue(0x8D, value: .init(code: 0x8D, current: 255, max: 2))
        await d.refreshAll()
        #expect(!d.supportsHardwareBrightness)
        #expect(!d.supportsHardwareAudio)
    }

    @Test("A mode change followed by manual brightness uses the new range and supersedes scene brightness")
    func manualDuringScene() async {
        let d = display()
        await d.refreshAll()
        await mock.setOnWriteVCP { [mock, weak d] code, _ in
            if code == VCPCode.displayMode {
                await mock.setVCPValue(0x10, value: .init(code: 0x10, current: 800, max: 1000))
                await d?.setBrightness(102)
            }
        }
        d.applyScene(ScenePreset(name: "Mode", symbolName: "sun.max", brightness: 80, displayMode: 0))
        await d.waitForPendingSceneApply()
        await d.waitForPendingModeReadback()
        #expect(d.brightness == 400)
        #expect(d.activeSceneID == nil)
    }

    @Test("A failed scene stops subsequent writes and restores the hardware state")
    func failedScene() async {
        let d = display()
        await d.refreshAll()
        await mock.failWrites([VCPCode.displayMode])
        d.applyScene(ScenePreset(name: "Test", symbolName: "sun.max", brightness: 25, displayMode: 0))
        await d.waitForPendingSceneApply()
        #expect(d.activeSceneID == nil)
        #expect(d.displayMode == 11)
        #expect(d.brightness == 200)
        #expect(await mock.writeLog.map(\.code) == [VCPCode.displayMode])
    }
}

extension DisplayRegressionTests {
    @Test("A rejected drag restores the confirmed value and reports the failed control")
    func failedControl() async {
        let d = display()
        await d.refreshAll()
        await mock.failWrites([VCPCode.brightness])
        d.setBrightness(121)
        d.setBrightness(122)
        await d.waitForControlWrites()
        #expect(d.brightness == 200)
        #expect(d.lastWriteError != nil)
        #expect(await mock.writeLog.map(\.value) == [122])
    }

    @Test("Dragging while I/O is busy only sends the latest follow-up")
    func coalescedDrag() async {
        let d = display()
        await d.refreshAll()
        await mock.setOnWriteVCP { [weak d] code, value in
            if code == VCPCode.brightness && value == 180 {
                await MainActor.run {
                    d?.setBrightness(164)
                    d?.setBrightness(150)
                }
            }
        }
        d.setBrightness(180)
        await d.waitForControlWrites()
        #expect(d.brightness == 150)
        #expect(await mock.writeLog.map(\.value) == [180, 150])
    }

    @Test("A retired controller cannot send a queued write, reset or recreate a dimming window")
    func retireController() async {
        let d = display()
        await d.refreshAll()
        d.setBrightness(120)
        d.retire()
        d.setStandby()
        d.triggerReset(VCPCode.restoreFactoryDefaults)
        env.isHDREnabled = true
        d.refreshSystemBrightness()
        d.setBrightness(20)
        await d.waitForControlWrites()
        #expect(await mock.writeLog.isEmpty)
        #expect(env.softwareDimmingBrightness == nil)
    }

    @Test("HDR entering during a scene cancels the remaining SDR writes")
    func sceneInterruptedByHDR() async {
        let d = display()
        await d.refreshAll()
        await mock.setOnWriteVCP { [weak d, env] code, _ in
            if code == VCPCode.displayMode {
                await MainActor.run {
                    env.isHDREnabled = true
                    d?.refreshSystemBrightness()
                }
            }
        }
        d.applyScene(ScenePreset(name: "Test", symbolName: "sun.max", brightness: 40, contrast: 45, colorPreset: 5, displayMode: 0))
        await d.waitForPendingSceneApply()
        #expect(await mock.writeLog.map(\.code) == [VCPCode.displayMode])
        #expect(d.activeSceneID == nil)
    }

    @Test("RGB gain uses the device scale and skips unavailable channels")
    func rgbScale() async {
        let d = display()
        await mock.setVCPValue(VCPCode.redGain, value: .init(code: VCPCode.redGain, current: 128, max: 255))
        await d.refreshAll()
        #expect(d.redGain == 50)
        d.setRedGain(80)
        d.setGreenGain(80)
        await d.waitForControlWrites()
        #expect(await mock.writeLog.map(\.code) == [VCPCode.redGain])
        #expect(await mock.writeLog.map(\.value) == [204])
    }

    @Test("A later manual volume wins over a pending scene")
    func manualAudio() async {
        let d = display()
        await d.refreshAll()
        d.applyScene(ScenePreset(name: "Test", symbolName: "sun.max", displayMode: 0, audioVolume: 80))
        d.setAudioVolume(10)
        await d.waitForPendingSceneApply()
        await d.waitForControlWrites()
        #expect(d.audioVolume == 10)
        #expect(await mock.writeLog.filter { $0.code == VCPCode.audioVolume }.map(\.value) == [10])
    }

    @Test("Failed volume writes never unmute a monitor at its previous volume")
    func failedVolume() async {
        let d = display()
        await mock.setVCPValue(0x8D, value: .init(code: 0x8D, current: 1, max: 2))
        await mock.failWrites([VCPCode.audioVolume])
        await d.refreshAll()
        d.applyScene(ScenePreset(name: "Test", symbolName: "sun.max", audioVolume: 5))
        await d.waitForPendingSceneApply()
        #expect(d.audioVolume == 25)
        #expect(d.isMuted)
        #expect(await mock.writeLog.map(\.code) == [VCPCode.audioVolume])
    }

    @Test("A reused CGDisplay ID with a different serial cannot inherit dimming")
    func changedIdentity() {
        let replacement = ExternalDisplayController(displayID: 100, vendorID: 0x10AC, productID: 42, serialNumber: 10,
                                                     edidName: "Monitor", resolutionText: "4K", pipelineName: nil,
                                                     ddcTransport: mock, systemHooks: env.makeHooks())
        #expect(!display().matchesIdentity(of: replacement))
    }
}

@Test("Capabilities packets require a matching offset, bounded length and checksum, including EOF")
func capabilitiesFraming() {
    var eof: [UInt8] = [0x6E, 0x83, 0xE3, 0, 12]
    eof.append(DDCChannel.computeChecksum(initial: 0x50, bytes: eof))
    #expect(DDCChannel.capabilitiesChunk(eof, offset: 12) == Data())
    #expect(DDCChannel.capabilitiesChunk(eof, offset: 11) == nil)
    eof[5] ^= 1
    #expect(DDCChannel.capabilitiesChunk(eof, offset: 12) == nil)
    #expect(DDCChannel.capabilitiesChunk([0x6E, 0xFF, 0xE3, 0, 0, 0], offset: 0) == nil)
    var packet: [UInt8] = [0x6E, 0x85, 0xE3, 0, 0, 40, 41]
    packet.append(DDCChannel.computeChecksum(initial: 0x50, bytes: packet))
    #expect(DDCChannel.capabilitiesChunk(packet, offset: 0) == Data([40, 41]))
    #expect(DDCChannel.isCompleteCapabilitiesString("(model(Panel)vcp(10 12)) \0"))
    #expect(!DDCChannel.isCompleteCapabilitiesString("(model(Panel)vcp(10 12)"))
}

extension DisplayRegressionTests {
    @Test("Hot-plug events during discovery coalesce, retire old controllers and notify automation once")
    func overlappingDiscovery() async {
        let manager = DisplayManager()
        let first = display()
        let second = display()
        var scans = 0
        var ready = 0
        manager.onExternalDisplaysReady = { ready += 1 }
        await mock.setOnReadVCP { [mock, weak manager] _ in
            await mock.setOnReadVCP(nil)
            await manager?.rediscoverDisplays()
            await manager?.rediscoverDisplays()
        }
        await manager.rediscoverDisplays {
            scans += 1
            return scans == 1 ? [first] : [second]
        }
        #expect(scans == 2)
        #expect(ready == 1)
        #expect(first.isRetired)
        #expect(manager.selectedDisplay === second)
        #expect(second.hasCompletedInitialProbe)
    }

    @Test("Manual volume increases unmute only after the last coalesced write succeeds")
    func manualVolumeUnmute() async {
        let d = display()
        await mock.setVCPValue(0x8D, value: .init(code: 0x8D, current: 1, max: 2))
        await d.refreshAll()
        d.setAudioVolume(31)
        d.setAudioVolume(37)
        await d.waitForControlWrites()
        #expect(d.audioVolume == 37)
        #expect(!d.isMuted)
        #expect(await mock.writeLog.map(\.code) == [VCPCode.audioVolume, VCPCode.audioMute])
        #expect(await mock.writeLog.map(\.value) == [37, 2])
    }
}

@MainActor
@Test("A limited monitor still applies brightness without sending unavailable scene commands")
func limitedScene() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(capabilities: CapabilitiesParser.parse("(vcp(10))"),
                                vcpValues: [0x10: .init(code: 0x10, current: 200, max: 255)])
    let display = ExternalDisplayController(displayID: 101, vendorID: 0x10AC, productID: 42, serialNumber: 7,
                                            edidName: "Panel", resolutionText: "4K", pipelineName: nil,
                                            ddcTransport: mock, systemHooks: env.makeHooks())
    await display.refreshAll()
    display.applyScene(ScenePresetStore.defaultPresets[0])
    await display.waitForPendingSceneApply()
    #expect(await mock.writeLog.map(\.code) == [VCPCode.brightness])
    #expect(display.brightness == 191)
}

@MainActor
@Test("applyScene syncs external SDR -> HDR transition before sending any SDR picture commands")
func sceneRespectsExternalHDRTransition() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = false
    let mock = MockDDCTransport(
        capabilities: CapabilitiesParser.parse("(vcp(10 12 DC(00 0B)))"),
        vcpValues: [
            0x10: .init(code: 0x10, current: 200, max: 255),
            0x12: .init(code: 0x12, current: 50, max: 100),
            0xDC: .init(code: 0xDC, current: 0x0B, max: 0x10)
        ]
    )
    let display = ExternalDisplayController(displayID: 102, vendorID: 0x10AC, productID: 42, serialNumber: 8,
                                            edidName: "Panel", resolutionText: "4K", pipelineName: nil,
                                            ddcTransport: mock, systemHooks: env.makeHooks())
    await display.refreshAll()

    // External SDR -> HDR switch before applyScene
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 90

    display.applyScene(ScenePreset(name: "Night", symbolName: "moon.stars", brightness: 45, contrast: 50, displayMode: 0x00))
    await display.waitForPendingSceneApply()

    #expect(await mock.writeLog.isEmpty)
    #expect(env.systemBrightness == 45)
}

@MainActor
@Test("WriteFailure localizes dynamically across live language switches and clears on recovery")
func writeFailureLocalizationAndClearing() async {
    let previousPref = LocalizationState.shared.preference
    defer { L10n.setLanguage(previousPref) }

    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(vcpValues: [0x10: .init(code: 0x10, current: 80, max: 100)])
    let display = ExternalDisplayController(displayID: 103, vendorID: 0x10AC, productID: 42, serialNumber: 9,
                                            edidName: "Panel", resolutionText: "4K", pipelineName: nil,
                                            ddcTransport: mock, systemHooks: env.makeHooks())
    await display.refreshAll()
    await mock.failWrites([VCPCode.brightness])

    L10n.setLanguage(.zhHans)
    display.setBrightness(60)
    await display.waitForControlWrites()
    #expect(display.lastWriteError?.contains("亮度") == true)

    // Live language switch updates the existing error text immediately
    L10n.setLanguage(.en)
    #expect(display.lastWriteError?.contains("Brightness") == true)

    // Clean refresh clears stale write failure
    await display.refreshAll()
    #expect(display.lastWriteError == nil)
}
