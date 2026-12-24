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
    #expect(aoc.supportsRGBBlackLevel == true)
    let aocCaps = CapabilitiesParser.parse("(vcp(60(11 0F 15) 86(02 05) CC(02 0D)))")
    #expect(aoc.resolvedOptions(for: VCPCode.inputSource, capabilities: aocCaps).map(\.value) == [0x15, 0x0F, 0x11])
    #expect(aoc.resolvedOptions(for: VCPCode.displayScaling, capabilities: aocCaps).map(\.value) == [0x02, 0x05])
    #expect(aoc.resolvedOptions(for: VCPCode.osdLanguage, capabilities: aocCaps).map(\.value) == [0x02, 0x0D])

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

@Test("Built-in HiDPI mode filter preserves native notch aspect ratios, deduplicates, and keeps active mode")
func testBuiltInHiDPIScaledModeSelection() {
    let raw: [BuiltInScaledModeOption] = [
        .init(width: 1024, height: 640, pixelWidth: 2048, pixelHeight: 1280, refreshRate: 60),
        .init(width: 1024, height: 666, pixelWidth: 2048, pixelHeight: 1332, refreshRate: 60),
        .init(width: 1280, height: 800, pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60),
        .init(width: 1280, height: 832, pixelWidth: 2560, pixelHeight: 1664, refreshRate: 60),
        .init(width: 1470, height: 956, pixelWidth: 2940, pixelHeight: 1912, refreshRate: 60),
        .init(width: 1470, height: 956, pixelWidth: 2940, pixelHeight: 1912, refreshRate: 120),
        .init(width: 1710, height: 1112, pixelWidth: 3420, pixelHeight: 2224, refreshRate: 60)
    ]

    let nativeOnly = BuiltInDisplayController.selectNativeHiDPIModes(from: raw, activeModeID: "1470x956")
    #expect(nativeOnly.map(\.id) == ["1024x666", "1280x832", "1470x956", "1710x1112"])
    #expect(nativeOnly.first(where: { $0.id == "1470x956" })?.refreshRate == 120)

    // If the user is currently in a 16:10 letterboxed mode, always retain it in the picker
    let withLetterboxedActive = BuiltInDisplayController.selectNativeHiDPIModes(from: raw, activeModeID: "1280x800")
    #expect(withLetterboxedActive.map(\.id).contains("1280x800"))
}

@Test("External refresh throttle separates extended Settings reads and bypasses on external HDR transitions")
func testExternalRefreshThrottleLogic() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let t3 = t0.addingTimeInterval(3)
    let t12 = t0.addingTimeInterval(12)

    // Initial refresh always runs
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t0,
        lastRefreshDate: nil,
        lastExtendedRefreshDate: nil,
        minInterval: 10,
        includeExtended: false,
        currentHDR: true,
        lastRefreshedInHDR: nil
    ) == true)

    // Menu bar refresh within 10s is throttled when HDR did not change
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t3,
        lastRefreshDate: t0,
        lastExtendedRefreshDate: nil,
        minInterval: 10,
        includeExtended: false,
        currentHDR: true,
        lastRefreshedInHDR: true
    ) == false)

    // Opening Settings (includeExtended: true) right after a menu bar refresh MUST still run
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t3,
        lastRefreshDate: t0,
        lastExtendedRefreshDate: nil,
        minInterval: 10,
        includeExtended: true,
        currentHDR: true,
        lastRefreshedInHDR: true
    ) == true)

    // Opening Settings again within 10s of an extended refresh is throttled
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t3,
        lastRefreshDate: t0,
        lastExtendedRefreshDate: t0,
        minInterval: 10,
        includeExtended: true,
        currentHDR: true,
        lastRefreshedInHDR: true
    ) == false)

    // External HDR -> SDR toggle in System Settings bypasses throttle immediately
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t3,
        lastRefreshDate: t0,
        lastExtendedRefreshDate: t0,
        minInterval: 10,
        includeExtended: false,
        currentHDR: false,
        lastRefreshedInHDR: true
    ) == true)

    // Stale (>10s) refresh runs normally
    #expect(ExternalDisplayController.shouldRunRefresh(
        now: t12,
        lastRefreshDate: t0,
        lastExtendedRefreshDate: t0,
        minInterval: 10,
        includeExtended: true,
        currentHDR: true,
        lastRefreshedInHDR: true
    ) == true)
}

