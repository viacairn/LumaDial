import Foundation
import AppKit
import CoreGraphics
import LumaDialDDC
import LumaDialDisplay

/// Single-level native sidebar destinations (`显示器` + `设置`).
enum SidebarDestination: Hashable {
    case builtInDisplay
    case externalDisplay(CGDirectDisplayID)
    case general
    case presets
    case keyboardAudio
    case about
}

/// Standard macOS logical ordering: General first -> Core workflow -> Input/Audio -> About last.
enum SettingsNavItem: String, CaseIterable, Identifiable {
    case general
    case presets
    case keyboardAudio
    case about

    var id: String { rawValue }

    @MainActor
    var localizedTitle: String {
        switch self {
        case .general: return L10n.ui("通用", en: "General")
        case .presets: return L10n.ui("场景预设", en: "Scene Presets")
        case .keyboardAudio: return L10n.ui("键盘与音频", en: "Keyboard & Audio")
        case .about: return L10n.ui("关于", en: "About")
        }
    }

    var destination: SidebarDestination {
        switch self {
        case .general: return .general
        case .presets: return .presets
        case .keyboardAudio: return .keyboardAudio
        case .about: return .about
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.2"
        case .presets: return "dial.medium"
        case .keyboardAudio: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

@MainActor
@Observable
final class PanelUIState {
    var selectedDestination: SidebarDestination? = .builtInDisplay

    // Preset editor state in Settings -> Scene Presets
    var editingPresetID: UUID? = nil
    var isCreatingPreset: Bool = false
    var draftName: String = ""
    var draftSymbol: String = "sun.max"
    var draftBrightness: Int = 75
    var draftContrast: Int = 50
    var draftDisplayMode: UInt8 = 0x00
    var draftColorPreset: UInt8 = 0x05

    func beginEditing(_ preset: ScenePreset) {
        isCreatingPreset = false
        editingPresetID = preset.id
        draftName = preset.localizedName
        draftSymbol = preset.symbolName
        draftBrightness = preset.brightness ?? 75
        draftContrast = preset.contrast ?? 50
        draftDisplayMode = preset.displayMode ?? 0x00
        draftColorPreset = preset.colorPreset ?? 0x05
    }

    func beginCreating(from display: ExternalDisplayController?) {
        editingPresetID = nil
        isCreatingPreset = true
        draftName = ""
        draftSymbol = "dial.medium"
        draftBrightness = display?.brightnessPercent ?? 75
        draftContrast = display?.contrastPercent ?? 50
        draftDisplayMode = display?.displayMode ?? 0x00
        draftColorPreset = display?.colorPreset ?? 0x05
    }

    func cancelPresetEditor() {
        editingPresetID = nil
        isCreatingPreset = false
    }
}

enum ConfirmationAlerts {
    @MainActor
    static func confirm(
        title: String,
        message: String,
        confirmTitle: String,
        isDestructive: Bool = false
    ) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = isDestructive ? .critical : .warning
        alert.messageText = title
        alert.informativeText = message
        let confirmButton = alert.addButton(withTitle: confirmTitle)
        if isDestructive {
            confirmButton.hasDestructiveAction = true
        }
        let cancelButton = alert.addButton(withTitle: L10n.ui("取消", en: "Cancel"))
        cancelButton.keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }
}
