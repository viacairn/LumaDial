import SwiftUI
import AppKit
import LumaDialDDC
import LumaDialDisplay

/// Built-in and connected external display detail sections for `SettingsWindowView`.
extension SettingsWindowView {
    // MARK: - 1. Built-in Display

    @ViewBuilder
    var builtinDisplaySections: some View {
        Section(L10n.ui("内置显示器", en: "Built-in Display")) {
            settingsSliderRow(
                symbol: "sun.max.fill",
                color: .orange,
                label: L10n.ui("屏幕亮度", en: "Brightness"),
                value: displayManager.builtInDisplay.brightness,
                range: 0...100,
                isDisabled: !displayManager.builtInDisplay.isAvailable
            ) { newVal in
                displayManager.builtInDisplay.setBrightness(newVal)
            }

            iconActionRow(
                symbol: "gearshape.fill",
                color: .gray,
                title: L10n.ui("系统显示器设置", en: "System Display Settings"),
                caption: L10n.ui(
                    "前往 macOS 系统设置调整排列位置、缩放分辨率与原彩显示。",
                    en: "Open macOS System Settings to adjust arrangement, scaling, and True Tone."
                ),
                buttonTitle: L10n.ui("前往系统设置", en: "Open System Settings")
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    // MARK: - 2. Connected External Display

    @ViewBuilder
    func externalDisplaySections(_ display: ExternalDisplayController) -> some View {
        if display.supportsHDR || display.isSoftwareDimmingOnly {
            Section(L10n.ui("显示模式与兼容状态", en: "Display Mode & Compatibility")) {
                if display.isSoftwareDimmingOnly {
                    iconInfoRow(
                        symbol: "exclamationmark.triangle.fill",
                        color: .orange,
                        title: L10n.ui("软件调光兼容模式", en: "Software Dimming Fallback"),
                        trailing: display.profile.brand.localizedName,
                        caption: display.lastErrorMessage ?? L10n.ui(
                            "未检测到硬件 DDC/CI 通道（可能经由无 I²C 透传的扩展坞或显示器关闭了 DDC/CI），当前自动通过软件调光控制亮度。",
                            en: "No hardware DDC/CI channel detected (e.g., dock without I²C passthrough or DDC/CI disabled in monitor OSD). Using smooth software dimming."
                        )
                    )
                }

                if display.supportsHDR {
                    iconSwitchRow(
                        symbol: "sparkles.tv",
                        color: .indigo,
                        title: L10n.ui("高动态范围 (HDR)", en: "High Dynamic Range (HDR)"),
                        caption: L10n.ui(
                            "开启后由显示器固件接管动态背光（硬件对比度与色温锁定），LumaDial 自动启用平滑软件调光。",
                            en: "While HDR is active, the monitor locks hardware contrast and color presets and LumaDial switches to smooth software dimming."
                        ),
                        isBusy: display.isTogglingHDR,
                        isOn: Binding(
                            get: { display.isHDREnabled },
                            set: { display.setHDREnabled($0) }
                        )
                    )
                }
            }
        }

        Section(L10n.ui("画面与色彩", en: "Picture & Color")) {
            settingsSliderRow(
                symbol: "sun.max.fill",
                color: .orange,
                label: display.isHardwarePictureLocked
                    ? L10n.ui("亮度（软件调光）", en: "Brightness (Software)")
                    : L10n.ui("亮度", en: "Brightness"),
                value: display.effectiveBrightness,
                range: 0...display.effectiveMaxBrightness,
                isDisabled: false
            ) { display.setBrightness($0) }

            if !display.isSoftwareDimmingOnly {
                settingsSliderRow(
                    symbol: "circle.lefthalf.filled",
                    color: .indigo,
                    label: L10n.ui("对比度", en: "Contrast"),
                    value: display.contrast,
                    range: 0...display.maxContrast,
                    isDisabled: display.isHardwarePictureLocked
                ) { display.setContrast($0) }

                if !display.displayModeOptions.isEmpty {
                    popupPickerRow(
                        symbol: "slider.horizontal.below.rectangle",
                        color: .purple,
                        label: L10n.ui("情景模式", en: "Picture Mode"),
                        selection: Binding(
                            get: { display.displayMode },
                            set: { display.setDisplayMode($0) }
                        ),
                        options: display.displayModeOptions,
                        isDisabled: display.isHardwarePictureLocked
                    )
                }

                if !display.colorPresetOptions.isEmpty {
                    popupPickerRow(
                        symbol: "thermometer.medium",
                        color: .orange,
                        label: L10n.ui("色温预设", en: "Color Preset"),
                        selection: Binding(
                            get: { display.colorPreset },
                            set: { display.setColorPreset($0) }
                        ),
                        options: display.colorPresetOptions,
                        isDisabled: display.isHardwarePictureLocked
                    )
                }

                settingsSliderRow(
                    symbol: "drop.fill",
                    color: .red,
                    label: L10n.ui("红色增益", en: "Red Gain"),
                    value: display.redGain,
                    range: 0...100,
                    isDisabled: display.isHardwarePictureLocked
                ) { display.setRedGain($0) }

                settingsSliderRow(
                    symbol: "drop.fill",
                    color: .green,
                    label: L10n.ui("绿色增益", en: "Green Gain"),
                    value: display.greenGain,
                    range: 0...100,
                    isDisabled: display.isHardwarePictureLocked
                ) { display.setGreenGain($0) }

                settingsSliderRow(
                    symbol: "drop.fill",
                    color: .blue,
                    label: L10n.ui("蓝色增益", en: "Blue Gain"),
                    value: display.blueGain,
                    range: 0...100,
                    isDisabled: display.isHardwarePictureLocked
                ) { display.setBlueGain($0) }

                iconActionRow(
                    symbol: "arrow.counterclockwise",
                    color: .gray,
                    title: L10n.ui("重置色彩与亮度默认", en: "Reset Color & Brightness"),
                    caption: L10n.ui(
                        "向显示器发送标准 VCP 亮度、对比度与色彩增益复位指令。",
                        en: "Send standard VCP commands to restore default brightness, contrast, and RGB gains."
                    ),
                    buttonTitle: L10n.ui("重置默认值", en: "Reset Defaults")
                ) {
                    if ConfirmationAlerts.confirm(
                        title: L10n.ui(
                            "重置 \(display.displayName) 的色彩与亮度对比度默认值？",
                            en: "Reset picture and color defaults on \(display.displayName)?"
                        ),
                        message: L10n.ui(
                            "将向显示器发送标准 VCP 色彩与亮度对比度复位指令。",
                            en: "Standard VCP luminance/contrast and color reset commands will be sent to this monitor."
                        ),
                        confirmTitle: L10n.ui("重置默认值", en: "Reset Defaults")
                    ) {
                        display.triggerReset(VCPCode.restoreLuminanceContrast)
                        display.triggerReset(VCPCode.restoreColorDefaults)
                    }
                }
            }
        }

        Section(L10n.ui("连接与硬件维护", en: "Connection & Hardware")) {
            if !display.inputSourceOptions.isEmpty {
                popupPickerRow(
                    symbol: "cable.connector.horizontal",
                    color: .teal,
                    label: L10n.ui("当前输入源", en: "Input Source"),
                    selection: Binding(
                        get: { display.inputSource },
                        set: { newSource in
                            guard newSource != display.inputSource else { return }
                            let title = display.profile.inputSources[newSource]?.localizedTitle
                                ?? String(format: "0x%02X", newSource)
                            if ConfirmationAlerts.confirm(
                                title: L10n.ui(
                                    "切换 \(display.displayName) 输入源至 \(title)？",
                                    en: "Switch \(display.displayName) input source to \(title)?"
                                ),
                                message: L10n.ui(
                                    "切换后当前 Mac 可能会失去该显示器画面。",
                                    en: "Your Mac may lose video signal on this display after switching."
                                ),
                                confirmTitle: L10n.ui("切换输入源", en: "Switch Input")
                            ) {
                                display.setInputSource(newSource)
                            }
                        }
                    ),
                    options: display.inputSourceOptions,
                    isDisabled: false
                )
            }

            iconInfoRow(
                symbol: "checkmark.shield.fill",
                color: display.isSoftwareDimmingOnly ? .orange : .green,
                title: L10n.ui("品牌适配配置", en: "Brand Profile"),
                trailing: display.profile.brand.localizedName,
                caption: display.profile.localizedCompatibilityNote ?? L10n.ui(
                    "已启用标准 VESA MCCS 2.2 动态能力探测。",
                    en: "Using standard VESA MCCS 2.2 dynamic capabilities discovery."
                )
            )

            iconInfoRow(
                symbol: "cpu",
                color: .gray,
                title: L10n.ui("硬件状态", en: "Hardware Info"),
                trailing: hardwareSummary(for: display)
            )

            iconActionRow(
                symbol: display.isSoftwareDimmingOnly
                    ? "arrow.clockwise"
                    : "exclamationmark.arrow.trianglehead.counterclockwise.rotate.90",
                color: display.isSoftwareDimmingOnly ? .blue : .red,
                title: display.isSoftwareDimmingOnly
                    ? L10n.ui("外接显示器检测", en: "Detect External Displays")
                    : L10n.ui("恢复出厂设置", en: "Factory Reset"),
                caption: display.isSoftwareDimmingOnly
                    ? L10n.ui(
                        "重新检查显示器 DDC/CI 通信通道与连接状态。",
                        en: "Re-scan DDC/CI channels and display connection status."
                    )
                    : L10n.ui(
                        "将显示器所有自定义参数重置为出厂默认值，此操作不可撤销。",
                        en: "Restore all monitor settings to factory defaults. This cannot be undone."
                    ),
                buttonTitle: display.isSoftwareDimmingOnly
                    ? L10n.ui("检测显示器", en: "Detect Displays")
                    : L10n.ui("恢复出厂设置", en: "Factory Reset"),
                isDestructive: !display.isSoftwareDimmingOnly,
                isBusy: display.isSoftwareDimmingOnly && displayManager.isDiscovering
            ) {
                if display.isSoftwareDimmingOnly {
                    Task { await displayManager.rediscoverDisplays() }
                } else if ConfirmationAlerts.confirm(
                    title: L10n.ui(
                        "将 \(display.displayName) 恢复出厂设置？",
                        en: "Factory reset \(display.displayName)?"
                    ),
                    message: L10n.ui(
                        "显示器的所有自定义亮度、色彩与菜单配置将被重置为出厂状态，此操作不可撤销。",
                        en: "All custom brightness, color, and OSD settings on this monitor will be erased. This cannot be undone."
                    ),
                    confirmTitle: L10n.ui("恢复出厂设置", en: "Factory Reset"),
                    isDestructive: true
                ) {
                    display.triggerReset(VCPCode.restoreFactoryDefaults)
                }
            }
        }
    }

    private func hardwareSummary(for display: ExternalDisplayController) -> String {
        var parts: [String] = []
        if let fw = display.firmwareLevel {
            parts.append(L10n.ui(
                String(format: "固件 0x%04X", fw),
                en: String(format: "FW 0x%04X", fw)
            ))
        }
        if let mccs = display.mccsVersion ?? display.capabilities?.mccsVersion {
            parts.append("MCCS \(mccs)")
        }
        if let hours = display.usageHours {
            parts.append(L10n.ui("通电 \(hours) 小时", en: "\(hours)h On"))
        }
        if parts.isEmpty {
            parts.append(display.isSoftwareDimmingOnly
                ? L10n.ui("无 DDC 通道", en: "No DDC Channel")
                : L10n.ui("序列号 \(display.serialNumber)", en: "SN \(display.serialNumber)"))
        }
        return parts.joined(separator: " · ")
    }
}