@Test("MCCS 2.2a OSD language (0xCC), scaling (0x86), and OSD lock (0xCA) high/low byte codec match spec")
func testMCCS22aLanguageScalingAndOSDLockCodec() {
    // VCP 0xCC OSD Language spec alignment
    #expect(MonitorProfile.standardOSDLanguages[0x0C]?.enTitle == "Türkçe")
    #expect(MonitorProfile.standardOSDLanguages[0x16]?.enTitle == "Suomi")
    #expect(MonitorProfile.standardOSDLanguages[0x1E]?.enTitle == "Polski")

    // VCP 0x86 Display Scaling spec alignment
    #expect(MonitorProfile.standardScalingModes[0x01]?.enTitle == "1:1 (No Scaling)")
    #expect(MonitorProfile.standardScalingModes[0x02]?.enTitle == "Max Aspect")
    #expect(MonitorProfile.standardScalingModes[0x05]?.enTitle == "Max Vertical Stretch")
    #expect(MonitorProfile.aocU27U2DP.scalingModes[0x05]?.enTitle == "Max Vertical Stretch")

    // VCP 0xCA OSD Lock high-byte (power button) & low-byte (OSD state) decoding
    let aocUnlocked = ExternalDisplayController.decodeOSDControl(0x0002)
    #expect(aocUnlocked == .init(supportsHostControl: true, isLocked: false, powerButtonByte: 0x00))

    let highByteLocked = ExternalDisplayController.decodeOSDControl(0x0201)
    #expect(highByteLocked == .init(supportsHostControl: true, isLocked: true, powerButtonByte: 0x02))

    let altLocked = ExternalDisplayController.decodeOSDControl(0x0103)
    #expect(altLocked == .init(supportsHostControl: true, isLocked: true, powerButtonByte: 0x01))

    let unsupported = ExternalDisplayController.decodeOSDControl(0x0200)
    #expect(unsupported == .init(supportsHostControl: false, isLocked: false, powerButtonByte: 0x02))

    let invalidSentinel = ExternalDisplayController.decodeOSDControl(0x02FF)
    #expect(invalidSentinel == .init(supportsHostControl: false, isLocked: false, powerButtonByte: 0x02))

    // VCP 0xAE Vertical Frequency invalid sentinels (0x0000 and 0xFFFF)
    #expect(ExternalDisplayController.decodeVerticalFrequencyHz(5999) == 59.99)
    #expect(ExternalDisplayController.decodeVerticalFrequencyHz(0x0000) == nil)
    #expect(ExternalDisplayController.decodeVerticalFrequencyHz(0xFFFF) == nil)

    // Encoding must preserve the high byte (SH) power-button state
    #expect(ExternalDisplayController.encodeOSDControl(locked: true, powerButtonByte: 0x02) == 0x0201)
    #expect(ExternalDisplayController.encodeOSDControl(locked: false, powerButtonByte: 0x02) == 0x0202)
    #expect(ExternalDisplayController.encodeOSDControl(locked: true, powerButtonByte: 0x00) == 0x0001)
}

// MARK: - Controller-Level Simulated Hardware Regression Tests

actor MockDDCTransport: DDCDisplayTransport {
    var capabilities: DDCCapabilities?
    var vcpValues: [UInt8: VCPValue] = [:]
    var readDelayNanoseconds: UInt64 = 0
    var onReadVCP: (@Sendable (UInt8) async -> Void)?
    var onWriteVCP: (@Sendable (UInt8, UInt16) async -> Void)?
    private(set) var readLog: [UInt8] = []
    private(set) var writeLog: [(code: UInt8, value: UInt16)] = []

    init(
        capabilities: DDCCapabilities? = nil,
        vcpValues: [UInt8: VCPValue] = [:],
        readDelayNanoseconds: UInt64 = 0,
        onReadVCP: (@Sendable (UInt8) async -> Void)? = nil,
        onWriteVCP: (@Sendable (UInt8, UInt16) async -> Void)? = nil
    ) {
        self.capabilities = capabilities
        self.vcpValues = vcpValues
        self.readDelayNanoseconds = readDelayNanoseconds
        self.onReadVCP = onReadVCP
        self.onWriteVCP = onWriteVCP
    }

    func updateTiming(_ timing: DDCTimingProfile) async {}

    var failedWrites: Set<UInt8> = []

    func failWrites(_ codes: Set<UInt8>) {
        failedWrites = codes
    }

    func setOnReadVCP(_ handler: (@Sendable (UInt8) async -> Void)?) {
        onReadVCP = handler
    }

    func removeVCP(_ code: UInt8) {
        vcpValues.removeValue(forKey: code)
    }

    func setVCPValue(_ code: UInt8, value: VCPValue) {
        vcpValues[code] = value
    }

    func setOnWriteVCP(_ handler: (@Sendable (UInt8, UInt16) async -> Void)?) {
        onWriteVCP = handler
    }

    func readCapabilities() async throws -> DDCCapabilities {
        if readDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: readDelayNanoseconds)
        }
        guard let capabilities else { throw DDCError.invalidReply }
        return capabilities
    }

    func readVCP(_ code: UInt8) async throws -> VCPValue {
        readLog.append(code)
        if let onReadVCP {
            await onReadVCP(code)
        }
        if readDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: readDelayNanoseconds)
        }
        guard let val = vcpValues[code] else { throw DDCError.unsupportedVCP(code) }
        return val
    }

    func writeVCP(_ code: UInt8, value: UInt16, dataAddress: UInt32) async throws {
        writeLog.append((code, value))
        if failedWrites.contains(code) { throw DDCError.i2cWriteFailed(-1) }
        if let onWriteVCP {
            await onWriteVCP(code, value)
        }
    }
}

@MainActor
final class MockSystemEnvironment {
    var supportsHDR = true
    var isHDREnabled = false
    var canChangeSystemBrightness = false
    var systemBrightness = 50
    var systemWriteSucceeds = true
    var softwareDimmingBrightness: Int?

