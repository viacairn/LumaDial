//
//  VCPCatalog.swift
//  LumaDialDisplay
//
//  Standard VESA MCCS v2.2 VCP dictionary and multi-brand monitor compatibility profiles.
//
//  Open-source references:
//  - VESA Monitor Control Command Set (MCCS) v2.2A standard
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License) — brand quirks & fallback strategies
//  - m1ddc (https://github.com/waydabber/m1ddc, MIT License) — Dell/LG/BenQ/Samsung USB-C input mappings & LG 0xF4 alternate input
//

import Foundation
import LumaDialDDC

/// Standard VESA MCCS v2.2 VCP feature codes and common vendor extensions.
public enum VCPCode {
    public static let restoreFactoryDefaults: UInt8 = 0x04
    public static let restoreLuminanceContrast: UInt8 = 0x05
    public static let restoreColorDefaults: UInt8 = 0x08
    public static let brightness: UInt8 = 0x10
    public static let contrast: UInt8 = 0x12
    public static let colorPreset: UInt8 = 0x14
    public static let redGain: UInt8 = 0x16
    public static let greenGain: UInt8 = 0x18
    public static let blueGain: UInt8 = 0x1A
    public static let inputSource: UInt8 = 0x60
    public static let audioVolume: UInt8 = 0x62
    public static let redBlackLevel: UInt8 = 0x6C
    public static let greenBlackLevel: UInt8 = 0x6E
    public static let blueBlackLevel: UInt8 = 0x70
    public static let displayScaling: UInt8 = 0x86
    public static let audioMute: UInt8 = 0x8D
    public static let verticalFrequency: UInt8 = 0xAE
    public static let displayUsageTime: UInt8 = 0xC0
    public static let firmwareLevel: UInt8 = 0xC9
    public static let osdControl: UInt8 = 0xCA
    public static let osdLanguage: UInt8 = 0xCC
    public static let powerMode: UInt8 = 0xD6
    public static let displayMode: UInt8 = 0xDC
    public static let vcpVersion: UInt8 = 0xDF
    /// Dell KVM / USB upstream switching extension (reference: m1ddc, MIT).
    public static let dellKVM: UInt8 = 0xE7
    /// LG alternate input source command (`input-alt`, sent via dataAddress 0x50; reference: m1ddc, MIT).
    public static let lgAlternateInputSource: UInt8 = 0xF4
}

public enum DisplayBrand: String, Sendable, Equatable {
    case aoc = "AOC"
    case philips = "Philips"
    case dell = "Dell"
    case lg = "LG"
    case benq = "BenQ"
    case samsung = "Samsung"
    case asus = "ASUS"
    case lenovo = "Lenovo"
    case hp = "HP"
    case viewsonic = "ViewSonic"
    case msi = "MSI"
    case acer = "Acer"
    case eizo = "EIZO"
    case gigabyte = "Gigabyte"
    case xiaomi = "Xiaomi / Redmi"
    case sony = "Sony"
    case apple = "Apple"
    case generic = "通用 MCCS"

    public var localizedName: String {
        switch self {
        case .generic:
            return L10n.tr("通用 MCCS", en: "Generic MCCS")
        default:
            return rawValue
        }
    }

