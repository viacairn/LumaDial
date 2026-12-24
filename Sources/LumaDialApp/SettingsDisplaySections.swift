import SwiftUI
import AppKit
import LumaDialDDC
import LumaDialDisplay

/// Built-in and connected external display detail sections for `SettingsWindowView`.
extension SettingsWindowView {
    // MARK: - 1. Built-in Display

    @ViewBuilder
    var builtinDisplaySections: some View {
        let builtin = displayManager.builtInDisplay

        Section(L10n.ui("亮度", en: "Brightness")) {
            settingsSliderRow(
                symbol: "sun.max.fill",
                color: .orange,
                label: L10n.ui("屏幕亮度", en: "Brightness"),
                value: builtin.brightness,
                range: 0...100,
                isDisabled: !builtin.isAvailable
            ) { newVal in
                builtin.setBrightness(newVal)
            }
        }
        .onAppear {
            builtin.refresh()
        }

        if builtin.supportsTrueTone || builtin.supportsNightShift {
            Section(L10n.ui("显示与色彩", en: "Display & Color")) {
                if builtin.supportsTrueTone {
                    iconSwitchRow(
                        symbol: "sun.horizon.fill",
                        color: .blue,
                        title: L10n.ui("原彩显示 (True Tone)", en: "True Tone"),
                        caption: L10n.ui(
                            "根据环境光线自动微调白平衡，让画面色彩更自然。",
                            en: "Automatically adapt display white balance to match ambient lighting."
                        ),
                        isOn: Binding(
                            get: { builtin.isTrueToneEnabled },
                            set: { builtin.setTrueToneEnabled($0) }
                        )
                    )
                }

                if builtin.supportsNightShift {
                    iconSwitchRow(
                        symbol: "moon.stars.fill",
                        color: .indigo,
                        title: L10n.ui("夜览模式 (Night Shift)", en: "Night Shift"),
                        caption: L10n.ui(
                            "将屏幕色温调暖以缓解夜间用眼疲劳（全局作用于所有显示器）。",
                            en: "Shift colors toward the warmer end of the spectrum at night (applies across all displays)."
                        ),
                        isOn: Binding(
                            get: { builtin.isNightShiftEnabled },
                            set: { builtin.setNightShiftEnabled($0) }
                        )
                    )

                    if builtin.isNightShiftEnabled {
                        settingsSliderRow(
                            symbol: "thermometer.sun.fill",
                            color: .orange,
                            label: L10n.ui("夜览色温强度", en: "Night Shift Warmth"),
                            value: builtin.nightShiftStrength,
                            range: 0...100,
                            isDisabled: false
                        ) { newVal in
                            builtin.setNightShiftStrength(newVal)
                        }
                    }
                }
            }
        }

        if !builtin.availableScaledModes.isEmpty {
            Section(L10n.ui("显示模式", en: "Display Mode")) {
                SettingsRowLayout(
                    symbol: "aspectratio.fill",
                    color: .blue,
                    title: L10n.ui("缩放分辨率", en: "Scaled Resolution"),
                    showCaption: false
                ) {
                    NativeBorderedPopUp(
                        options: builtin.availableScaledModes.map { .init(value: $0.id, title: $0.title) },
                        selection: Binding(
                            get: { builtin.currentScaledModeID },
                            set: { builtin.setScaledMode(id: $0) }
                        )
                    )
                }
            }
        }

        Section(L10n.ui("硬件与系统", en: "Hardware & System")) {
            iconInfoRow(
                symbol: "cpu",
                color: .gray,
                title: L10n.ui("显示规格", en: "Display Specs"),
                trailing: builtin.hardwareSpecSummary,
                caption: builtin.hardwareSpecDetailCaption
            )

            iconActionRow(
                symbol: "gearshape.fill",
                color: .gray,
                title: L10n.ui("系统显示器设置", en: "System Display Settings"),
                caption: L10n.ui(
                    "前往 macOS 系统设置调整显示器排列、色彩描述文件与参考模式。",
                    en: "Open macOS System Settings to adjust arrangement, profiles, and presets."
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
        Section(L10n.ui("亮度", en: "Brightness")) {
            settingsSliderRow(
                symbol: "sun.max.fill",
                color: .orange,
                label: display.usesSoftwareDimmingOverlay
                    ? L10n.ui("亮度（软件调光）", en: "Brightness (Software)")
                    : L10n.ui("亮度", en: "Brightness"),
                value: display.effectiveBrightness,
                range: 0...display.effectiveMaxBrightness,
                isDisabled: false
            ) { display.setBrightness($0) }

            if let message = display.lastWriteError {
                SettingsRowLayout(
                    symbol: "exclamationmark.circle.fill",
                    color: .red,
                    title: L10n.ui("控制写入失败", en: "Control Write Failed"),
                    caption: message,
                    showCaption: true
                ) {
                    EmptyView()
                }
            }
            if display.isSoftwareDimmingOnly && !display.usesSystemBrightness {
                iconInfoRow(
                    symbol: "exclamationmark.triangle.fill",
                    color: .orange,
                    title: L10n.ui("软件调光兼容模式", en: "Software Dimming Fallback"),
                    trailing: display.profile.brand.localizedName,
                    caption: display.lastErrorMessage
                )
            }
        }
        .onAppear {
            display.refreshSystemBrightness()
            Task {
                await display.refreshIfStale(minInterval: 10.0, includeExtended: true)
            }
        }

        if display.supportsHDR || !display.isSoftwareDimmingOnly {
            Section(L10n.ui("画面与色彩", en: "Picture & Color")) {
                if display.supportsHDR {
                    SettingsRowLayout(
                        symbol: "sparkles.tv",
                        color: .indigo,
                        title: L10n.ui("高动态范围 (HDR)", en: "High Dynamic Range (HDR)"),
                        showCaption: false
                    ) {
                        HStack(spacing: 8) {
                            if display.isTogglingHDR {
                                ProgressView().controlSize(.small)
                            }
                            Toggle("", isOn: Binding(
                                get: { display.isHDREnabled },
                                set: { display.setHDREnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.regular)
                            .disabled(display.isTogglingHDR)
                        }
                    }
                }

                if !display.isSoftwareDimmingOnly {
                    if display.isHDREnabled {
                        SettingsRowLayout(
                            symbol: "lock.fill",
                            color: .orange,
                            title: L10n.ui("画面与色彩设置", en: "Picture & Color Controls"),
                            showCaption: false
                        ) {
                            Text(L10n.ui("已被 HDR 模式锁定", en: "Locked by HDR Mode"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        settingsSliderRow(
                            symbol: "circle.lefthalf.filled",
                            color: .indigo,
                            label: L10n.ui("对比度", en: "Contrast"),
                            value: display.contrast,
                            range: 0...display.maxContrast,
                            isDisabled: display.isHardwarePictureLocked || display.isChangingPicture || !display.supportsContrast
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
                            isDisabled: display.isHardwarePictureLocked || display.isChangingPicture || !display.supportsRGBControl(VCPCode.redGain)
                        ) { display.setRedGain($0) }

                        settingsSliderRow(
                            symbol: "drop.fill",
                            color: .green,
                            label: L10n.ui("绿色增益", en: "Green Gain"),
                            value: display.greenGain,
                            range: 0...100,
                            isDisabled: display.isHardwarePictureLocked || display.isChangingPicture || !display.supportsRGBControl(VCPCode.greenGain)
                        ) { display.setGreenGain($0) }

                        settingsSliderRow(
                            symbol: "drop.fill",
                            color: .blue,
                            label: L10n.ui("蓝色增益", en: "Blue Gain"),
                            value: display.blueGain,
                            range: 0...100,
                            isDisabled: display.isHardwarePictureLocked || display.isChangingPicture || !display.supportsRGBControl(VCPCode.blueGain)
                        ) { display.setBlueGain($0) }

                        if display.supportsBlackLevel {
                            DisclosureGroup {
                                settingsSliderRow(
                                    symbol: "circle.bottomhalf.filled",
                                    color: .red,
                                    label: L10n.ui("红色黑场电平", en: "Red Black Level"),
                                    value: display.redBlackLevel,
                                    range: 0...100,
                                    isDisabled: display.isHardwarePictureLocked || display.isChangingPicture
                                ) { display.setRedBlackLevel($0) }

                                settingsSliderRow(
                                    symbol: "circle.bottomhalf.filled",
                                    color: .green,
                                    label: L10n.ui("绿色黑场电平", en: "Green Black Level"),
                                    value: display.greenBlackLevel,
                                    range: 0...100,
                                    isDisabled: display.isHardwarePictureLocked || display.isChangingPicture
                                ) { display.setGreenBlackLevel($0) }

                                settingsSliderRow(
                                    symbol: "circle.bottomhalf.filled",
                                    color: .blue,
                                    label: L10n.ui("蓝色黑场电平", en: "Blue Black Level"),
                                    value: display.blueBlackLevel,
                                    range: 0...100,
                                    isDisabled: display.isHardwarePictureLocked || display.isChangingPicture
                                ) { display.setBlueBlackLevel($0) }
                            } label: {
                                SettingsRowLayout(
                                    symbol: "slider.horizontal.3",
                                    color: .gray,
                                    title: L10n.ui("暗部黑场平衡 (RGB Black Level)", en: "RGB Black Level"),
                                    showCaption: false
                                ) {
                                    EmptyView()
                                }
                            }
                        }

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
                                display.triggerResets([
                                    VCPCode.restoreLuminanceContrast,
                                    VCPCode.restoreColorDefaults
                                ])
                            }
                        }
                    }
                }
            }
        }

        if !display.isSoftwareDimmingOnly
            && (!display.inputSourceOptions.isEmpty
                || !display.scalingOptions.isEmpty
                || !display.osdLanguageOptions.isEmpty
                || display.supportsOSDLock) {
            Section(L10n.ui("输入与显示器", en: "Input & Display")) {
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

                if !display.scalingOptions.isEmpty {
                    popupPickerRow(
                        symbol: "aspectratio.fill",
                        color: .blue,
                        label: L10n.ui("画面缩放比例", en: "Display Scaling"),
                        selection: Binding(
                            get: { display.displayScaling },
                            set: { display.setDisplayScaling($0) }
                        ),
                        options: display.scalingOptions,
                        isDisabled: false
                    )
                }

                if !display.osdLanguageOptions.isEmpty {
                    popupPickerRow(
                        symbol: "character.bubble.fill",
                        color: .teal,
                        label: L10n.ui("显示器菜单语言", en: "Monitor OSD Language"),
                        selection: Binding(
                            get: { display.osdLanguage },
                            set: { display.setOSDLanguage($0) }
                        ),
                        options: display.osdLanguageOptions,
                        isDisabled: false
                    )
                }

                if display.supportsOSDLock {
                    iconSwitchRow(
                        symbol: "lock.rectangle.fill",
                        color: .orange,
                        title: L10n.ui("锁定机身按键 (OSD 锁)", en: "Lock Monitor Buttons (OSD)"),
                        caption: L10n.ui(
                            "锁定显示器物理按键与摇杆，防止日常误触。",
                            en: "Lock physical monitor buttons and joystick to prevent accidental presses."
                        ),
                        isOn: Binding(
                            get: { display.osdLocked },
                            set: { display.setOSDLocked($0) }
                        )
                    )
                }
            }
        }

        Section(L10n.ui("硬件与维护", en: "Hardware & Maintenance")) {
            iconInfoRow(
                symbol: "cpu",
                color: .gray,
                title: L10n.ui("硬件状态", en: "Hardware Info"),
                trailing: hardwareSummary(for: display)
            )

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
                isBusy: display.isResetting || (display.isSoftwareDimmingOnly && displayManager.isDiscovering)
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
        if let hz = display.refreshRateHz {
            parts.append(String(format: "%.2f Hz", hz))
        }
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