    func makeHooks() -> ExternalDisplaySystemHooks {
        ExternalDisplaySystemHooks(
            invalidateHDRCache: {},
            hdrStatus: { [weak self] _ in
                guard let self else { return .init(supportsHDR: false, isHDREnabled: false) }
                return .init(supportsHDR: self.supportsHDR, isHDREnabled: self.isHDREnabled)
            },
            setHDREnabled: { [weak self] enabled, _ in
                self?.isHDREnabled = enabled
                return true
            },
            canChangeSystemBrightness: { [weak self] _ in
                self?.canChangeSystemBrightness ?? false
            },
            getSystemBrightness: { [weak self] _ in
                self?.systemBrightness
            },
            setSystemBrightness: { [weak self] percent, _ in
                guard let self else { return false }
                guard self.systemWriteSucceeds else { return false }
                self.systemBrightness = percent
                return true
            },
            setSoftwareDimming: { [weak self] percent, _ in
                self?.softwareDimmingBrightness = percent
            },
            clearSoftwareDimming: { [weak self] _ in
                self?.softwareDimmingBrightness = nil
            }
        )
    }
}

@MainActor
@Test("HDR -> SDR switch during an extended refresh immediately re-probes SDR brightness and max scale")
func testControllerHDRToSDRMidRefreshReprobesBrightness() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 85

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 50, max: 100),
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 200, max: 255)
        ],
        onReadVCP: { code in
            // Simulate HDR turning off mid-poll after the first core read
            if code == VCPCode.audioVolume {
                await MainActor.run {
                    env.isHDREnabled = false
                    env.canChangeSystemBrightness = false
                }
            }
        }
    )

    let controller = ExternalDisplayController(
        displayID: 42,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 1,
        edidName: "Mock Monitor",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: true)

    #expect(controller.isHDREnabled == false)
    #expect(controller.supportsHardwareBrightness == true)
    #expect(controller.brightness == 200)
    #expect(controller.maxBrightness == 255)
    #expect(controller.effectiveBrightness == 200)
    #expect(controller.effectiveMaxBrightness == 255)
}

@MainActor
@Test("Failed native brightness write never darkens on Brightness Up, scales dimming below ceiling, and survives panel reopen")
func testControllerFailedNativeBrightnessWriteActivatesFallback() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 42
    env.systemWriteSucceeds = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.inputSource: VCPValue(code: VCPCode.inputSource, current: 0x15, max: 0x15)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 43,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 2,
        edidName: "Mock HDR",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    #expect(controller.usesSystemBrightness == true)
    #expect(controller.systemBrightness == 42)

    // 1. Brightness Up (42% -> 48%) fails natively: MUST NOT darken screen with overlay; preserves 42%.
    controller.setBrightness(48)
    #expect(controller.systemBrightness == 42)
    #expect(controller.usesSystemBrightness == false)
    #expect(controller.effectiveBrightness == 42)
    #expect(env.softwareDimmingBrightness == nil)

    // 2. Brightness Down (42% -> 25%) activates relative software dimming (25/42 = 60% overlay).
    controller.setBrightness(25)
    #expect(controller.usesSoftwareDimmingOverlay == true)
    #expect(controller.effectiveBrightness == 25)
    #expect(env.softwareDimmingBrightness == 60)

    // 3. Reopening the menu bar (refreshSystemBrightness with read still returning 42%) MUST NOT cancel fallback!
    controller.refreshSystemBrightness()
    #expect(controller.usesSystemBrightness == false)
    #expect(controller.usesSoftwareDimmingOverlay == true)
    #expect(controller.effectiveBrightness == 25)
    #expect(env.softwareDimmingBrightness == 60)

    // 4. Same ceiling-safe fallback through applyScene
    let scene = ScenePreset(name: "Night", symbolName: "moon.stars", brightness: 21, isBuiltIn: false)
    controller.applyScene(scene)
    #expect(controller.effectiveBrightness == 21)
    #expect(env.softwareDimmingBrightness == 50)

    // 5. Once native writes genuinely recover, fallback clears and native control resumes cleanly.
    env.systemWriteSucceeds = true
    controller.setBrightness(68)
    #expect(controller.usesSystemBrightness == true)
    #expect(controller.systemBrightness == 68)
    #expect(controller.effectiveBrightness == 68)
    #expect(env.softwareDimmingBrightness == nil)
}

@MainActor
@Test("Pending extended refresh runs even when lightweight HDR pass returns zero core responses")
func testControllerPendingExtendedRefreshNotDiscardedOnEmptyLightweightPass() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 80

    let caps = CapabilitiesParser.parse("(vcp(CA(01 02) AE))")
    let mock = MockDDCTransport(
        capabilities: caps,
        vcpValues: [
            // Only extended VCPs respond during HDR; core VCPs and metadata do not respond
            VCPCode.osdControl: VCPValue(code: VCPCode.osdControl, current: 0x0201, max: 0x0202),
            VCPCode.verticalFrequency: VCPValue(code: VCPCode.verticalFrequency, current: 6000, max: 0xFFFF)
        ],
        readDelayNanoseconds: 20_000_000
    )

    let controller = ExternalDisplayController(
        displayID: 44,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 3,
        edidName: "Mock Extended Only",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    // Pre-populate capabilities so lightweight pass has no capability read success either
    await controller.refreshAll(includeCapabilities: true, includeExtended: false)

    let lightweightTask = Task {
        await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    }
    try? await Task.sleep(nanoseconds: 10_000_000)
    await controller.refreshIfStale(minInterval: 10.0, includeExtended: true)
    await lightweightTask.value

    #expect(controller.supportsOSDLock == true)
    #expect(controller.osdLocked == true)
    #expect(controller.refreshRateHz == 60.0)
    #expect(controller.isReady == true)
}

