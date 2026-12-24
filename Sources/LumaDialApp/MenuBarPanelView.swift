import SwiftUI
import AppKit
import LumaDialDDC
import LumaDialDisplay

/// Surface A: Clean 100% native macOS 26/27 `MenuBarExtra(.window)` panel.
/// - Strict pixel grid: `14pt` outer padding, `20pt` leading icon column + `8pt` gap on EVERY row,
///   and flush right-edge alignment across percentages, sliders, pickers, switches, and keyboard shortcuts.
struct MenuBarPanelView: View {
    @Bindable var displayManager: DisplayManager
    @Bindable var preferences: AppPreferences

    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    private let menuPickerWidth: CGFloat = 148
    private let leadingIconWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let display = displayManager.selectedDisplay {
                externalDisplaySection(display)
                    .disabled(display.isResetting)

                if preferences.showBuiltInInMenuBar, displayManager.builtInDisplay.isAvailable {
                    Divider()
                    builtInBrightnessSection
                }
            } else {
                if displayManager.builtInDisplay.isAvailable {
                    builtInBrightnessSection
                    Divider()
                }

                // Standalone status row aligned to the exact same 20pt icon grid
                HStack(spacing: 8) {
                    Image(systemName: "display")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .frame(width: leadingIconWidth, height: 20, alignment: .center)
                    Text(displayManager.discoveryFailed
                         ? L10n.ui("无法检测显示器", en: "Display detection failed")
                         : L10n.ui("无外接显示器", en: "No External Display"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, 2)
            }

            Divider()
            standaloneFooterMenuRows
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 304)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Connected External Display

    @ViewBuilder
    private func externalDisplaySection(_ display: ExternalDisplayController) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "display")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: leadingIconWidth, height: 20, alignment: .center)

            if displayManager.displays.count > 1 {
                Picker("", selection: Binding(
                    get: { display.id },
                    set: { id in
                        displayManager.selectedDisplayID = id
                        if let selected = displayManager.selectedDisplay {
                            Task { await selected.refreshIfStale() }
                        }
                    }
                )) {
                    ForEach(displayManager.displays) { item in
                        Text(item.displayName).tag(item.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
            } else {
                Text(display.displayName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !display.hasCompletedInitialProbe {
                ProgressView().controlSize(.small)
            } else if display.isSoftwareDimmingOnly {
                if display.usesSoftwareDimmingOverlay {
                    Text(L10n.ui("软件调光", en: "Software"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                Toggle("", isOn: Binding(
                    get: { display.powerMode == 0x01 },
                    set: { shouldBeOn in
                        if shouldBeOn {
                            display.setPowerOn()
                        } else {
                            confirmAndStandby(display)
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .help(L10n.ui("显示器电源", en: "Display Power"))
            }
        }

        if let message = display.lastWriteError {
            Text(message).font(.caption).foregroundStyle(.red)
        }

        // Brightness & Volume stay at the top — independent of HDR picture lock
        VStack(spacing: 10) {
            let bReadout = display.usesSoftwareDimmingOverlay
                ? L10n.ui("软件 · \(display.brightnessPercent)%", en: "Soft · \(display.brightnessPercent)%")
                : "\(display.brightnessPercent)%"

            NativeMenuSliderRow(
                title: L10n.ui("亮度", en: "Brightness"),
                readout: bReadout,
                symbolName: "sun.max",
                value: display.effectiveBrightness,
                range: 0...display.effectiveMaxBrightness
            ) { newValue in
                display.setBrightness(newValue)
            }

            if preferences.showVolumeInMenuBar && display.supportsHardwareAudioVolume {
                let effectivelyMuted = display.supportsHardwareAudioMute && display.isMuted
                NativeMenuSliderRow(
                    title: L10n.ui("显示器音量", en: "Display Volume"),
                    readout: effectivelyMuted ? L10n.ui("已静音", en: "Muted") : "\(display.audioVolumePercent)%",
                    readoutIsWarning: effectivelyMuted,
                    symbolName: effectivelyMuted ? "speaker.slash" : "speaker.wave.2",
                    onSymbolTap: display.supportsHardwareAudioMute ? { display.toggleMute() } : nil,
                    value: display.audioVolume,
                    range: 0...display.maxAudioVolume,
                    isDisabled: effectivelyMuted
                ) { newValue in
                    display.setAudioVolume(newValue)
                }
            }
        }

        if display.isReady && !display.inputSourceOptions.isEmpty {
            Divider()

            nativeMenuPickerRow(
                title: L10n.ui("输入源", en: "Input Source"),
                symbolName: "cable.connector.horizontal",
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
                                "切换后当前 Mac 可能会失去该显示器画面与 DDC 控制通道。",
                                en: "Your Mac may lose video signal and DDC control on this display after switching."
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

        let hasPicturePickers = display.isReady
            && (!display.displayModeOptions.isEmpty || !display.colorPresetOptions.isEmpty)

        if display.hasCompletedInitialProbe && (display.supportsHDR || hasPicturePickers) {
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if display.supportsHDR {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(.secondary)
                            .frame(width: leadingIconWidth, height: 20, alignment: .center)
                        Text(L10n.ui("高动态范围 (HDR)", en: "High Dynamic Range (HDR)"))
                            .font(.system(size: 13))
                        Spacer()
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

                if hasPicturePickers {
                    if display.isHDREnabled {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .frame(width: leadingIconWidth, height: 20, alignment: .center)
                            Text(L10n.ui("画面与色彩", en: "Picture & Color"))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(L10n.ui("已被 HDR 模式锁定", en: "Locked by HDR"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        if !display.displayModeOptions.isEmpty {
                            nativeMenuPickerRow(
                                title: L10n.ui("情景模式", en: "Picture Mode"),
                                symbolName: "slider.horizontal.below.rectangle",
                                selection: Binding(
                                    get: { display.displayMode },
                                    set: { display.setDisplayMode($0) }
                                ),
                                options: display.displayModeOptions,
                                isDisabled: display.isHardwarePictureLocked
                            )
                        }

                        if !display.colorPresetOptions.isEmpty {
                            nativeMenuPickerRow(
                                title: L10n.ui("色温预设", en: "Color Preset"),
                                symbolName: "thermometer.medium",
                                selection: Binding(
                                    get: { display.colorPreset },
                                    set: { display.setColorPreset($0) }
                                ),
                                options: display.colorPresetOptions,
                                isDisabled: display.isHardwarePictureLocked
                            )
                        }
                    }
                }
            }
        }
    }

    private func nativeMenuPickerRow(
        title: String,
        symbolName: String,
        selection: Binding<UInt8>,
        options: [VCPOption],
        isDisabled: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: leadingIconWidth, height: 20, alignment: .center)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Picker("", selection: selection) {
                if !options.contains(where: { $0.value == selection.wrappedValue }) {
                    Text(String(format: "0x%02X", selection.wrappedValue)).tag(selection.wrappedValue).disabled(true)
                }
                ForEach(options) { opt in
                    Text(opt.localizedTitle).tag(opt.value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.regular)
            .frame(width: menuPickerWidth, alignment: .trailing)
            .disabled(isDisabled)
        }
        .opacity(isDisabled ? 0.52 : 1.0)
    }

    // MARK: - Built-in Display (Exact Same 20pt Leading Icon Column)

    private var builtInBrightnessSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: leadingIconWidth, height: 20, alignment: .center)
                Text(displayManager.builtInDisplay.displayName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(displayManager.builtInDisplay.brightness)%")
                    .font(.system(size: 12.5, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "sun.max")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: leadingIconWidth, height: 20, alignment: .center)

                Slider(
                    value: Binding(
                        get: { Double(displayManager.builtInDisplay.brightness) },
                        set: { newVal in
                            let rounded = Int(newVal.rounded())
                            if rounded != displayManager.builtInDisplay.brightness {
                                displayManager.builtInDisplay.setBrightness(rounded)
                            }
                        }
                    ),
                    in: 0...100
                )
                .controlSize(.regular)
            }
        }
    }

    // MARK: - Standalone Footer Rows (Exact Left/Right Edge Alignment, Zero Bezel Inset Drift)

    private var standaloneFooterMenuRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let display = displayManager.selectedDisplay, display.isReady, !display.isResetting {
                standaloneMenuActionRow(
                    title: L10n.ui("待机熄屏", en: "Put Display to Sleep"),
                    symbolName: "moon.zzz"
                ) {
                    confirmAndStandby(display)
                }
            }

            standaloneMenuActionRow(
                title: L10n.ui("设置…", en: "Settings…"),
                symbolName: "gearshape",
                shortcut: "⌘,",
                action: onOpenSettings
            )

            standaloneMenuActionRow(
                title: L10n.ui("退出 LumaDial", en: "Quit LumaDial"),
                symbolName: "power",
                shortcut: "⌘Q",
                action: onQuit
            )
        }
    }

    private func standaloneMenuActionRow(
        title: String,
        symbolName: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbolName)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: leadingIconWidth, height: 20, alignment: .center)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func confirmAndStandby(_ display: ExternalDisplayController) {
        if ConfirmationAlerts.confirm(
            title: L10n.ui(
                "让 \(display.displayName) 进入待机熄屏？",
                en: "Put \(display.displayName) into standby?"
            ),
            message: L10n.ui(
                "部分显示器进入 DDC 待机后，可能需要按机身电源键或重新插拔唤醒。",
                en: "Some monitors may require pressing the physical power button or reconnecting the cable to wake."
            ),
            confirmTitle: L10n.ui("待机熄屏", en: "Standby")
        ) {
            display.setStandby()
        }
    }
}
