import Foundation
import AppKit
import Testing
import CoreAudio
@testable import LumaDialDDC
@testable import LumaDialDisplay

@Test("Capabilities parser decodes AOC U27U2DP Ultra string with trailing NUL/whitespace")
func testCapabilitiesParserOnAOCU27U2DP() {
    let raw = "(prot(monitor)type(lcd)model(U27U2DP)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 08 10 12 14(01 05 06 08 0B) 16 18 1A 52 60( 11 0F 15) 62 8D(01 02) AC AE B6 C0 C6 C8 C9 CA(01 02) CC(02 03 04 05 07 08 09 0A 0D 01 06 0B 12 14 16 1E) 86(02 05) D6(01 05) DC(00 0B 0C 0D 0E 0F 10) DF FF)mswhql(1)asset_eep(40)mccs_ver(2.2)) \0"
    let caps = CapabilitiesParser.parse(raw)

    #expect(caps.protocolName == "monitor")
    #expect(caps.displayType == "lcd")
    #expect(caps.modelName == "U27U2DP")
    #expect(caps.mccsVersion == "2.2")
    #expect(caps.supports(vcp: 0x10))
    #expect(caps.values(for: 0x60) == [0x11, 0x0F, 0x15])
    #expect(caps.values(for: 0x14) == [0x01, 0x05, 0x06, 0x08, 0x0B])
    #expect(caps.values(for: 0xDC) == [0x00, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10])
    #expect(caps.values(for: 0x86) == [0x02, 0x05])
}

@Test("Capabilities parser handles empty, truncated, and malformed input safely without crashing")
func testCapabilitiesParserMalformedInputSafety() {
    let empty = CapabilitiesParser.parse("")
    #expect(empty.modelName == nil)
    #expect(!empty.supports(vcp: 0x10))
    #expect(empty.values(for: 0x60).isEmpty)

    let unclosed = CapabilitiesParser.parse("(prot(monitor)vcp(10 12 60(0F 11")
    #expect(unclosed.protocolName == "monitor")

    let garbage = CapabilitiesParser.parse(")))(((vcp(ZZZZ 10(GG))model()")
    #expect(garbage.modelName == nil)
}

@Test("DDC/CI XOR checksums match verified hardware reply, request, and LG 0x50 alt address")
func testDDCChecksumVerification() {
    let reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x64]
    let chk = DDCChannel.computeChecksum(initial: 0x50, bytes: reply)
    #expect(chk == 0xA4)

    let req: [UInt8] = [0x82, 0x01, 0x10]
    let reqChk = DDCChannel.computeChecksum(initial: 0x6E ^ 0x51, bytes: req)
    #expect(reqChk == 0xAC)

    // LG 0xF4 alternate input write over dataAddress 0x50 (HDMI1 = 0x90)
    let lgPacket: [UInt8] = [0x84, 0x03, 0xF4, 0x00, 0x90]
    let lgChk = DDCChannel.computeChecksum(initial: 0x6E ^ 0x50, bytes: lgPacket)
    #expect(lgChk == (0x6E ^ 0x50 ^ 0x84 ^ 0x03 ^ 0xF4 ^ 0x00 ^ 0x90))

    // DDC/CI 0xE3 Capabilities reply chunk checksum (data = "(prot")
    let capsChunk: [UInt8] = [0x6E, 0x88, 0xE3, 0x00, 0x00, 0x28, 0x70, 0x72, 0x6F, 0x74]
    let capsChk = DDCChannel.computeChecksum(initial: 0x50, bytes: capsChunk)
    #expect(capsChk == capsChunk.reduce(0x50, ^))
}

@Test("Apple Silicon dispext pipeline names match between CoreDisplay and DCPAVServiceProxy")
func testPipelineExtraction() {
    let cgPath = "IOService:/AppleARMPE/arm-io@10F00000/AppleH16GFamilyIO/dispext0@84000000/IOMobileFramebufferShim"
    let avPath = "IOService:/AppleARMPE/arm-io@10F00000/AppleH16GFamilyIO/dcpext0@86E00000/AppleASCWrapV6/iop-dcpext0-nub/RTBuddy(DCPEXT0)/DCPEXT0Endpoint9/AFKDCPEXT0Endpoint9/AFKEPInterfaceServiceKextV2/dispext0:dcpav-service-epic:0/DCPAVServiceProxy"

    #expect(IOAVServiceHandle.extractPipelineName(from: cgPath) == "dispext0")
    #expect(IOAVServiceHandle.extractPipelineName(from: avPath) == "dispext0")
}