    /// Resolves a monitor brand from EDID 3-letter PnP Vendor ID or product model string.
    public static func detect(vendorID: UInt32, nameHint: String) -> DisplayBrand {
        if let pnp = IOAVServiceHandle.decodePnPVendorCode(vendorID) {
            switch pnp {
            case "AOC": return .aoc
            case "PHL": return .philips
            case "DEL": return .dell
            case "GSM": return .lg
            case "BNQ": return .benq
            case "SAM": return .samsung
            case "ACI", "AUS", "ASU": return .asus
            case "LEN": return .lenovo
            case "HWP", "HPN": return .hp
            case "VSC": return .viewsonic
            case "MSI": return .msi
            case "ACR": return .acer
            case "ENC": return .eizo
            case "GBT": return .gigabyte
            case "XMI", "MII": return .xiaomi
            case "SNY", "SNO": return .sony
            case "APP": return .apple
            default: break
            }
        }

        let upper = nameHint.uppercased()
        if upper.contains("AOC") || upper.contains("U27U2") || upper.contains("Q27") { return .aoc }
        if upper.contains("PHILIPS") || upper.contains("PHL") { return .philips }
        if upper.contains("DELL") || upper.contains("AW27") || upper.contains("AW32") || upper.contains("AW34") { return .dell }
        if upper.contains("LG ") || upper.contains("ULTRAGEAR") || upper.contains("ULTRAFINE") || upper.contains("27UP") || upper.contains("27UN") || upper.contains("32UN") || upper.contains("38WN") { return .lg }
        if upper.contains("BENQ") || upper.contains("PD27") || upper.contains("PD32") || upper.contains("EW28") || upper.contains("EW32") { return .benq }
        if upper.contains("SAMSUNG") || upper.contains("ODYSSEY") || upper.contains("VIEWFINITY") || upper.contains("LS27") || upper.contains("LS32") { return .samsung }
        if upper.contains("ASUS") || upper.contains("PROART") || upper.contains("PA27") || upper.contains("PA32") || upper.contains("ROG") { return .asus }
        if upper.contains("LENOVO") || upper.contains("THINKVISION") { return .lenovo }
        if upper.contains("HP ") || upper.contains("OMEN") || upper.contains("Z27") { return .hp }
        if upper.contains("VIEWSONIC") || upper.contains("VX27") || upper.contains("VP27") { return .viewsonic }
        if upper.contains("MSI") || upper.contains("MPG ") || upper.contains("MAG ") { return .msi }
        if upper.contains("ACER") || upper.contains("PREDATOR") || upper.contains("XV27") { return .acer }
        if upper.contains("EIZO") || upper.contains("FLEXSCAN") || upper.contains("COLOREDGE") { return .eizo }
        if upper.contains("GIGABYTE") || upper.contains("M27Q") || upper.contains("M32U") { return .gigabyte }
        if upper.contains("XIAOMI") || upper.contains("REDMI") || upper.contains("MI ") { return .xiaomi }
        if upper.contains("SONY") || upper.contains("INZONE") { return .sony }
        if upper.contains("STUDIO DISPLAY") || upper.contains("PRO DISPLAY") || upper.contains("APPLE") { return .apple }
        return .generic
    }
}

public struct VCPOption: Identifiable, Sendable, Equatable {
    public let value: UInt8
    public let title: String
    public let enTitle: String?
    public let symbolName: String?

    public var id: UInt8 { value }

    public var localizedTitle: String {
        L10n.tr(title, en: enTitle ?? title)
    }

    public init(value: UInt8, title: String, enTitle: String? = nil, symbolName: String? = nil) {
        self.value = value
        self.title = title
        self.enTitle = enTitle
        self.symbolName = symbolName
    }
}

/// Model- and brand-aware profile that enriches raw MCCS VCP values with verified labels,
/// USB-C input mappings, and brand-specific DDC timing / quirk handling.
public struct MonitorProfile: Sendable {
    public let id: String
    public let brand: DisplayBrand
    public let friendlyName: String?
    public let inputSources: [UInt8: VCPOption]
    public let colorPresets: [UInt8: VCPOption]
    public let displayModes: [UInt8: VCPOption]
    public let scalingModes: [UInt8: VCPOption]
    public let osdLanguages: [UInt8: VCPOption]
    public let preferredTiming: DDCTimingProfile
    /// When true, falls back to LG's `0xF4` (`dataAddress: 0x50`) when switching inputs in the `0x90...0xD3` range.
    public let supportsLGAlternateInput: Bool
    /// When true, probes and exposes verified hardware RGB Black Level (`0x6C`/`0x6E`/`0x70`) controls.
    public let supportsRGBBlackLevel: Bool
    /// Short compatibility note shown in Hardware Status if helpful.
    public let compatibilityNote: String?
    public let compatibilityNoteEN: String?