@MainActor
@Test("Metadata-only 0xDF response does not block native or software brightness fallback in SDR")
func testControllerMetadataOnlyResponseKeepsBrightnessFallbackActive() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = false
    env.isHDREnabled = false
    env.canChangeSystemBrightness = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 45,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 4,
        edidName: "Mock Metadata Only",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)

    #expect(controller.isReady == true)
    #expect(controller.supportsHardwareBrightness == false)
    #expect(controller.isHardwareBrightnessLocked == true)
    #expect(controller.usesSoftwareDimmingOverlay == true)

    controller.setBrightness(60)
    #expect(env.softwareDimmingBrightness == 60)

    // When native DisplayServices brightness IS available, metadata-only DDC still permits native brightness
    env.canChangeSystemBrightness = true
    env.systemBrightness = 72
    controller.refreshSystemBrightness()
    #expect(controller.usesSystemBrightness == true)
    #expect(controller.effectiveBrightness == 72)
}

@MainActor
@Test("Invalid MCCS 2.2a sentinels 0x02FF (0xCA) and 0xFFFF (0xAE) do not expose bogus OSD or refresh telemetry")
func testControllerRejectsInvalidMCCSSentinelResponses() async {
    let env = MockSystemEnvironment()
    let caps = CapabilitiesParser.parse("(vcp(10 CA(01 02) AE))")
    let mock = MockDDCTransport(
        capabilities: caps,
        vcpValues: [
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 80, max: 100),
            VCPCode.osdControl: VCPValue(code: VCPCode.osdControl, current: 0x02FF, max: 0x02FF),
            VCPCode.verticalFrequency: VCPValue(code: VCPCode.verticalFrequency, current: 0xFFFF, max: 0xFFFF)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 46,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 5,
        edidName: "Mock Invalid Sentinels",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: true, includeExtended: true)

    #expect(controller.supportsOSDLock == false)
    #expect(controller.refreshRateHz == nil)
    #expect(controller.supportsHardwareBrightness == true)
}

@MainActor
@Test("Picture mode readback reconciles maxBrightness, supportsHardwareBrightness, and clears software dimming")
func testControllerPictureModeReadbackReconcilesBrightnessCapability() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(
        vcpValues: [
            // Initially brightness 0x10 is locked/unsupported (e.g. sRGB mode), only metadata responds
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 47,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 6,
        edidName: "Mock Picture Mode",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    #expect(controller.supportsHardwareBrightness == false)
    #expect(controller.usesSoftwareDimmingOverlay == true)
    controller.setBrightness(40)
    #expect(env.softwareDimmingBrightness == 40)

    // Switch to adjustable mode where 0x10 now reports 200/255
    await mock.setVCPValue(VCPCode.brightness, value: VCPValue(code: VCPCode.brightness, current: 200, max: 255))
    await mock.setVCPValue(VCPCode.contrast, value: VCPValue(code: VCPCode.contrast, current: 75, max: 100))

    controller.setDisplayMode(0x00)
    await controller.reconcilePictureModeReadback()

    #expect(controller.brightness == 200)
    #expect(controller.maxBrightness == 255)
    #expect(controller.supportsHardwareBrightness == true)
    #expect(controller.usesSoftwareDimmingOverlay == false)
    #expect(controller.effectiveBrightness == 200)
    #expect(controller.effectiveMaxBrightness == 255)
    #expect(env.softwareDimmingBrightness == nil)
}

@MainActor
@Test("External SDR -> HDR transition routes brightness keys to native DisplayServices instead of DDC 0x10")
func testControllerExternalSDRToHDRSwitchesMediaKeyPath() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = false
    env.canChangeSystemBrightness = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 200, max: 255)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 48,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 7,
        edidName: "Mock HDR Key Route",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    #expect(controller.isHDREnabled == false)
    #expect(controller.usesSystemBrightness == false)

    // External SDR -> HDR switch in macOS System Settings
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 60

    // MediaKeyInterceptor brightness-key flow calls syncLiveSystemBrightnessIfNeeded before stepping
    controller.syncLiveSystemBrightnessIfNeeded()
    let step = ExternalDisplayController.scaledStep(maxValue: controller.effectiveMaxBrightness, fine: false)
    controller.setBrightness(min(controller.effectiveBrightness + step, controller.effectiveMaxBrightness))

    #expect(controller.isHDREnabled == true)
    #expect(controller.usesSystemBrightness == true)
    #expect(env.systemBrightness == 66)
    let writes = await mock.writeLog
    #expect(!writes.contains(where: { $0.code == VCPCode.brightness }))
}