@Test("EDID PnP 3-letter vendor IDs decode accurately across major monitor brands")
func testPnPVendorDecoding() {
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x10AC) == "DEL")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x1E6D) == "GSM")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x4C2D) == "SAM")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x09D1) == "BNQ")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x05E3) == "AOC")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x410C) == "PHL")
    #expect(IOAVServiceHandle.decodePnPVendorCode(0x15C3) == "ENC")
}

@Test("Multi-brand monitor profiles match Dell, LG, Samsung, BenQ, and AOC U27U2DP")
func testMultiBrandProfileMatching() {
    let aoc = MonitorProfile.match(vendorID: 0x05E3, productID: 0x2703, edidName: "U27U2D", capabilitiesModel: "U27U2DP")
    #expect(aoc.id == "aoc-u27u2dp")
    #expect(aoc.brand == .aoc)
    #expect(aoc.friendlyName == "AOC U27U2DP Ultra")
    let aocCaps = CapabilitiesParser.parse("(vcp(60(11 0F 15)))")
    #expect(aoc.resolvedOptions(for: VCPCode.inputSource, capabilities: aocCaps).map(\.value) == [0x15, 0x0F, 0x11])

    let dell = MonitorProfile.match(vendorID: 0x10AC, productID: 0x4231, edidName: "DELL U2723QE", capabilitiesModel: nil)
    #expect(dell.brand == .dell)
    #expect(dell.inputSources[0x1B]?.title.contains("USB-C") == true)

    let lg = MonitorProfile.match(vendorID: 0x1E6D, productID: 0x5B55, edidName: "LG HDR 4K", capabilitiesModel: nil)
    #expect(lg.brand == .lg)
    #expect(lg.supportsLGAlternateInput == true)

    let samsung = MonitorProfile.match(vendorID: 0x4C2D, productID: 0x7051, edidName: "Odyssey G7", capabilitiesModel: nil)
    #expect(samsung.brand == .samsung)
    #expect(samsung.preferredTiming == .conservative)

    let benq = MonitorProfile.match(vendorID: 0x09D1, productID: 0x8021, edidName: "BenQ PD2725U", capabilitiesModel: nil)
    #expect(benq.brand == .benq)
    #expect(benq.inputSources[0x13]?.title.contains("USB-C") == true)
}

@Test("Cross-brand scene capability guard blocks AOC-specific mode codes on non-AOC displays")
func testCrossBrandSceneCapabilityGuard() {
    let aoc = MonitorProfile.aocU27U2DP
    #expect(aoc.isValueSupported(0x10, for: VCPCode.displayMode, capabilities: nil) == true)
    #expect(aoc.isValueSupported(0x0E, for: VCPCode.displayMode, capabilities: nil) == true)

    let dell = MonitorProfile.dellProfile
    #expect(dell.isValueSupported(0x10, for: VCPCode.displayMode, capabilities: nil) == false)
    #expect(dell.isValueSupported(0x0E, for: VCPCode.displayMode, capabilities: nil) == false)
    #expect(dell.isValueSupported(0x00, for: VCPCode.displayMode, capabilities: nil) == true)

    let dellCaps = CapabilitiesParser.parse("(vcp(DC(00 03 05)))")
    #expect(dell.isValueSupported(0x03, for: VCPCode.displayMode, capabilities: dellCaps) == true)
    #expect(dell.isValueSupported(0x08, for: VCPCode.displayMode, capabilities: dellCaps) == false)
}

@Test("Weighted IOAVService match score disambiguates dual identical monitors by pipeline and serial")
func testWeightedDisplayMatchScoring() {
    let monitorA = IOAVServiceDisplayAttributes(
        productName: "DELL U2723QE",
        manufacturerID: "DEL",
        productID: 0x4231,
        serialNumber: 1001,
        edidUUID: "AAAA-1111"
    )
    let monitorB = IOAVServiceDisplayAttributes(
        productName: "DELL U2723QE",
        manufacturerID: "DEL",
        productID: 0x4231,
        serialNumber: 2002,
        edidUUID: "BBBB-2222"
    )

    let scoreForA = IOAVServiceHandle.computeMatchScore(
        pipeline: "dispext1",
        vendorCode: "DEL",
        productID: 0x4231,
        serialNumber: 2002,
        edidName: "DELL U2723QE",
        edidUUID: "BBBB-2222",
        servicePipeline: "dispext0",
        serviceAttributes: monitorA
    )
    let scoreForB = IOAVServiceHandle.computeMatchScore(
        pipeline: "dispext1",
        vendorCode: "DEL",
        productID: 0x4231,
        serialNumber: 2002,
        edidName: "DELL U2723QE",
        edidUUID: "BBBB-2222",
        servicePipeline: "dispext1",
        serviceAttributes: monitorB
    )

    #expect(scoreForB > scoreForA)
    #expect(scoreForB == 35)
}