    public var localizedCompatibilityNote: String? {
        guard let compatibilityNote else { return nil }
        return L10n.tr(compatibilityNote, en: compatibilityNoteEN ?? compatibilityNote)
    }

    public init(
        id: String,
        brand: DisplayBrand,
        friendlyName: String?,
        inputSources: [UInt8: VCPOption],
        colorPresets: [UInt8: VCPOption],
        displayModes: [UInt8: VCPOption],
        scalingModes: [UInt8: VCPOption] = MonitorProfile.standardScalingModes,
        osdLanguages: [UInt8: VCPOption] = MonitorProfile.standardOSDLanguages,
        preferredTiming: DDCTimingProfile = .standard,
        supportsLGAlternateInput: Bool = false,
        supportsRGBBlackLevel: Bool = false,
        compatibilityNote: String? = nil,
        compatibilityNoteEN: String? = nil
    ) {
        self.id = id
        self.brand = brand
        self.friendlyName = friendlyName
        self.inputSources = inputSources
        self.colorPresets = colorPresets
        self.displayModes = displayModes
        self.scalingModes = scalingModes
        self.osdLanguages = osdLanguages
        self.preferredTiming = preferredTiming
        self.supportsLGAlternateInput = supportsLGAlternateInput
        self.supportsRGBBlackLevel = supportsRGBBlackLevel
        self.compatibilityNote = compatibilityNote
        self.compatibilityNoteEN = compatibilityNoteEN
    }

    // MARK: - Shared Standard Tables

    /// Standard VESA MCCS 2.2a VCP `0x86` Display Scaling definitions.
    public static let standardScalingModes: [UInt8: VCPOption] = [
        0x01: .init(value: 0x01, title: "原比例 1:1", enTitle: "1:1 (No Scaling)"),
        0x02: .init(value: 0x02, title: "等比最大铺满", enTitle: "Max Aspect"),
        0x03: .init(value: 0x03, title: "纵向等比铺满", enTitle: "Max Vertical Aspect"),
        0x04: .init(value: 0x04, title: "横向等比铺满", enTitle: "Max Horizontal Aspect"),
        0x05: .init(value: 0x05, title: "纵向拉伸", enTitle: "Max Vertical Stretch"),
        0x06: .init(value: 0x06, title: "横向拉伸", enTitle: "Max Horizontal Stretch"),
        0x08: .init(value: 0x08, title: "全屏拉伸", enTitle: "Full Stretch")
    ]

    /// Standard VESA MCCS 2.2a VCP `0xCC` OSD Language definitions.
    public static let standardOSDLanguages: [UInt8: VCPOption] = [
        0x01: .init(value: 0x01, title: "繁體中文", enTitle: "Traditional Chinese"),
        0x02: .init(value: 0x02, title: "English", enTitle: "English"),
        0x03: .init(value: 0x03, title: "Français", enTitle: "Français"),
        0x04: .init(value: 0x04, title: "Deutsch", enTitle: "Deutsch"),
        0x05: .init(value: 0x05, title: "Italiano", enTitle: "Italiano"),
        0x06: .init(value: 0x06, title: "日本語", enTitle: "日本語"),
        0x07: .init(value: 0x07, title: "한국어", enTitle: "한국어"),
        0x08: .init(value: 0x08, title: "Português", enTitle: "Português"),
        0x09: .init(value: 0x09, title: "Русский", enTitle: "Русский"),
        0x0A: .init(value: 0x0A, title: "Español", enTitle: "Español"),
        0x0B: .init(value: 0x0B, title: "Svenska", enTitle: "Svenska"),
        0x0C: .init(value: 0x0C, title: "Türkçe", enTitle: "Türkçe"),
        0x0D: .init(value: 0x0D, title: "简体中文", enTitle: "Simplified Chinese"),
        0x12: .init(value: 0x12, title: "Čeština", enTitle: "Čeština"),
        0x14: .init(value: 0x14, title: "Nederlands", enTitle: "Nederlands"),
        0x16: .init(value: 0x16, title: "Suomi", enTitle: "Suomi"),
        0x1E: .init(value: 0x1E, title: "Polski", enTitle: "Polski")
    ]