@MainActor
@Test("Metadata-only monitor without audio VCPs is excluded from volume key interception")
func testMetadataOnlyMonitorDoesNotCaptureVolumeKeys() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 49,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 8,
        edidName: "U27U2D",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)

    let dpAudio = DefaultAudioOutputInfo(
        deviceID: 1,
        name: "U27U2D",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )

    #expect(controller.isReady == true)
    #expect(controller.supportsHardwareAudioVolume == false)
    #expect(controller.supportsHardwareAudioMute == false)
    #expect(controller.supportsHardwareAudio == false)
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [controller], audioOutput: dpAudio) == nil)

    // Once audio volume VCP 0x62 responds, routing matches cleanly
    await mock.setVCPValue(VCPCode.audioVolume, value: VCPValue(code: VCPCode.audioVolume, current: 40, max: 100))
    await controller.refreshAll(includeCapabilities: false, includeExtended: false)

    #expect(controller.supportsHardwareAudioVolume == true)
    #expect(controller.supportsHardwareAudio == true)
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [controller], audioOutput: dpAudio)?.id == controller.id)
}

@MainActor
@Test("Multi-monitor volume routing never redirects an unsupported active output monitor to another monitor")
func testMultiMonitorVolumeRoutingDoesNotControlWrongMonitor() async {
    let env = MockSystemEnvironment()
    let officeMock = MockDDCTransport(
        vcpValues: [
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )
    let studioMock = MockDDCTransport(
        vcpValues: [
            VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 50, max: 100)
        ]
    )

    let office = ExternalDisplayController(
        displayID: 50,
        vendorID: 0x10AC,
        productID: 0x1001,
        serialNumber: 10,
        edidName: "Office",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: officeMock,
        systemHooks: env.makeHooks()
    )
    let studio = ExternalDisplayController(
        displayID: 51,
        vendorID: 0x10AC,
        productID: 0x1002,
        serialNumber: 11,
        edidName: "Studio",
        resolutionText: "4K",
        pipelineName: "dispext1",
        ddcTransport: studioMock,
        systemHooks: env.makeHooks()
    )

    await office.refreshAll(includeCapabilities: false, includeExtended: false)
    await studio.refreshAll(includeCapabilities: false, includeExtended: false)

    let officeOutput = DefaultAudioOutputInfo(
        deviceID: 10,
        name: "Office",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )
    let studioOutput = DefaultAudioOutputInfo(
        deviceID: 11,
        name: "Studio",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )

    // Office is the active audio output without DDC audio -> MUST return nil, never Studio!
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [office, studio], audioOutput: officeOutput) == nil)
    // Studio is the active audio output with DDC audio -> matches Studio cleanly
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [office, studio], audioOutput: studioOutput)?.id == studio.id)
}

@MainActor
@Test("External hardware ceiling increase reconciles fallback overlay so Brightness Up never darkens")
func testFallbackOverlayReconcilesOnExternalCeilingChange() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 42
    env.systemWriteSucceeds = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.inputSource: VCPValue(code: VCPCode.inputSource, current: 0x15, max: 0x15)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 52,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 12,
        edidName: "Mock Ceiling",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)

    // 1. Initial fallback: 42% hardware, target 25% -> 60% overlay
    controller.setBrightness(25)
    #expect(env.softwareDimmingBrightness == 60)

    // 2. External brightness changes to 84% -> refresh immediately reconciles overlay to 30% (25/84)
    env.systemBrightness = 84
    controller.refreshSystemBrightness()
    #expect(controller.effectiveBrightness == 25)
    #expect(env.softwareDimmingBrightness == 30)

    // 3. Brightness Up (25% -> 31%) raises overlay monotonically from 30% to 37% (never darkens)
    controller.setBrightness(31)
    #expect(controller.effectiveBrightness == 31)
    #expect(env.softwareDimmingBrightness == 37)
}

@MainActor
@Test("Scene preset switching from locked to adjustable picture mode reconciles brightness scale before writing")
func testApplySceneReconcilesPictureModeBeforeBrightnessWrite() async {
    let env = MockSystemEnvironment()
    let caps = CapabilitiesParser.parse("(vcp(10 12 DC(00 0B)))")
    let mock = MockDDCTransport(
        capabilities: caps,
        vcpValues: [
            // Start in locked mode where 0x10 fails
            VCPCode.displayMode: VCPValue(code: VCPCode.displayMode, current: 0x0B, max: 0x10),
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )
    await mock.setOnWriteVCP { [weak mock] code, value in
        // Switching to mode 0x00 unlocks hardware brightness (default 200/255)
        if code == VCPCode.displayMode && value == 0x00 {
            await mock?.setVCPValue(VCPCode.brightness, value: VCPValue(code: VCPCode.brightness, current: 200, max: 255))
            await mock?.setVCPValue(VCPCode.contrast, value: VCPValue(code: VCPCode.contrast, current: 50, max: 100))
        }
    }

    let controller = ExternalDisplayController(
        displayID: 53,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 13,
        edidName: "Mock Scene Mode",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: true, includeExtended: false)
    #expect(controller.supportsHardwareBrightness == false)
    #expect(controller.usesSoftwareDimmingOverlay == true)

    let scene = ScenePreset(
        name: "Standard 50",
        symbolName: "sun.max",
        brightness: 50,
        contrast: 60,
        displayMode: 0x00,
        isBuiltIn: false
    )
    controller.applyScene(scene)
    await controller.waitForPendingSceneApply()

    // Mode reconciled to max 255, software overlay cleared, and 50% of 255 (= 128) written to hardware!
    #expect(controller.supportsHardwareBrightness == true)
    #expect(controller.maxBrightness == 255)
    #expect(controller.usesSoftwareDimmingOverlay == false)
    #expect(env.softwareDimmingBrightness == nil)
    #expect(controller.brightness == 128)
    let writes = await mock.writeLog
    #expect(writes.contains(where: { $0.code == VCPCode.displayMode && $0.value == 0x00 }))
    #expect(writes.contains(where: { $0.code == VCPCode.brightness && $0.value == 128 }))
    #expect(writes.contains(where: { $0.code == VCPCode.contrast && $0.value == 60 }))
}

@MainActor
@Test("Volume-only monitor ignores toggleMute and never writes VCP 0x8D or disables slider state")
func testVolumeOnlyMonitorGuardsUnsupportedMute() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 50, max: 100)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 54,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 14,
        edidName: "Mock Volume Only",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    #expect(controller.supportsHardwareAudioVolume == true)
    #expect(controller.supportsHardwareAudioMute == false)

    controller.toggleMute()
    #expect(controller.isMuted == false)
    let writes = await mock.writeLog
    #expect(!writes.contains(where: { $0.code == VCPCode.audioMute }))
}

