import SwiftUI
import AppKit
import LumaDialDDC
import LumaDialDisplay

/// General, Scene Presets, Keyboard & Audio, and About detail sections + push subpages for `SettingsWindowView`.
extension SettingsWindowView {
    // MARK: - 3. General

    @ViewBuilder
    var generalSettingsSections: some View {
        Section(L10n.ui("启动与界面", en: "Startup & Interface")) {
            iconSwitchRow(
                symbol: "power",
                color: .green,
                title: L10n.ui("登录时自动启动", en: "Launch at Login"),
                caption: L10n.ui(
                    "进入 macOS 桌面后自动在右上角菜单栏驻留 LumaDial。",
                    en: "Automatically launch LumaDial in the menu bar when you sign in to macOS."
                ),
                isOn: $preferences.launchAtLogin
            )

            SettingsRowLayout(
                symbol: "globe",
                color: .blue,
                title: L10n.ui("界面语言", en: "Language"),
                caption: L10n.ui(
                    "选择 LumaDial 界面语言，切换后立即生效。",
                    en: "Choose the display language for LumaDial. Changes apply immediately."
                ),
                showCaption: preferences.showHelpCaptions
            ) {
                NativeBorderedPopUp(
                    options: AppLanguage.allCases.map { .init(value: $0, title: $0.localizedTitle) },
                    selection: Binding(
                        get: { preferences.language },
                        set: { newLang in
                            preferences.language = newLang
                            onLanguageChanged()
                        }
                    )
                )
            }

            iconSwitchRow(
                symbol: "text.bubble.fill",
                color: .blue,
                title: L10n.ui("显示设置项说明提示", en: "Show Setting Descriptions"),
                caption: L10n.ui(
                    "在各设置项标题下方展示简明功能说明，关闭后界面更紧凑。",
                    en: "Show concise helper descriptions below settings titles. Turn off for a more compact layout."
                ),
                isOn: $preferences.showHelpCaptions
            )
        }

        Section(L10n.ui("菜单栏面板", en: "Menu Bar Panel")) {
            iconSwitchRow(
                symbol: "speaker.wave.2.fill",
                color: .teal,
                title: L10n.ui("显示外接显示器音量", en: "Show External Display Volume"),
                caption: L10n.ui(
                    "若平时仅使用 Mac 内置扬声器或 AirPods，关闭后菜单栏面板更精简。",
                    en: "Turn off for a cleaner menu bar panel if you mostly use MacBook speakers or AirPods."
                ),
                isOn: $preferences.showVolumeInMenuBar
            )

            iconSwitchRow(
                symbol: "laptopcomputer",
                color: .blue,
                title: L10n.ui("双屏时保留内置屏亮度滑杆", en: "Keep Built-in Brightness in Dual-Screen"),
                caption: L10n.ui(
                    "连接外接显示器后，仍在菜单栏面板内附带内置视网膜屏亮度调节。",
                    en: "Keep the MacBook Liquid Retina brightness slider accessible when external monitors are connected."
                ),
                isOn: $preferences.showBuiltInInMenuBar
            )
        }

        Section(L10n.ui("显示器联动与兼容", en: "Display Sync & Compatibility")) {
            iconSwitchRow(
                symbol: "sun.and.horizon.fill",
                color: .orange,
                title: L10n.ui("双屏亮度联动", en: "Dual-Display Brightness Sync"),
                caption: L10n.ui(
                    "当 MacBook 内置屏随环境光自动调光或手动调整亮度变化时，保持两块屏幕的相对亮度差同步调节外接显示器。",
                    en: "Follow MacBook built-in brightness changes (including ambient auto-brightness) and apply relative deltas to external monitors."
                ),
                isOn: Binding(
                    get: { preferences.enableBrightnessSync },
                    set: { newValue in
                        preferences.enableBrightnessSync = newValue
                        brightnessSync.syncState()
                    }
                )
            )

            iconSwitchRow(
                symbol: "waveform.path.ecg",
                color: .indigo,
                title: L10n.ui("稳健 DDC/CI 通信时序（兼容模式）", en: "Conservative DDC/CI Timing"),
                caption: L10n.ui(
                    "放宽 I²C 写入间隔并增加重试次数，提升 Samsung、EIZO 及雷雳扩展坞/KVM 链路下的稳定性。",
                    en: "Relax I²C write intervals and increase retries for Samsung, EIZO, and Thunderbolt dock/KVM chains."
                ),
                isOn: Binding(
                    get: { preferences.useConservativeDDCTiming },
                    set: { newValue in
                        preferences.useConservativeDDCTiming = newValue
                        displayManager.forceConservativeTiming = newValue
                    }
                )
            )

            iconActionRow(
                symbol: "arrow.clockwise",
                color: .blue,
                title: L10n.ui("外接显示器检测", en: "Detect External Displays"),
                caption: L10n.ui(
                    "手动刷新已连接的外接显示器列表与硬件控制通道。",
                    en: "Manually refresh connected external monitors and their DDC/CI channels."
                ),
                buttonTitle: L10n.ui("检测显示器", en: "Detect Displays"),
                isBusy: displayManager.isDiscovering
            ) {
                Task { await displayManager.rediscoverDisplays() }
            }
        }
    }