@Test("Brightness sync preserves relative delta offsets and scales non-100 max values safely")
func testBrightnessSyncDeltaAdjustment() {
    // Built-in moves +10% while external was manually set to 70% -> moves to 80% preserving +20% offset
    #expect(BrightnessSyncController.adjustedExternalBrightness(currentExternal: 70, builtInDelta: 10, externalMax: 100) == 80)
    #expect(BrightnessSyncController.adjustedExternalBrightness(currentExternal: 15, builtInDelta: -30, externalMax: 100) == 0)
    #expect(BrightnessSyncController.adjustedExternalBrightness(currentExternal: 95, builtInDelta: 20, externalMax: 100) == 100)
    // Non-100 external max (e.g. 0...255 range on some scalers)
    #expect(BrightnessSyncController.adjustedExternalBrightness(currentExternal: 100, builtInDelta: 10, externalMax: 255) == 126)
    // Guard against degenerate 0 max value
    #expect(BrightnessSyncController.adjustedExternalBrightness(currentExternal: 0, builtInDelta: 100, externalMax: 0) == 1)
}

@Test("Scene schedule classifies normal and overnight day/night windows accurately")
func testSceneAutomationScheduleWindows() {
    #expect(SceneAutomationController.currentPeriod(hour: 8, dayStartHour: 8, nightStartHour: 21) == .day)
    #expect(SceneAutomationController.currentPeriod(hour: 15, dayStartHour: 8, nightStartHour: 21) == .day)
    #expect(SceneAutomationController.currentPeriod(hour: 21, dayStartHour: 8, nightStartHour: 21) == .night)
    #expect(SceneAutomationController.currentPeriod(hour: 2, dayStartHour: 8, nightStartHour: 21) == .night)
    #expect(SceneAutomationController.currentPeriod(hour: 7, dayStartHour: 8, nightStartHour: 21) == .night)
    // Reversed / overnight day window (e.g. night shift: day starts at 20, night starts at 6)
    #expect(SceneAutomationController.currentPeriod(hour: 22, dayStartHour: 20, nightStartHour: 6) == .day)
    #expect(SceneAutomationController.currentPeriod(hour: 10, dayStartHour: 20, nightStartHour: 6) == .night)
}

@MainActor
@Test("Deleting a custom preset referenced by automation rules cleanly sanitizes orphaned UUIDs")
func testSceneAutomationSanitizesDeletedPresetReferences() {
    let suiteName = "com.lumadial.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let displayManager = DisplayManager()
    let store = ScenePresetStore(defaults: defaults)
    let prefs = AppPreferences(defaults: defaults)
    let automation = SceneAutomationController()
    automation.configure(displayManager: displayManager, presetStore: store, preferences: prefs)

    let custom = ScenePreset(name: "夜间修图", symbolName: "moon.stars", brightness: 40, contrast: 50, isBuiltIn: false)
    store.addPreset(custom)
    prefs.darkAppearancePresetID = custom.id
    prefs.nightScenePresetID = custom.id

    store.deletePreset(id: custom.id)
    automation.sanitizePresetReferences()

    let fallbackID = store.presets.first?.id
    #expect(prefs.darkAppearancePresetID == fallbackID)
    #expect(prefs.nightScenePresetID == fallbackID)
    automation.stop()
}

@Test("Audio output transport classification distinguishes external displays from built-in/Bluetooth")
func testAudioTransportClassification() {
    let dpAudio = DefaultAudioOutputInfo(
        deviceID: 1,
        name: "U27U2D",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )
    let hdmiAudio = DefaultAudioOutputInfo(
        deviceID: 2,
        name: "LG HDR 4K",
        transportType: kAudioDeviceTransportTypeHDMI,
        supportsNativeVolume: false
    )
    let airPods = DefaultAudioOutputInfo(
        deviceID: 3,
        name: "AirPods Pro",
        transportType: kAudioDeviceTransportTypeBluetooth,
        supportsNativeVolume: true
    )
    let speakers = DefaultAudioOutputInfo(
        deviceID: 4,
        name: "MacBook Pro Speakers",
        transportType: kAudioDeviceTransportTypeBuiltIn,
        supportsNativeVolume: true
    )

    #expect(dpAudio.isExternalDisplayTransport == true)
    #expect(hdmiAudio.isExternalDisplayTransport == true)
    #expect(airPods.isExternalDisplayTransport == false)
    #expect(speakers.isExternalDisplayTransport == false)
}