@MainActor
@Test("In-app HDR toggle resets native brightness failure latch so next HDR session can use native brightness")
func testInAppHDRToggleResetsNativeFailureLatch() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 42
    env.systemWriteSucceeds = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.inputSource: VCPValue(code: VCPCode.inputSource, current: 0x15, max: 0x15),
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 70, max: 100)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 55,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 15,
        edidName: "Mock HDR Latch",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    controller.setBrightness(25)
    #expect(controller.usesSystemBrightness == false)
    #expect(env.softwareDimmingBrightness == 60)

    // Toggle HDR off via LumaDial, then re-enable HDR via LumaDial with native writes healthy
    controller.setHDREnabled(false)
    env.canChangeSystemBrightness = false
    env.systemWriteSucceeds = true
    await controller.refreshAll(includeCapabilities: false, includeExtended: false)

    env.isHDREnabled = true
    env.canChangeSystemBrightness = true
    env.systemBrightness = 80
    controller.refreshSystemBrightness()
    #expect(controller.usesSystemBrightness == true)
    #expect(controller.effectiveBrightness == 80)
    #expect(env.softwareDimmingBrightness == nil)
}

@MainActor
@Test("Scene preset changing colorPreset out of sRGB reconciles unlocked hardware brightness and unmutes non-zero audio")
func testApplySceneColorPresetReconcilesBrightnessAndUnmutes() async {
    let env = MockSystemEnvironment()
    let caps = CapabilitiesParser.parse("(vcp(10 12 14(01 05) 62 8D(01 02)))")
    let mock = MockDDCTransport(
        capabilities: caps,
        vcpValues: [
            VCPCode.colorPreset: VCPValue(code: VCPCode.colorPreset, current: 0x01, max: 0x0B),
            VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 30, max: 100),
            VCPCode.audioMute: VCPValue(code: VCPCode.audioMute, current: 0x01, max: 0x02),
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )
    await mock.setOnWriteVCP { [weak mock] code, value in
        if code == VCPCode.colorPreset && value == 0x05 {
            await mock?.setVCPValue(VCPCode.brightness, value: VCPValue(code: VCPCode.brightness, current: 180, max: 255))
            await mock?.setVCPValue(VCPCode.contrast, value: VCPValue(code: VCPCode.contrast, current: 50, max: 100))
        }
    }

    let controller = ExternalDisplayController(
        displayID: 56,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 16,
        edidName: "Mock Color Preset",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: true, includeExtended: false)
    #expect(controller.supportsHardwareBrightness == false)
    #expect(controller.isMuted == true)

    let scene = ScenePreset(
        name: "Warm Desk",
        symbolName: "sun.max",
        brightness: 50,
        contrast: 60,
        colorPreset: 0x05,
        audioVolume: 40,
        isBuiltIn: false
    )
    controller.applyScene(scene)
    await controller.waitForPendingSceneApply()

    #expect(controller.supportsHardwareBrightness == true)
    #expect(controller.maxBrightness == 255)
    #expect(controller.brightness == 128)
    #expect(controller.isMuted == false)
    #expect(env.softwareDimmingBrightness == nil)
    let writes = await mock.writeLog
    #expect(writes.contains(where: { $0.code == VCPCode.colorPreset && $0.value == 0x05 }))
    #expect(writes.contains(where: { $0.code == VCPCode.brightness && $0.value == 128 }))
    #expect(writes.contains(where: { $0.code == VCPCode.audioMute && $0.value == 0x02 }))
    #expect(writes.contains(where: { $0.code == VCPCode.audioVolume && $0.value == 40 }))
}