    // MARK: - 4. Scene Presets

    @ViewBuilder
    var presetsSettingsSections: some View {
        let profile = displayManager.selectedDisplay?.profile ?? .generic

        Section(L10n.ui("快捷场景预设", en: "Quick Scene Presets")) {
            ForEach(presetStore.presets) { preset in
                SettingsRowLayout(
                    symbol: preset.symbolName,
                    color: .blue,
                    title: preset.localizedName,
                    caption: preset.detailedSummary(in: profile),
                    showCaption: true
                ) {
                    HStack(spacing: 8) {
                        if let display = displayManager.selectedDisplay {
                            Button(L10n.ui("应用", en: "Apply")) {
                                display.applyScene(preset)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }

                        Button(L10n.ui("编辑", en: "Edit")) {
                            uiState.beginEditing(preset)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }
            }

            HStack {
                Button(L10n.ui("恢复默认场景", en: "Restore Defaults")) {
                    presetStore.resetBuiltInPresets()
                    sceneAutomation.sanitizePresetReferences()
                    uiState.cancelPresetEditor()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer()

                Button(L10n.ui("新增场景预设", en: "New Preset")) {
                    uiState.beginCreating(from: displayManager.selectedDisplay)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            .padding(.vertical, 3)
        }

        if uiState.isCreatingPreset || uiState.editingPresetID != nil {
            presetEditorSection(profile: profile)
        }

        Section(L10n.ui("外观自动切换", en: "Appearance Automation")) {
            iconSwitchRow(
                symbol: "circle.lefthalf.filled.inverse",
                color: .indigo,
                title: L10n.ui("跟随系统浅色/深色外观切换", en: "Match macOS Light / Dark Mode"),
                caption: L10n.ui(
                    "当 macOS 切换浅色或深色模式时，自动为外接显示器应用对应场景预设。",
                    en: "Automatically apply a scene preset whenever macOS switches between Light and Dark appearance."
                ),
                isOn: Binding(
                    get: { preferences.enableAppearanceAutoScene },
                    set: { newValue in
                        preferences.enableAppearanceAutoScene = newValue
                        sceneAutomation.syncState(applyImmediately: newValue)
                    }
                )
            )

            if preferences.enableAppearanceAutoScene {
                presetIDPickerRow(
                    symbol: "sun.max.fill",
                    color: .orange,
                    label: L10n.ui("浅色外观场景", en: "Light Mode Preset"),
                    selection: Binding(
                        get: { preferences.lightAppearancePresetID },
                        set: {
                            preferences.lightAppearancePresetID = $0
                            sceneAutomation.applyAppearanceScene()
                        }
                    )
                )

                presetIDPickerRow(
                    symbol: "moon.fill",
                    color: .purple,
                    label: L10n.ui("深色外观场景", en: "Dark Mode Preset"),
                    selection: Binding(
                        get: { preferences.darkAppearancePresetID },
                        set: {
                            preferences.darkAppearancePresetID = $0
                            sceneAutomation.applyAppearanceScene()
                        }
                    )
                )
            }
        }

        Section(L10n.ui("定时日夜切换", en: "Day / Night Schedule")) {
            iconSwitchRow(
                symbol: "clock.fill",
                color: .teal,
                title: L10n.ui("按日夜时间段定时切换", en: "Switch Automatically by Schedule"),
                caption: L10n.ui(
                    "到达设定的日间或夜间整点时，自动切换外接显示器场景。",
                    en: "Automatically switch external monitor scenes at your chosen daytime and nighttime hours."
                ),
                isOn: Binding(
                    get: { preferences.enableScheduledAutoScene },
                    set: { newValue in
                        preferences.enableScheduledAutoScene = newValue
                        sceneAutomation.syncState(applyImmediately: newValue)
                    }
                )
            )

            if preferences.enableScheduledAutoScene {
                hourPickerRow(
                    symbol: "sunrise.fill",
                    color: .orange,
                    label: L10n.ui("日间开始时间", en: "Daytime Starts At"),
                    selection: Binding(
                        get: { preferences.daySceneHour },
                        set: {
                            preferences.daySceneHour = $0
                            sceneAutomation.evaluateSchedule(forceApply: true)
                        }
                    )
                )

                presetIDPickerRow(
                    symbol: "sun.max.fill",
                    color: .orange,
                    label: L10n.ui("日间场景", en: "Daytime Preset"),
                    selection: Binding(
                        get: { preferences.dayScenePresetID },
                        set: {
                            preferences.dayScenePresetID = $0
                            sceneAutomation.evaluateSchedule(forceApply: true)
                        }
                    )
                )

                hourPickerRow(
                    symbol: "sunset.fill",
                    color: .indigo,
                    label: L10n.ui("夜间开始时间", en: "Nighttime Starts At"),
                    selection: Binding(
                        get: { preferences.nightSceneHour },
                        set: {
                            preferences.nightSceneHour = $0
                            sceneAutomation.evaluateSchedule(forceApply: true)
                        }
                    )
                )

                presetIDPickerRow(
                    symbol: "moon.stars.fill",
                    color: .purple,
                    label: L10n.ui("夜间场景", en: "Nighttime Preset"),
                    selection: Binding(
                        get: { preferences.nightScenePresetID },
                        set: {
                            preferences.nightScenePresetID = $0
                            sceneAutomation.evaluateSchedule(forceApply: true)
                        }
                    )
                )
            }
        }
    }

    @ViewBuilder
    private func presetEditorSection(profile: MonitorProfile) -> some View {
        let baseModes: [VCPOption] = {
            if let ext = displayManager.selectedDisplay, !ext.displayModeOptions.isEmpty {
                return ext.displayModeOptions
            }
            return profile.displayModes.values.sorted { $0.value < $1.value }
        }()
        let modeOptions: [VCPOption] = baseModes.contains(where: { $0.value == uiState.draftDisplayMode })
            ? baseModes
            : baseModes + [profile.displayModes[uiState.draftDisplayMode]
                ?? VCPOption(value: uiState.draftDisplayMode, title: String(format: "0x%02X", uiState.draftDisplayMode))]

        let baseColors: [VCPOption] = {
            if let ext = displayManager.selectedDisplay, !ext.colorPresetOptions.isEmpty {
                return ext.colorPresetOptions
            }
            return profile.colorPresets.values.sorted { $0.value < $1.value }
        }()
        let colorOptions: [VCPOption] = baseColors.contains(where: { $0.value == uiState.draftColorPreset })
            ? baseColors
            : baseColors + [profile.colorPresets[uiState.draftColorPreset]
                ?? VCPOption(value: uiState.draftColorPreset, title: String(format: "0x%02X", uiState.draftColorPreset))]

        let editingPreset = presetStore.presets.first { $0.id == uiState.editingPresetID }

        Section(
            uiState.isCreatingPreset
                ? L10n.ui("新建场景预设", en: "New Scene Preset")
                : L10n.ui(
                    "编辑场景：\(editingPreset?.localizedName ?? "")",
                    en: "Edit Preset: \(editingPreset?.localizedName ?? "")"
                )
        ) {
            SettingsRowLayout(
                symbol: "character.cursor.ibeam",
                color: .blue,
                title: L10n.ui("场景名称", en: "Name"),
                showCaption: false
            ) {
                TextField(L10n.ui("例如：日常 / 阅读 / 修图", en: "e.g., Daylight / Reading / Photo"), text: $uiState.draftName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.regular)
                    .frame(width: 200)
            }

            SettingsRowLayout(
                symbol: "sparkles",
                color: .purple,
                title: L10n.ui("图标", en: "Icon"),
                showCaption: false
            ) {
                NativeBorderedPopUp(
                    options: presetSymbols.map { .init(value: $0.symbol, title: $0.title, symbolName: $0.symbol) },
                    selection: $uiState.draftSymbol
                )
            }

            settingsSliderRow(
                symbol: "sun.max.fill",
                color: .orange,
                label: L10n.ui("目标亮度", en: "Brightness"),
                value: uiState.draftBrightness,
                range: 0...100,
                isDisabled: false
            ) { uiState.draftBrightness = $0 }

            settingsSliderRow(
                symbol: "circle.lefthalf.filled",
                color: .indigo,
                label: L10n.ui("目标对比度", en: "Contrast"),
                value: uiState.draftContrast,
                range: 0...100,
                isDisabled: false
            ) { uiState.draftContrast = $0 }

            popupPickerRow(
                symbol: "slider.horizontal.below.rectangle",
                color: .purple,
                label: L10n.ui("关联情景模式", en: "Picture Mode"),
                selection: $uiState.draftDisplayMode,
                options: modeOptions,
                isDisabled: false
            )

            popupPickerRow(
                symbol: "thermometer.medium",
                color: .orange,
                label: L10n.ui("关联色温预设", en: "Color Preset"),
                selection: $uiState.draftColorPreset,
                options: colorOptions,
                isDisabled: false
            )

            HStack(spacing: 10) {
                if let editing = editingPreset, !editing.isBuiltIn {
                    Button(L10n.ui("删除此场景", en: "Delete Preset"), role: .destructive) {
                        presetStore.deletePreset(id: editing.id)
                        sceneAutomation.sanitizePresetReferences()
                        uiState.cancelPresetEditor()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                Spacer()

                Button(L10n.ui("取消", en: "Cancel")) {
                    uiState.cancelPresetEditor()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button(L10n.ui("保存场景", en: "Save Preset")) {
                    let trimmed = String(uiState.draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
                    guard !trimmed.isEmpty else { return }
                    if uiState.isCreatingPreset {
                        presetStore.addPreset(ScenePreset(
                            name: trimmed,
                            symbolName: uiState.draftSymbol,
                            brightness: uiState.draftBrightness,
                            contrast: uiState.draftContrast,
                            colorPreset: uiState.draftColorPreset,
                            displayMode: uiState.draftDisplayMode,
                            isBuiltIn: false
                        ))
                    } else if var existing = editingPreset {
                        if !(existing.isBuiltIn && trimmed == existing.localizedName) {
                            existing.name = trimmed
                        }
                        existing.symbolName = uiState.draftSymbol
                        existing.brightness = uiState.draftBrightness
                        existing.contrast = uiState.draftContrast
                        existing.colorPreset = uiState.draftColorPreset
                        existing.displayMode = uiState.draftDisplayMode
                        presetStore.updatePreset(existing)
                    }
                    uiState.cancelPresetEditor()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(uiState.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.vertical, 3)
        }
    }

    // MARK: - 5. Keyboard & Audio (Permission-Gated & Cleanly Separated by Domain)

    @ViewBuilder
    var keyboardAudioSettingsSections: some View {
        let isTrusted = mediaKeyInterceptor.isAccessibilityTrusted
        let wantsTap = preferences.enableBrightnessKeys || preferences.enableVolumeKeysForExternalAudio
        let tapStartFailed = isTrusted && wantsTap && !mediaKeyInterceptor.isTapActive

        if !isTrusted {
            Section(L10n.ui("系统权限", en: "Permissions")) {
                iconActionRow(
                    symbol: "lock.shield.fill",
                    color: .orange,
                    title: L10n.ui("需要辅助功能权限", en: "Accessibility Permission Required"),
                    caption: L10n.ui(
                        "macOS 强制要求授予「辅助功能」权限后才能拦截 F1/F2 与 F10–F12 系统功能键；未授权前下方快捷键开关保持锁定。",
                        en: "macOS requires Accessibility permission to intercept F1/F2 and F10–F12 media keys. Media key switches stay locked until granted."
                    ),
                    buttonTitle: L10n.ui("前往授权", en: "Grant Access")
                ) {
                    mediaKeyInterceptor.requestAccessibilityPermission()
                }
            }
        } else if tapStartFailed {
            Section(L10n.ui("系统权限", en: "Permissions")) {
                iconActionRow(
                    symbol: "exclamationmark.triangle.fill",
                    color: .orange,
                    title: L10n.ui("快捷键监听未生效", en: "Media Key Listener Inactive"),
                    caption: mediaKeyInterceptor.lastStatusNote ?? L10n.ui(
                        "系统暂未放行快捷键监听，请在「系统设置 → 辅助功能」中移除并重新勾选 LumaDial 后重试。",
                        en: "macOS has not enabled the event tap. Remove and re-enable LumaDial in System Settings → Accessibility, then retry."
                    ),
                    buttonTitle: L10n.ui("重试监听", en: "Retry")
                ) {
                    mediaKeyInterceptor.syncTapState()
                }
            }
        }

        Section(L10n.ui("亮度键 (F1 / F2)", en: "Brightness Keys (F1 / F2)")) {
            iconSwitchRow(
                symbol: "sun.max.fill",
                color: .orange,
                title: L10n.ui("接管亮度键", en: "Intercept Brightness Keys"),
                caption: L10n.ui(
                    "光标在内置屏时原样放行给 macOS，在外置屏时调节外接显示器（按住 Option+Shift 支持精细微调）。",
                    en: "Passes through to macOS on the built-in display and adjusts external displays via DDC (hold Option+Shift for fine steps)."
                ),
                isDisabled: !isTrusted,
                isOn: Binding(
                    get: { isTrusted && preferences.enableBrightnessKeys },
                    set: { newValue in
                        guard isTrusted else { return }
                        preferences.enableBrightnessKeys = newValue
                        mediaKeyInterceptor.syncTapState()
                    }
                )
            )

            SettingsRowLayout(
                symbol: "cursorarrow.motionlines",
                color: .blue,
                title: L10n.ui("目标屏幕判定方式", en: "Target Display Rule"),
                caption: L10n.ui(
                    "决定按下 F1 / F2 时控制哪一块屏幕。",
                    en: "Choose which display responds when pressing F1 / F2."
                ),
                showCaption: preferences.showHelpCaptions
            ) {
                NativeBorderedPopUp(
                    options: BrightnessKeyTargetMode.allCases.map { .init(value: $0, title: $0.localizedTitle) },
                    selection: $preferences.brightnessKeyTargetMode,
                    isDisabled: !(isTrusted && preferences.enableBrightnessKeys)
                )
            }
            .opacity((isTrusted && preferences.enableBrightnessKeys) ? 1.0 : 0.5)
        }
        .onAppear {
            mediaKeyInterceptor.beginWatchingTrust()
        }
        .onDisappear {
            mediaKeyInterceptor.endWatchingTrust()
        }

        Section(L10n.ui("音量键 (F10–F12)", en: "Volume Keys (F10–F12)")) {
            iconSwitchRow(
                symbol: "speaker.wave.2.fill",
                color: .teal,
                title: L10n.ui("接管外接显示器音量键", en: "Intercept External Display Volume Keys"),
                caption: L10n.ui(
                    "仅当 macOS 默认音频输出切换至外接显示器时通过 DDC 调音量，内置扬声器与 AirPods 不受影响。",
                    en: "Adjusts external display volume via DDC only when macOS routes audio to that display. MacBook speakers and AirPods remain untouched."
                ),
                isDisabled: !isTrusted,
                isOn: Binding(
                    get: { isTrusted && preferences.enableVolumeKeysForExternalAudio },
                    set: { newValue in
                        guard isTrusted else { return }
                        preferences.enableVolumeKeysForExternalAudio = newValue
                        mediaKeyInterceptor.syncTapState()
                    }
                )
            )
        }

        Section(L10n.ui("屏幕提示浮层", en: "On-Screen HUD")) {
            iconSwitchRow(
                symbol: "macwindow",
                color: .indigo,
                title: L10n.ui("调节时显示液态玻璃浮层", en: "Show Liquid Glass HUD"),
                caption: L10n.ui(
                    "通过键盘快捷键调节外接显示器亮度或音量时，在目标屏幕下方居中弹出原生液态玻璃提示条。",
                    en: "Display a native Liquid Glass OSD overlay at the bottom center of the target monitor when using media keys."
                ),
                isDisabled: !isTrusted,
                isOn: Binding(
                    get: { isTrusted && preferences.showLiquidGlassHUD },
                    set: { newValue in
                        guard isTrusted else { return }
                        preferences.showLiquidGlassHUD = newValue
                    }
                )
            )

            iconActionRow(
                symbol: "eye.fill",
                color: .blue,
                title: L10n.ui("浮层样式预览", en: "Preview HUD Overlay"),
                caption: L10n.ui(
                    "立即在屏幕上预览 macOS 26/27 液态玻璃亮度提示条效果。",
                    en: "Show a live preview of the native Liquid Glass OSD overlay on screen."
                ),
                buttonTitle: L10n.ui("预览浮层", en: "Preview HUD"),
                action: onPreviewHUD
            )
        }
    }

    // MARK: - 6. About

    private static let bundledAppIcon: NSImage? = {
        guard Bundle.main.url(forResource: "AppIcon", withExtension: "icns") != nil else {
            return nil
        }
        return NSApplication.shared.applicationIconImage
    }()

    private static let appVersionLabel: String = {
        let info = Bundle.main.infoDictionary
        if let ver = info?["CFBundleShortVersionString"] as? String, !ver.isEmpty {
            if let build = info?["CFBundleVersion"] as? String, !build.isEmpty {
                return "\(ver) build \(build) · Apple Silicon"
            }
            return "\(ver) · Apple Silicon"
        }
        return "dev · Apple Silicon"
    }()

    @ViewBuilder
    var aboutSettingsSections: some View {
        Section(L10n.ui("应用信息", en: "Application")) {
            HStack(alignment: .center, spacing: 12) {
                if let appIcon = Self.bundledAppIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                        .frame(width: 28, height: 28)
                } else {
                    SettingsRowIconBadge(symbolName: "dial.medium", color: .blue)
                }

                HStack(alignment: .center, spacing: 12) {
                    Text("LumaDial")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 12)
                    Text(Self.appVersionLabel)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(minHeight: 28)
            }
            .padding(.vertical, 3)

            iconActionRow(
                symbol: "power.circle.fill",
                color: .red,
                title: L10n.ui("退出应用", en: "Quit Application"),
                caption: L10n.ui(
                    "结束后台菜单栏常驻进程并恢复所有软件调光遮罩。",
                    en: "Stop the menu bar background process and clear all software dimming overlays."
                ),
                buttonTitle: L10n.ui("退出 LumaDial", en: "Quit LumaDial"),
                isDestructive: true,
                action: onQuit
            )
        }

        Section(L10n.ui("兼容性与致谢", en: "Compatibility & Credits")) {
            NavigationLink {
                brandCompatibilityDetailPage
            } label: {
                SettingsRowLayout(
                    symbol: "display.2",
                    color: .indigo,
                    title: L10n.ui("多品牌 DDC/CI 兼容清单", en: "Multi-Brand DDC/CI Compatibility"),
                    showCaption: false
                ) {
                    Text(L10n.ui("15+ 品牌 · MCCS 2.2", en: "15+ Brands · MCCS 2.2"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                openSourceAcknowledgmentsPage
            } label: {
                SettingsRowLayout(
                    symbol: "doc.text.fill",
                    color: .gray,
                    title: L10n.ui("开源致谢与许可", en: "Open-Source Acknowledgments"),
                    showCaption: false
                ) {
                    Text("MIT License")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Native Push Subpages for About

    private var brandCompatibilityDetailPage: some View {
        Form {
            Section(L10n.ui("专有协议与硬件专项适配", en: "Brand-Specific & Verified Profiles")) {
                iconInfoRow(
                    symbol: "checkmark.seal.fill",
                    color: .blue,
                    title: "AOC / Philips (TPV)",
                    trailing: L10n.ui("已实测验证", en: "Verified"),
                    caption: L10n.ui(
                        "针对 AOC U27U2DP Ultra 硬件实测深度适配 Type-C (0x15)、7 种情景模式、色温、OSD 按键锁与菜单语言、缩放及暗部 RGB 黑场；通用 AOC/Philips 兼容 0x15/0x1B 输入源。",
                        en: "Hardware-verified on AOC U27U2DP Ultra (USB-C 0x15, 7 picture modes, color presets, OSD lock & language, scaling, and RGB black levels); generic AOC/Philips profiles support 0x15/0x1B."
                    )
                )
                iconInfoRow(
                    symbol: "display",
                    color: .indigo,
                    title: "Dell UltraSharp / P / S",
                    trailing: "USB-C 0x19/0x1B",
                    caption: L10n.ui(
                        "支持 USB-C / Thunderbolt 双输入源、Dell 情景模式及 KVM 上行切换指令 (0xE7) 识别。",
                        en: "Supports dual USB-C / Thunderbolt inputs, Dell picture modes, and KVM upstream switch VCP (0xE7)."
                    )
                )
                iconInfoRow(
                    symbol: "cable.connector.horizontal",
                    color: .purple,
                    title: "LG UltraFine / UltraGear",
                    trailing: L10n.ui("支持 0xF4 备用切源", en: "0xF4 Alt Input"),
                    caption: L10n.ui(
                        "除标准 VCP 0x60 外，内置 LG 专用 0xF4（I²C 地址 0x50）备用输入源切换通道。",
                        en: "Supports both standard VCP 0x60 and LG's alternate 0xF4 input switching over I²C address 0x50."
                    )
                )
                iconInfoRow(
                    symbol: "waveform.path.ecg",
                    color: .orange,
                    title: "Samsung / EIZO",
                    trailing: L10n.ui("自动稳健时序", en: "Conservative Timing"),
                    caption: L10n.ui(
                        "自动启用放宽的 I²C 写入间隔与重试退避策略，避免慢速主控或扩展坞下丢包。",
                        en: "Automatically uses relaxed I²C intervals and extra retries to prevent dropped packets on slower scalers or docks."
                    )
                )
            }

            Section(L10n.ui("通用 MCCS 2.2 动态探测支持", en: "Universal MCCS 2.2 Dynamic Discovery")) {
                iconInfoRow(
                    symbol: "globe",
                    color: .teal,
                    title: "BenQ / ASUS / Lenovo / HP / ViewSonic / MSI / Acer / Gigabyte / Xiaomi / Sony",
                    trailing: "MCCS 2.2",
                    caption: L10n.ui(
                        "通过读取显示器 0xF3 Capabilities 自动解析全部可用 VCP 项与合法值；遇不透传 DDC/CI 的扩展坞或未开启 DDC 的显示器时自动回退平滑软件调光。",
                        en: "Dynamically parses monitor 0xF3 Capabilities for supported VCPs and values, with automatic software dimming fallback when DDC/CI is unavailable."
                    )
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L10n.ui("多品牌 DDC/CI 兼容清单", en: "Multi-Brand DDC/CI Compatibility"))
    }

    private var openSourceAcknowledgmentsPage: some View {
        Form {
            Section(L10n.ui("MIT 开源参考项目", en: "MIT-Licensed Open-Source References")) {
                acknowledgmentCardRow(
                    symbol: "doc.text.fill",
                    color: .blue,
                    title: "MonitorControl · Arm64DDC",
                    license: "MIT License",
                    detail: L10n.ui(
                        "参考了 Apple Silicon IORegistry 多属性加权匹配（EDID UUID / 管线 / 序列号 / 厂商码）、媒体键拦截与 CoreAudio 音频路由、虚拟与隔空播放屏幕过滤，以及非 DDC 通道软件调光回退策略。",
                        en: "Referenced for Apple Silicon IORegistry weighted display matching (EDID UUID, pipeline, serial, vendor), media key & CoreAudio routing, virtual/AirPlay filtering, and software dimming fallback."
                    ),
                    urlString: "https://github.com/MonitorControl/MonitorControl"
                )

                acknowledgmentCardRow(
                    symbol: "terminal.fill",
                    color: .teal,
                    title: "waydabber / m1ddc",
                    license: "MIT License",
                    detail: L10n.ui(
                        "参考了 Apple Silicon IOAVService 调用约定、多品牌 USB-C 输入源（0x60）值映射、Dell KVM (0xE7) 及 LG 备用输入切换（VCP 0xF4 / I²C 地址 0x50）。",
                        en: "Referenced for Apple Silicon IOAVService conventions, multi-brand USB-C input source (0x60) mappings, Dell KVM (0xE7), and LG alternate input switching (VCP 0xF4 / I²C address 0x50)."
                    ),
                    urlString: "https://github.com/waydabber/m1ddc"
                )
            }

            Section(L10n.ui("公开行业标准", en: "Public Industry Specifications")) {
                iconInfoRow(
                    symbol: "book.closed.fill",
                    color: .gray,
                    title: "VESA MCCS v2.2A & E-EDID 1.4",
                    trailing: L10n.ui("公开规范", en: "Open Standard"),
                    caption: L10n.ui(
                        "标准 VCP 功能码定义、DDC/CI 数据包帧结构与 XOR 校验规则、EDID 三字母 PnP 厂商码解码。",
                        en: "Standard VCP feature definitions, DDC/CI framing and XOR checksum rules, and 3-letter EDID PnP vendor ID decoding."
                    )
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L10n.ui("开源致谢与许可", en: "Open-Source Acknowledgments"))
    }

    private func acknowledgmentCardRow(
        symbol: String,
        color: Color,
        title: String,
        license: String,
        detail: String,
        urlString: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsRowIconBadge(symbolName: symbol, color: color)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                    Spacer()
                    Text(license)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Text(detail)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let url = URL(string: urlString) {
                    Link(destination: url) {
                        Label(L10n.ui("访问 GitHub 仓库", en: "Open GitHub Repository"), systemImage: "arrow.up.right.square")
                            .font(.system(size: 12))
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