@Test("Media key interceptor passes system modifier shortcuts straight through to macOS")
func testMediaKeyModifierPassThrough() {
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([]) == true)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.shift, .option]) == true)

    // System shortcuts (Option+F1/F2 Displays settings, Command+F1 Mirroring, Option+F11 Sound settings) must pass through.
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.option]) == false)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.command]) == false)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.control]) == false)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.shift]) == false)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.command, .option]) == false)
    #expect(MediaKeyInterceptor.shouldInterceptModifiers([.command, .shift, .option]) == false)
}

@Test("External display percentage and media-key steps scale accurately for non-100 VCP max ranges")
func testNon100PercentageAndStepScaling() {
    #expect(ExternalDisplayController.percentage(value: 50, maxValue: 100) == 50)
    #expect(ExternalDisplayController.percentage(value: 180, maxValue: 255) == 71)
    #expect(ExternalDisplayController.percentage(value: 255, maxValue: 255) == 100)
    #expect(ExternalDisplayController.percentage(value: 500, maxValue: 1000) == 50)
    #expect(ExternalDisplayController.percentage(value: 999, maxValue: 100) == 100)
    #expect(ExternalDisplayController.percentage(value: -10, maxValue: 100) == 0)

    #expect(ExternalDisplayController.scaledStep(maxValue: 100, fine: false) == 6)
    #expect(ExternalDisplayController.scaledStep(maxValue: 100, fine: true) == 2)
    #expect(ExternalDisplayController.scaledStep(maxValue: 255, fine: false) == 15)
    #expect(ExternalDisplayController.scaledStep(maxValue: 255, fine: true) == 5)
    #expect(ExternalDisplayController.scaledStep(maxValue: 0, fine: true) == 1)

    // Scene percentage -> raw hardware value scaling across non-100 max ranges
    #expect(ExternalDisplayController.valueFromPercent(75, maxValue: 100) == 75)
    #expect(ExternalDisplayController.valueFromPercent(75, maxValue: 255) == 191)
    #expect(ExternalDisplayController.valueFromPercent(50, maxValue: 1000) == 500)
    #expect(ExternalDisplayController.valueFromPercent(120, maxValue: 255) == 255)
    #expect(ExternalDisplayController.valueFromPercent(-10, maxValue: 255) == 0)
}

@MainActor
@Test("Localization resolves system preferences and live-switches Chinese and English strings")
func testLocalizationResolutionAndLiveSwitching() {
    #expect(L10n.detectSystemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]) == .zhHans)
    #expect(L10n.detectSystemLanguage(preferredLanguages: ["zh-Hant-TW"]) == .zhHans)
    #expect(L10n.detectSystemLanguage(preferredLanguages: ["en-US", "zh-Hans-CN"]) == .en)
    #expect(L10n.detectSystemLanguage(preferredLanguages: ["ja-JP"]) == .en)
    #expect(L10n.detectSystemLanguage(preferredLanguages: ["de-DE"]) == .en)
    #expect(L10n.detectSystemLanguage(preferredLanguages: []) == .en)

    #expect(L10n.resolve(preference: .en, preferredLanguages: ["zh-Hans-CN"]) == .en)
    #expect(L10n.resolve(preference: .zhHans, preferredLanguages: ["en-US"]) == .zhHans)
    #expect(L10n.resolve(preference: .system, preferredLanguages: ["en-GB"]) == .en)

    let previousPref = LocalizationState.shared.preference
    defer { L10n.setLanguage(previousPref) }

    L10n.setLanguage(.en)
    #expect(L10n.ui("通用", en: "General") == "General")
    #expect(MonitorProfile.aocU27U2DP.displayModes[0x10]?.localizedTitle == "Reading")
    #expect(ScenePresetStore.defaultPresets.first?.localizedName == "Daylight")

    L10n.setLanguage(.zhHans)
    #expect(L10n.ui("通用", en: "General") == "通用")
    #expect(MonitorProfile.aocU27U2DP.displayModes[0x10]?.localizedTitle == "阅读")
    #expect(ScenePresetStore.defaultPresets.first?.localizedName == "日常")

    // Built-in preset saved under its English default name still switches cleanly back to Chinese,
    // while a genuinely renamed preset preserves the user's custom title.
    let editedBuiltIn = ScenePreset(name: "Daylight", symbolName: "sun.max", brightness: 80, isBuiltIn: true)
    #expect(editedBuiltIn.localizedName == "日常")
    let renamedBuiltIn = ScenePreset(name: "My Desk", symbolName: "sun.max", brightness: 80, isBuiltIn: true)
    #expect(renamedBuiltIn.localizedName == "My Desk")
}