@Test("Global bipartite IOAVService matching prevents non-DDC monitor from stealing another display's channel")
func testGlobalIOAVServiceMatchingPreventsWrongMonitorBinding() {
    let aoc = DisplayMatchCandidate(
        displayID: 100,
        pipeline: "dispext0",
        vendorCode: "AOC",
        productID: 0x2703,
        serialNumber: 1111,
        edidName: "U27U2D",
        edidUUID: "UUID-AOC"
    )
    let dell = DisplayMatchCandidate(
        displayID: 101,
        pipeline: "dispext1",
        vendorCode: "DEL",
        productID: 0x4231,
        serialNumber: 2222,
        edidName: "DELL U2723QE",
        edidUUID: "UUID-DELL"
    )
    let dellService = AVServiceMatchCandidate(
        pipelineName: "dispext1",
        attributes: IOAVServiceDisplayAttributes(
            productName: "DELL U2723QE",
            manufacturerID: "DEL",
            productID: 0x4231,
            serialNumber: 2222,
            edidUUID: "UUID-DELL"
        )
    )

    // AOC is enumerated first with no DDC channel; Dell owns the only IOAVService (dispext1).
    let assignments = DisplayManager.assignAVServices(displays: [aoc, dell], services: [dellService])
    #expect(assignments[0] == nil)
    #expect(assignments[1] == 0)

    // Even if only AOC is present alongside a conflicting service, zero-score fallback MUST NOT bind.
    let conflictOnly = DisplayManager.assignAVServices(displays: [aoc], services: [dellService])
    #expect(conflictOnly.isEmpty)

    // Single display + single service with no conflicting metadata still allows safe fallback.
    let opaqueService = AVServiceMatchCandidate(pipelineName: nil, attributes: IOAVServiceDisplayAttributes())
    let safeSingleFallback = DisplayManager.assignAVServices(displays: [aoc], services: [opaqueService])
    #expect(safeSingleFallback[0] == 0)
}

@MainActor
@Test("Relative brightness key press before initial probe defers delta instead of writing default 50/100")
func testRelativeBrightnessBeforeInitialProbeDefersUntilRealScaleKnown() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 200, max: 255)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 57,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 17,
        edidName: "Mock Unprobed",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    // Before initial probe completes: pressing Brightness Up (+6%) MUST NOT send 56/255!
    let appliedImmediately = controller.stepBrightness(up: true, fine: false)
    #expect(appliedImmediately == false)
    let writesBeforeProbe = await mock.writeLog
    #expect(writesBeforeProbe.isEmpty)

    // Once initial probe reads 200/255, the queued +6% delta applies cleanly -> 200 + 15 = 215/255
    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    await controller.waitForControlWrites()

    #expect(controller.maxBrightness == 255)
    #expect(controller.brightness == 215)
    let writesAfterProbe = await mock.writeLog
    #expect(writesAfterProbe.contains(where: { $0.code == VCPCode.brightness && $0.value == 215 }))
}

@MainActor
@Test("Audio routing prefers exact display name match and passes through ambiguous fuzzy matches")
func testAudioRoutingExactMatchBeforeFuzzyAndRejectsAmbiguity() async {
    let env = MockSystemEnvironment()
    let shortMock = MockDDCTransport(vcpValues: [
        VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 50, max: 100)
    ])
    let longMock = MockDDCTransport(vcpValues: [
        VCPCode.audioVolume: VCPValue(code: VCPCode.audioVolume, current: 50, max: 100)
    ])

    let shortModel = ExternalDisplayController(
        displayID: 58,
        vendorID: 0x10AC,
        productID: 0x1010,
        serialNumber: 18,
        edidName: "U2723Q",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: shortMock,
        systemHooks: env.makeHooks()
    )
    let longModel = ExternalDisplayController(
        displayID: 59,
        vendorID: 0x10AC,
        productID: 0x1011,
        serialNumber: 19,
        edidName: "U2723QE",
        resolutionText: "4K",
        pipelineName: "dispext1",
        ddcTransport: longMock,
        systemHooks: env.makeHooks()
    )

    await shortModel.refreshAll(includeCapabilities: false, includeExtended: false)
    await longModel.refreshAll(includeCapabilities: false, includeExtended: false)

    // Exact match: "U2723QE" must match longModel even though shortModel ("U2723Q") is enumerated first
    let exactOut = DefaultAudioOutputInfo(
        deviceID: 20,
        name: "U2723QE",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [shortModel, longModel], audioOutput: exactOut)?.id == longModel.id)

    // Ambiguous fuzzy match: "DELL U2723QE Hub" contains both "U2723Q" and "U2723QE" -> pass through (nil)
    let ambiguousOut = DefaultAudioOutputInfo(
        deviceID: 21,
        name: "DELL U2723QE Hub",
        transportType: kAudioDeviceTransportTypeDisplayPort,
        supportsNativeVolume: false
    )
    #expect(AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: [shortModel, longModel], audioOutput: ambiguousOut) == nil)
}