    public static let standardColorPresets: [UInt8: VCPOption] = [
        0x01: .init(value: 0x01, title: "sRGB", enTitle: "sRGB"),
        0x02: .init(value: 0x02, title: "原生色域", enTitle: "Native"),
        0x04: .init(value: 0x04, title: "暖色 (5000K)", enTitle: "Warm (5000K)"),
        0x05: .init(value: 0x05, title: "标准暖 (6500K)", enTitle: "Warm (6500K)"),
        0x06: .init(value: 0x06, title: "中性 (7500K)", enTitle: "Neutral (7500K)"),
        0x07: .init(value: 0x07, title: "微冷 (8200K)", enTitle: "Cool (8200K)"),
        0x08: .init(value: 0x08, title: "冷色 (9300K)", enTitle: "Cool (9300K)"),
        0x0B: .init(value: 0x0B, title: "用户自定义", enTitle: "User Custom")
    ]

    public static let standardDisplayModes: [UInt8: VCPOption] = [
        0x00: .init(value: 0x00, title: "标准", enTitle: "Standard", symbolName: "sparkles"),
        0x01: .init(value: 0x01, title: "生产力", enTitle: "Productivity", symbolName: "desktopcomputer"),
        0x02: .init(value: 0x02, title: "混合", enTitle: "Mixed", symbolName: "square.grid.2x2"),
        0x03: .init(value: 0x03, title: "电影", enTitle: "Movie", symbolName: "film"),
        0x04: .init(value: 0x04, title: "用户", enTitle: "User", symbolName: "slider.horizontal.3"),
        0x05: .init(value: 0x05, title: "游戏", enTitle: "Game", symbolName: "gamecontroller")
    ]

    // MARK: - Verified Hardware & Multi-Brand Profiles

