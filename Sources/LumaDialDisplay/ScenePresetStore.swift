import Foundation
import LumaDialDDC

public struct ScenePreset: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var symbolName: String
    public var brightness: Int?
    public var contrast: Int?
    public var colorPreset: UInt8?
    public var displayMode: UInt8?
    public var audioVolume: Int?
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        symbolName: String,
        brightness: Int? = nil,
        contrast: Int? = nil,
        colorPreset: UInt8? = nil,
        displayMode: UInt8? = nil,
        audioVolume: Int? = nil,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.brightness = brightness
        self.contrast = contrast
        self.colorPreset = colorPreset
        self.displayMode = displayMode
        self.audioVolume = audioVolume
        self.isBuiltIn = isBuiltIn
    }

    public var localizedName: String {
        guard isBuiltIn else { return name }
        switch name {
        case "日常", "Daylight": return L10n.tr("日常", en: "Daylight")
        case "护眼", "Eye Care": return L10n.tr("护眼", en: "Eye Care")
        case "sRGB": return "sRGB"
        case "影音", "Cinema": return L10n.tr("影音", en: "Cinema")
        default: return name
        }
    }

    public func detailedSummary(in profile: MonitorProfile) -> String {
        var parts: [String] = []
        if let b = brightness { parts.append("\(b)%") }
        if let dm = displayMode, let title = profile.displayModes[dm]?.localizedTitle {
            parts.append(title)
        }
        if let cp = colorPreset, let title = profile.colorPresets[cp]?.localizedTitle {
            parts.append(title)
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
@Observable
public final class ScenePresetStore {
    private static let presetsKey = "lumadial.scenePresets.v2"
    private let defaults: UserDefaults

    public var presets: [ScenePreset] = []

    public static let defaultPresets: [ScenePreset] = [
        ScenePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: "日常",
            symbolName: "sun.max",
            brightness: 75,
            contrast: 50,
            colorPreset: 0x05,
            displayMode: 0x00,
            isBuiltIn: true
        ),
        ScenePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: "护眼",
            symbolName: "eye",
            brightness: 25,
            contrast: 45,
            colorPreset: 0x05,
            displayMode: 0x10,
            isBuiltIn: true
        ),
        ScenePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: "sRGB",
            symbolName: "swatchpalette",
            brightness: 65,
            contrast: 50,
            colorPreset: 0x01,
            displayMode: 0x00,
            isBuiltIn: true
        ),
        ScenePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            name: "影音",
            symbolName: "film",
            brightness: 90,
            contrast: 55,
            colorPreset: 0x06,
            displayMode: 0x0E,
            isBuiltIn: true
        )
    ]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    public func addPreset(_ preset: ScenePreset) {
        presets.append(preset)
        savePresets()
    }

    public func updatePreset(_ updated: ScenePreset) {
        guard let idx = presets.firstIndex(where: { $0.id == updated.id }) else { return }
        presets[idx] = updated
        savePresets()
    }

    public func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        savePresets()
    }

    public func resetBuiltInPresets() {
        let custom = presets.filter { !$0.isBuiltIn }
        presets = Self.defaultPresets + custom
        savePresets()
    }

    private func load() {
        if let data = defaults.data(forKey: Self.presetsKey),
           let decoded = try? JSONDecoder().decode([ScenePreset].self, from: data),
           !decoded.isEmpty {
            presets = decoded
        } else {
            presets = Self.defaultPresets
        }
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: Self.presetsKey)
        }
    }
}