@MainActor
@Test("Brightness change requested during HDR toggle is replayed once HDR transition finishes")
func testBrightnessChangeDuringHDRToggleReplaysOnCompletion() async {
    let env = MockSystemEnvironment()
    env.supportsHDR = true
    env.isHDREnabled = false
    env.canChangeSystemBrightness = false

    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 80, max: 100),
            VCPCode.inputSource: VCPValue(code: VCPCode.inputSource, current: 0x15, max: 0x15)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 60,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 20,
        edidName: "Mock HDR Transition",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: false)
    controller.setHDREnabled(true)
    #expect(controller.isTogglingHDR == true)

    // Request 30% during transition (overlay stays off during transition to prevent flicker)
    controller.setBrightness(30)
    #expect(env.softwareDimmingBrightness == nil)

    // Transition completes into HDR without native DisplayServices -> 30% software dimming is replayed
    await controller.finishHDRToggleTransition()
    #expect(controller.isTogglingHDR == false)
    #expect(controller.usesSoftwareDimmingOverlay == true)
    #expect(controller.effectiveBrightness == 30)
    #expect(env.softwareDimmingBrightness == 30)
}

@MainActor
@Test("Cancelling scene after picture-mode write still completes detached hardware brightness readback")
func testCancellingSceneStillCompletesDetachedModeReadback() async {
    let env = MockSystemEnvironment()
    let caps = CapabilitiesParser.parse("(vcp(10 12 DC(00 0B)))")
    let mock = MockDDCTransport(
        capabilities: caps,
        vcpValues: [
            VCPCode.displayMode: VCPValue(code: VCPCode.displayMode, current: 0x0B, max: 0x10),
            VCPCode.vcpVersion: VCPValue(code: VCPCode.vcpVersion, current: 0x0202, max: 0xFFFF)
        ]
    )
    let controller = ExternalDisplayController(
        displayID: 61,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 21,
        edidName: "Mock Detached Readback",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: true, includeExtended: false)
    #expect(controller.supportsHardwareBrightness == false)

    let scene = ScenePreset(name: "Unlock", symbolName: "sun.max", brightness: 50, displayMode: 0x00, isBuiltIn: false)
    await mock.setOnWriteVCP { [weak mock, weak controller] code, value in
        if code == VCPCode.displayMode && value == 0x00 {
            await mock?.setVCPValue(VCPCode.brightness, value: VCPValue(code: VCPCode.brightness, current: 200, max: 255))
            await controller?.setBrightness(40)
        }
    }
    controller.applyScene(scene)
    await controller.waitForPendingModeReadback()
    await controller.waitForControlWrites()
    #expect(controller.brightness == 102)
    #expect(controller.supportsHardwareBrightness == true)
    #expect(controller.maxBrightness == 255)
    #expect(controller.usesSoftwareDimmingOverlay == false)
    #expect(env.softwareDimmingBrightness == nil)
}

@MainActor
@Test("Software dimming snapshot restores dimming state and keeps overlay synced across controller rebuild")
func testSoftwareDimmingSnapshotPreservedAcrossRebuild() async {
    let env = MockSystemEnvironment()
    let original = ExternalDisplayController(
        displayID: 62,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 22,
        edidName: "Mock Rebuild",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: nil,
        systemHooks: env.makeHooks()
    )

    await original.refreshAll(includeCapabilities: false, includeExtended: false)
    original.setBrightness(25)
    #expect(env.softwareDimmingBrightness == 25)

    // Rebuild controller (simulating DisplayManager.rediscoverDisplays()) and restore snapshot
    let rebuilt = ExternalDisplayController(
        displayID: 62,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 22,
        edidName: "Mock Rebuild",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: nil,
        systemHooks: env.makeHooks()
    )
    rebuilt.restoreSoftwareDimmingSnapshot(original.softwareDimmingSnapshot)
    await rebuilt.refreshAll(includeCapabilities: false, includeExtended: false)

    #expect(rebuilt.effectiveBrightness == 25)
    #expect(rebuilt.softwareBrightness == 25)
    #expect(env.softwareDimmingBrightness == 25)
}

@MainActor
@Test("External display mode change updates resolution text and refreshes 0xAE vertical refresh rate")
func testExternalDisplayModeChangeRefreshesResolutionAndRefreshRate() async {
    let env = MockSystemEnvironment()
    let mock = MockDDCTransport(
        vcpValues: [
            VCPCode.brightness: VCPValue(code: VCPCode.brightness, current: 80, max: 100),
            VCPCode.verticalFrequency: VCPValue(code: VCPCode.verticalFrequency, current: 6000, max: 0xFFFF)
        ]
    )

    let controller = ExternalDisplayController(
        displayID: 63,
        vendorID: 0x05E3,
        productID: 0x2703,
        serialNumber: 23,
        edidName: "Mock Refresh Rate",
        resolutionText: "4K",
        pipelineName: "dispext0",
        ddcTransport: mock,
        systemHooks: env.makeHooks()
    )

    await controller.refreshAll(includeCapabilities: false, includeExtended: true)
    #expect(controller.refreshRateHz == 60.0)
    #expect(controller.resolutionText == "4K")

    // Simulate display mode switch to 2K @ 120 Hz
    await mock.setVCPValue(VCPCode.verticalFrequency, value: VCPValue(code: VCPCode.verticalFrequency, current: 12000, max: 0xFFFF))
    controller.updateResolutionText("2K")
    controller.invalidateExtendedRefreshCache()
    await controller.refreshIfStale(minInterval: 0.0, includeExtended: true)

    #expect(controller.resolutionText == "2K")
    #expect(controller.refreshRateHz == 120.0)
}