    /// Generic VESA MCCS v2.2 profile supporting dynamic `0xF3` Capabilities discovery on any monitor.
    public static let generic = MonitorProfile(
        id: "generic-mccs",
        brand: .generic,
        friendlyName: nil,
        inputSources: [
            0x01: .init(value: 0x01, title: "VGA 1", symbolName: "cable.connector"),
            0x03: .init(value: 0x03, title: "DVI 1", symbolName: "cable.connector"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv"),
            0x13: .init(value: 0x13, title: "USB-C / HDMI 3", symbolName: "cable.connector.horizontal"),
            0x14: .init(value: 0x14, title: "USB-C / HDMI 4", symbolName: "cable.connector.horizontal"),
            0x15: .init(value: 0x15, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x19: .init(value: 0x19, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x1A: .init(value: 0x1A, title: "USB-C 2", symbolName: "cable.connector.horizontal"),
            0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal")
        ],
        colorPresets: standardColorPresets,
        displayModes: standardDisplayModes
    )

    /// Verified against real AOC U27U2DP Ultra hardware over Apple M4 USB-C.
    public static let aocU27U2DP = MonitorProfile(
        id: "aoc-u27u2dp",
        brand: .aoc,
        friendlyName: "AOC U27U2DP Ultra",
        inputSources: [
            0x15: .init(value: 0x15, title: "Type-C", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI", symbolName: "tv")
        ],
        colorPresets: [
            0x01: .init(value: 0x01, title: "sRGB", enTitle: "sRGB"),
            0x05: .init(value: 0x05, title: "暖色 (6500K)", enTitle: "Warm (6500K)"),
            0x06: .init(value: 0x06, title: "标准 (7500K)", enTitle: "Normal (7500K)"),
            0x08: .init(value: 0x08, title: "冷色 (9300K)", enTitle: "Cool (9300K)"),
            0x0B: .init(value: 0x0B, title: "用户自定义", enTitle: "User Custom")
        ],
        displayModes: [
            0x00: .init(value: 0x00, title: "标准", enTitle: "Standard", symbolName: "sparkles"),
            0x0B: .init(value: 0x0B, title: "文本", enTitle: "Text", symbolName: "doc.text"),
            0x0C: .init(value: 0x0C, title: "网络", enTitle: "Internet", symbolName: "globe"),
            0x0D: .init(value: 0x0D, title: "游戏", enTitle: "Game", symbolName: "gamecontroller"),
            0x0E: .init(value: 0x0E, title: "电影", enTitle: "Movie", symbolName: "film"),
            0x0F: .init(value: 0x0F, title: "运动", enTitle: "Sports", symbolName: "figure.run"),
            0x10: .init(value: 0x10, title: "阅读", enTitle: "Reading", symbolName: "book")
        ],
        supportsRGBBlackLevel: true,
        compatibilityNote: "已针对 AOC U27U2DP 硬件实测深度适配（含 OSD、缩放与暗部 RGB 黑场）",
        compatibilityNoteEN: "Deep hardware-verified profile for AOC U27U2DP Ultra (OSD, scaling & RGB black levels)"
    )

    /// AOC / Philips (TPV Technology shared scaler family).
    public static func aocPhilipsProfile(brand: DisplayBrand) -> MonitorProfile {
        MonitorProfile(
            id: brand == .philips ? "philips-mccs" : "aoc-mccs",
            brand: brand,
            friendlyName: nil,
            inputSources: [
                0x15: .init(value: 0x15, title: "USB-C", symbolName: "cable.connector.horizontal"),
                0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal"),
                0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
                0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
                0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
                0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv")
            ],
            colorPresets: standardColorPresets,
            displayModes: aocU27U2DP.displayModes,
            compatibilityNote: "\(brand.rawValue) / TPV 方案兼容配置",
            compatibilityNoteEN: "\(brand.rawValue) / TPV scaler compatibility profile"
        )
    }

    /// Dell UltraSharp / P / S / Alienware profile (USB-C `0x19`/`0x1B`, USB-C 2 `0x1A`; ref: m1ddc, MIT).
    public static let dellProfile = MonitorProfile(
        id: "dell-mccs",
        brand: .dell,
        friendlyName: nil,
        inputSources: [
            0x1B: .init(value: 0x1B, title: "USB-C / Thunderbolt", symbolName: "cable.connector.horizontal"),
            0x19: .init(value: 0x19, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x1A: .init(value: 0x1A, title: "USB-C 2", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv")
        ],
        colorPresets: standardColorPresets,
        displayModes: [
            0x00: .init(value: 0x00, title: "标准", enTitle: "Standard", symbolName: "sparkles"),
            0x03: .init(value: 0x03, title: "电影", enTitle: "Movie", symbolName: "film"),
            0x05: .init(value: 0x05, title: "游戏", enTitle: "Game", symbolName: "gamecontroller"),
            0x08: .init(value: 0x08, title: "色彩空间", enTitle: "Color Space", symbolName: "paintpalette"),
            0x09: .init(value: 0x09, title: "舒适护眼", enTitle: "ComfortView", symbolName: "eye")
        ],
        compatibilityNote: "Dell UltraSharp / P 系列兼容配置",
        compatibilityNoteEN: "Dell UltraSharp / P-Series compatibility profile"
    )

    /// LG UltraFine / UltraGear / DualUp profile supporting both standard `0x60` and LG `0xF4` alternate input (`m1ddc`, MIT).
    public static let lgProfile = MonitorProfile(
        id: "lg-mccs",
        brand: .lg,
        friendlyName: nil,
        inputSources: [
            0xD2: .init(value: 0xD2, title: "USB-C (LG 0xF4)", symbolName: "cable.connector.horizontal"),
            0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x19: .init(value: 0x19, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0xD0: .init(value: 0xD0, title: "DisplayPort 1 (LG)", symbolName: "display"),
            0xD1: .init(value: 0xD1, title: "DisplayPort 2 (LG)", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv"),
            0x90: .init(value: 0x90, title: "HDMI 1 (LG)", symbolName: "tv"),
            0x91: .init(value: 0x91, title: "HDMI 2 (LG)", symbolName: "tv")
        ],
        colorPresets: standardColorPresets,
        displayModes: standardDisplayModes,
        supportsLGAlternateInput: true,
        compatibilityNote: "LG 兼容配置（支持标准 0x60 与 0xF4 备用切源）",
        compatibilityNoteEN: "LG profile (supports standard 0x60 and 0xF4 alt input)"
    )

    /// BenQ PD / EW / MOBIUZ profile (USB-C `0x13` / `0x15` / `0x1B`).
    public static let benqProfile = MonitorProfile(
        id: "benq-mccs",
        brand: .benq,
        friendlyName: nil,
        inputSources: [
            0x13: .init(value: 0x13, title: "USB-C / Thunderbolt", symbolName: "cable.connector.horizontal"),
            0x15: .init(value: 0x15, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv")
        ],
        colorPresets: standardColorPresets,
        displayModes: [
            0x00: .init(value: 0x00, title: "标准", enTitle: "Standard", symbolName: "sparkles"),
            0x01: .init(value: 0x01, title: "sRGB", enTitle: "sRGB", symbolName: "paintpalette"),
            0x03: .init(value: 0x03, title: "CAD / CAM", enTitle: "CAD / CAM", symbolName: "ruler"),
            0x04: .init(value: 0x04, title: "动画设计", enTitle: "Animation", symbolName: "wand.and.stars"),
            0x05: .init(value: 0x05, title: "低蓝光", enTitle: "Low Blue Light", symbolName: "eye"),
            0x06: .init(value: 0x06, title: "暗房", enTitle: "Darkroom", symbolName: "moon.stars"),
            0x09: .init(value: 0x09, title: "M-Book", enTitle: "M-Book", symbolName: "laptopcomputer")
        ],
        compatibilityNote: "BenQ PD / EW 系列兼容配置",
        compatibilityNoteEN: "BenQ PD / EW Series compatibility profile"
    )

    /// Samsung Odyssey / ViewFinity / Smart Monitor profile (uses conservative DDC timing).
    public static let samsungProfile = MonitorProfile(
        id: "samsung-mccs",
        brand: .samsung,
        friendlyName: nil,
        inputSources: [
            0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1 / USB-C", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv")
        ],
        colorPresets: standardColorPresets,
        displayModes: standardDisplayModes,
        preferredTiming: .conservative,
        compatibilityNote: "Samsung 兼容配置（已启用稳健 I²C 时序）",
        compatibilityNoteEN: "Samsung profile (conservative I²C timing enabled)"
    )

    /// ASUS ProArt / ROG profile (USB-C `0x14` / `0x15` / `0x1B`).
    public static let asusProfile = MonitorProfile(
        id: "asus-mccs",
        brand: .asus,
        friendlyName: nil,
        inputSources: [
            0x14: .init(value: 0x14, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x15: .init(value: 0x15, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x1B: .init(value: 0x1B, title: "USB-C", symbolName: "cable.connector.horizontal"),
            0x0F: .init(value: 0x0F, title: "DisplayPort 1", symbolName: "display"),
            0x10: .init(value: 0x10, title: "DisplayPort 2", symbolName: "display"),
            0x11: .init(value: 0x11, title: "HDMI 1", symbolName: "tv"),
            0x12: .init(value: 0x12, title: "HDMI 2", symbolName: "tv")
        ],
        colorPresets: standardColorPresets,
        displayModes: standardDisplayModes,
        compatibilityNote: "ASUS ProArt / ROG 兼容配置",
        compatibilityNoteEN: "ASUS ProArt / ROG compatibility profile"
    )

    /// EIZO FlexScan / ColorEdge profile (conservative timing).
    public static let eizoProfile = MonitorProfile(
        id: "eizo-mccs",
        brand: .eizo,
        friendlyName: nil,
        inputSources: generic.inputSources,
        colorPresets: standardColorPresets,
        displayModes: standardDisplayModes,
        preferredTiming: .conservative,
        compatibilityNote: "EIZO 专业屏兼容配置（稳健 I²C 时序）",
        compatibilityNoteEN: "EIZO profile (conservative I²C timing enabled)"
    )

    public static func match(
        vendorID: UInt32,
        productID: UInt32,
        edidName: String,
        capabilitiesModel: String?
    ) -> MonitorProfile {
        let modelUpper = (capabilitiesModel ?? edidName).uppercased()
        if (vendorID == 0x05E3 && productID == 0x2703) || modelUpper.contains("U27U2D") {
            return .aocU27U2DP
        }

        let brand = DisplayBrand.detect(vendorID: vendorID, nameHint: "\(edidName) \(capabilitiesModel ?? "")")
        switch brand {
        case .aoc, .philips:
            return aocPhilipsProfile(brand: brand)
        case .dell:
            return .dellProfile
        case .lg:
            return .lgProfile
        case .benq:
            return .benqProfile
        case .samsung:
            return .samsungProfile
        case .asus:
            return .asusProfile
        case .eizo:
            return .eizoProfile
        case .lenovo, .hp, .viewsonic, .msi, .acer, .gigabyte, .xiaomi, .sony:
            return MonitorProfile(
                id: "\(brand.rawValue.lowercased())-mccs",
                brand: brand,
                friendlyName: nil,
                inputSources: generic.inputSources,
                colorPresets: standardColorPresets,
                displayModes: standardDisplayModes,
                compatibilityNote: "\(brand.rawValue) MCCS 2.2 动态探测兼容",
                compatibilityNoteEN: "\(brand.rawValue) dynamic MCCS 2.2 compatibility"
            )
        case .apple, .generic:
            return .generic
        }
    }

    /// Returns true if `value` is a valid VCP code option for the connected monitor.
    /// Prevents brand-specific preset codes (e.g. AOC `0x10`/`0x0E`) from being blindly sent to other brands.
    public func isValueSupported(_ value: UInt8, for vcpCode: UInt8, capabilities: DDCCapabilities?) -> Bool {
        if let capValues = capabilities?.values(for: vcpCode), !capValues.isEmpty {
            return capValues.contains(value)
        }
        switch vcpCode {
        case VCPCode.inputSource: return inputSources[value] != nil
        case VCPCode.colorPreset: return colorPresets[value] != nil
        case VCPCode.displayMode: return displayModes[value] != nil
        case VCPCode.displayScaling: return scalingModes[value] != nil
        case VCPCode.osdLanguage: return osdLanguages[value] != nil
        default: return true
        }
    }

    public func resolvedOptions(for vcpCode: UInt8, capabilities: DDCCapabilities?) -> [VCPOption] {
        let table: [UInt8: VCPOption]
        switch vcpCode {
        case VCPCode.inputSource: table = inputSources
        case VCPCode.colorPreset: table = colorPresets
        case VCPCode.displayMode: table = displayModes
        case VCPCode.displayScaling: table = scalingModes
        case VCPCode.osdLanguage: table = osdLanguages
        default: table = [:]
        }

        let capValues = capabilities?.values(for: vcpCode) ?? []
        if !capValues.isEmpty {
            // Prioritize USB-C / Type-C inputs first for Apple Silicon laptop workflows.
            let ordered: [UInt8]
            if vcpCode == VCPCode.inputSource {
                ordered = capValues.sorted { lhs, rhs in
                    let rank: (UInt8) -> Int = { v in
                        switch v {
                        case 0x15, 0x1B, 0x19, 0x1A, 0xD2, 0x13, 0x14: return 0
                        case 0x0F, 0x10, 0xD0, 0xD1: return 1
                        case 0x11, 0x12, 0x90, 0x91: return 2
                        default: return 3
                        }
                    }
                    return rank(lhs) < rank(rhs)
                }
            } else {
                ordered = capValues
            }

            return ordered.map { val in
                if let known = table[val] {
                    return known
                }
                return VCPOption(value: val, title: String(format: "0x%02X", val))
            }
        }

        // For LG monitors without standard 0x60 capabilities, expose the standard subset instead of duplicate alt codes.
        if vcpCode == VCPCode.inputSource && brand == .lg {
            let preferredOrder: [UInt8] = [0xD2, 0xD0, 0xD1, 0x90, 0x91]
            return preferredOrder.compactMap { table[$0] }
        }

        return table.values.sorted { $0.value < $1.value }
    }

    public static func standardName(for vcpCode: UInt8) -> String {
        switch vcpCode {
        case 0x02: return L10n.tr("新控制值标志", en: "New Control Value")
        case 0x04: return L10n.tr("恢复出厂设置", en: "Restore Factory Defaults")
        case 0x05: return L10n.tr("恢复亮度/对比度", en: "Restore Brightness/Contrast")
        case 0x08: return L10n.tr("恢复色彩默认", en: "Restore Color Defaults")
        case 0x10: return L10n.tr("亮度 (Brightness)", en: "Brightness")
        case 0x12: return L10n.tr("对比度 (Contrast)", en: "Contrast")
        case 0x14: return L10n.tr("色温预设 (Color Preset)", en: "Color Preset")
        case 0x16: return L10n.tr("红色增益 (Red Gain)", en: "Red Gain")
        case 0x18: return L10n.tr("绿色增益 (Green Gain)", en: "Green Gain")
        case 0x1A: return L10n.tr("蓝色增益 (Blue Gain)", en: "Blue Gain")
        case 0x52: return L10n.tr("活动控制项", en: "Active Control")
        case 0x60: return L10n.tr("输入源 (Input Source)", en: "Input Source")
        case 0x62: return L10n.tr("音量 (Audio Volume)", en: "Audio Volume")
        case 0x6C: return L10n.tr("红色黑场电平 (Red Black Level)", en: "Red Black Level")
        case 0x6E: return L10n.tr("绿色黑场电平 (Green Black Level)", en: "Green Black Level")
        case 0x70: return L10n.tr("蓝色黑场电平 (Blue Black Level)", en: "Blue Black Level")
        case 0x86: return L10n.tr("画面比例 (Scaling)", en: "Display Scaling")
        case 0x8D: return L10n.tr("静音 (Audio Mute)", en: "Audio Mute")
        case 0xAC: return L10n.tr("行频 (Horizontal Freq)", en: "Horizontal Frequency")
        case 0xAE: return L10n.tr("场频 (Vertical Freq)", en: "Vertical Frequency")
        case 0xB6: return L10n.tr("面板技术类型", en: "Display Technology Type")
        case 0xC0: return L10n.tr("累计使用时长", en: "Display Usage Time")
        case 0xC6: return L10n.tr("应用启用键", en: "Application Enable Key")
        case 0xC8: return L10n.tr("控制器型号", en: "Display Controller Type")
        case 0xC9: return L10n.tr("固件版本", en: "Display Firmware Level")
        case 0xCA: return L10n.tr("OSD 锁定控制", en: "OSD Lock Control")
        case 0xCC: return L10n.tr("OSD 语言", en: "OSD Language")
        case 0xD6: return L10n.tr("电源模式 (Power)", en: "Power Mode")
        case 0xDC: return L10n.tr("情景模式 (Display Mode)", en: "Display Mode")
        case 0xDF: return L10n.tr("MCCS 版本", en: "VCP Version (MCCS)")
        case 0xE7: return L10n.tr("Dell KVM 切换 (0xE7)", en: "Dell KVM Switch (0xE7)")
        case 0xF4: return L10n.tr("LG 备用输入源 (0xF4)", en: "LG Alternate Input (0xF4)")
        case 0xE0...0xFF:
            return L10n.tr(
                String(format: "厂商私有码 0x%02X", vcpCode),
                en: String(format: "Manufacturer VCP 0x%02X", vcpCode)
            )
        default: return String(format: "VCP 0x%02X", vcpCode)
        }
    }
}
