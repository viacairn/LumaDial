import SwiftUI
import AppKit
import LumaDialDDC
import LumaDialDisplay

/// Surface B: Native macOS 26/27 Settings Window (`NavigationSplitView` + `NavigationStack` + `Form(.grouped)`).
/// - Crisp solid semantic `28x28pt` squircle icons on every row (matching macOS System Settings).
/// - Unified bordered control language (`NativeBorderedPopUp` + `.bordered` buttons + `.regular` switches & sliders).
/// - Full live multi-language support (System / 简体中文 / English).
struct SettingsWindowView: View {
    @Bindable var displayManager: DisplayManager
    @Bindable var presetStore: ScenePresetStore
    @Bindable var preferences: AppPreferences
    @Bindable var uiState: PanelUIState
    @Bindable var mediaKeyInterceptor: MediaKeyInterceptor
    @Bindable var brightnessSync: BrightnessSyncController
    @Bindable var sceneAutomation: SceneAutomationController

    let onPreviewHUD: () -> Void
    let onLanguageChanged: () -> Void
    let onQuit: () -> Void

    let sliderTrackWidth: CGFloat = 200
    let sliderReadoutWidth: CGFloat = 42

    var presetSymbols: [(symbol: String, title: String)] {
        [
            ("sun.max", L10n.ui("日光", en: "Daylight")),
            ("eye", L10n.ui("护眼", en: "Eye Care")),
            ("swatchpalette", L10n.ui("色域", en: "Color Gamut")),
            ("thermometer.medium", L10n.ui("色温", en: "Color Temp")),
            ("film", L10n.ui("影音", en: "Cinema")),
            ("dial.medium", L10n.ui("旋钮", en: "Dial")),
            ("moon.stars", L10n.ui("夜间", en: "Night")),
            ("desktopcomputer", L10n.ui("办公", en: "Workspace")),
            ("book", L10n.ui("阅读", en: "Reading"))
        ]
    }

    private var resolvedDestination: SidebarDestination {
        if let current = uiState.selectedDestination {
            switch current {
            case .externalDisplay(let id):
                if displayManager.displays.contains(where: { $0.id == id }) {
                    return current
                }
            case .builtInDisplay:
                if displayManager.builtInDisplay.isAvailable {
                    return .builtInDisplay
                }
            default:
                return current
            }
        }
        if let first = displayManager.selectedDisplay {
            return .externalDisplay(first.id)
        }
        if displayManager.builtInDisplay.isAvailable {
            return .builtInDisplay
        }
        return .general
    }

    private var activeNavigationTitle: String {
        switch resolvedDestination {
        case .builtInDisplay:
            return displayManager.builtInDisplay.displayName
        case .externalDisplay(let id):
            return displayManager.displays.first(where: { $0.id == id })?.displayName
                ?? L10n.ui("外接显示器", en: "External Display")
        case .general:
            return L10n.ui("通用", en: "General")
        case .presets:
            return L10n.ui("场景预设", en: "Scene Presets")
        case .keyboardAudio:
            return L10n.ui("键盘与音频", en: "Keyboard & Audio")
        case .about:
            return L10n.ui("关于 LumaDial", en: "About LumaDial")
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $uiState.selectedDestination) {
                Section(L10n.ui("显示器", en: "Displays")) {
                    if displayManager.builtInDisplay.isAvailable {
                        Label(displayManager.builtInDisplay.displayName, systemImage: "laptopcomputer")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 13.5))
                            .tag(SidebarDestination.builtInDisplay)
                    }

                    ForEach(displayManager.displays) { ext in
                        Label(ext.displayName, systemImage: "display")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 13.5))
                            .tag(SidebarDestination.externalDisplay(ext.id))
                    }
                }

                Section(L10n.ui("设置", en: "Settings")) {
                    ForEach(SettingsNavItem.allCases) { item in
                        Label(item.localizedTitle, systemImage: item.symbolName)
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 13.5))
                            .tag(item.destination)
                    }
                }
            }
            .onChange(of: uiState.selectedDestination) { _, destination in
                if case .externalDisplay(let id) = destination { displayManager.selectedDisplayID = id }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 176, ideal: 186, max: 214)
        } detail: {
            NavigationStack {
                Form {
                    detailSections
                }
                .formStyle(.grouped)
                .navigationTitle(activeNavigationTitle)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await displayManager.rediscoverDisplays() }
                        } label: {
                            if displayManager.isDiscovering {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(L10n.ui("检测显示器", en: "Detect Displays"), systemImage: "arrow.clockwise")
                            }
                        }
                        .help(L10n.ui("检测已连接的外接显示器", en: "Scan for connected external displays"))
                        .disabled(displayManager.isDiscovering)
                    }
                }
            }
            .id(resolvedDestination)
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    @ViewBuilder
    private var detailSections: some View {
        switch resolvedDestination {
        case .builtInDisplay:
            builtinDisplaySections
        case .externalDisplay(let id):
            if let ext = displayManager.displays.first(where: { $0.id == id }) {
                externalDisplaySections(ext)
                    .disabled(ext.isResetting || !ext.hasCompletedInitialProbe)
            } else {
                builtinDisplaySections
            }
        case .general:
            generalSettingsSections
        case .presets:
            presetsSettingsSections
        case .keyboardAudio:
            keyboardAudioSettingsSections
        case .about:
            aboutSettingsSections
        }
    }

    // MARK: - Unified Row Helpers (Solid Semantic Icons + Bordered Native Controls)

    func presetIDPickerRow(
        symbol: String,
        color: Color,
        label: String,
        selection: Binding<UUID>
    ) -> some View {
        SettingsRowLayout(symbol: symbol, color: color, title: label, showCaption: false) {
            NativeBorderedPopUp(
                options: presetStore.presets.map { .init(value: $0.id, title: $0.localizedName) },
                selection: selection
            )
        }
    }

    func hourPickerRow(
        symbol: String,
        color: Color,
        label: String,
        selection: Binding<Int>
    ) -> some View {
        SettingsRowLayout(symbol: symbol, color: color, title: label, showCaption: false) {
            NativeBorderedPopUp(
                options: (0..<24).map { .init(value: $0, title: String(format: "%02d:00", $0)) },
                selection: selection
            )
        }
    }

    func popupPickerRow(
        symbol: String,
        color: Color,
        label: String,
        selection: Binding<UInt8>,
        options: [VCPOption],
        isDisabled: Bool
    ) -> some View {
        SettingsRowLayout(symbol: symbol, color: color, title: label, showCaption: false) {
            NativeBorderedPopUp(
                options: options.map { .init(value: $0.value, title: $0.localizedTitle) },
                selection: selection,
                isDisabled: isDisabled
            )
        }
        .opacity(isDisabled ? 0.52 : 1.0)
    }

    func settingsSliderRow(
        symbol: String,
        color: Color,
        label: String,
        value: Int,
        range: ClosedRange<Int>,
        isDisabled: Bool,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        SettingsRowLayout(symbol: symbol, color: color, title: label, showCaption: false) {
            HStack(spacing: 10) {
                Slider(
                    value: Binding(
                        get: { Double(value) },
                        set: { newVal in
                            let rounded = Int(newVal.rounded())
                            if rounded != value {
                                onChange(rounded)
                            }
                        }
                    ),
                    in: Double(range.lowerBound)...Double(range.upperBound)
                )
                .controlSize(.regular)
                .frame(width: sliderTrackWidth)
                .disabled(isDisabled)

                let displayPercent = ExternalDisplayController.percentage(value: value, maxValue: range.upperBound)
                Text("\(displayPercent)%")
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: sliderReadoutWidth, alignment: .trailing)
            }
        }
        .opacity(isDisabled ? 0.52 : 1.0)
    }

    func iconSwitchRow(
        symbol: String,
        color: Color,
        title: String,
        caption: String,
        isBusy: Bool = false,
        isDisabled: Bool = false,
        isOn: Binding<Bool>
    ) -> some View {
        SettingsRowLayout(
            symbol: symbol,
            color: color,
            title: title,
            caption: caption,
            showCaption: preferences.showHelpCaptions
        ) {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().controlSize(.small)
                }
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.regular)
                    .disabled(isBusy || isDisabled)
            }
        }
        .opacity(isDisabled ? 0.5 : 1.0)
    }

    func iconActionRow(
        symbol: String,
        color: Color,
        title: String,
        caption: String,
        buttonTitle: String,
        isDestructive: Bool = false,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        SettingsRowLayout(
            symbol: symbol,
            color: color,
            title: title,
            caption: caption,
            showCaption: preferences.showHelpCaptions
        ) {
            Button(role: isDestructive ? .destructive : nil, action: action) {
                if isBusy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L10n.ui("检测中", en: "Scanning"))
                    }
                } else {
                    Text(buttonTitle)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(isBusy)
        }
    }

    func iconInfoRow(
        symbol: String,
        color: Color,
        title: String,
        trailing: String,
        caption: String? = nil
    ) -> some View {
        SettingsRowLayout(
            symbol: symbol,
            color: color,
            title: title,
            caption: caption,
            showCaption: preferences.showHelpCaptions
        ) {
            Text(trailing)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
