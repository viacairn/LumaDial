//
//  MediaKeyInterceptor.swift
//  LumaDialDisplay
//
//  Non-conflicting macOS media key router (F1/F2 brightness + F10/F11/F12 volume) using `CGEvent.tapCreate`.
//  - Built-in display brightness keys and native MacBook/AirPods audio volume keys pass straight through untouched.
//  - External monitor keys route cleanly to DDC/CI (or Software Dimming in HDR/non-DDC mode) and invoke the HUD callback.
//
//  Open-source reference (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — NX_SYSDEFINED media key tap & Option+Shift fine step.
//

import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import LumaDialDDC

public enum MediaKeyHUDKind: Sendable, Equatable {
    case brightness(percent: Int, isSoftware: Bool)
    case volume(percent: Int, isMuted: Bool)
}

public struct MediaKeyHUDEvent: Sendable, Equatable {
    public let displayID: CGDirectDisplayID
    public let displayName: String
    public let kind: MediaKeyHUDKind

    public init(displayID: CGDirectDisplayID, displayName: String, kind: MediaKeyHUDKind) {
        self.displayID = displayID
        self.displayName = displayName
        self.kind = kind
    }
}

/// Manages the macOS `CGEventTap` for system media keys (`NX_SYSDEFINED`).
@MainActor
@Observable
public final class MediaKeyInterceptor {
    // Standard IOKit/hidsystem/ev_keymap.h NX_KEYTYPE values
    private static let nxKeyTypeSoundUp: Int32 = 0
    private static let nxKeyTypeSoundDown: Int32 = 1
    private static let nxKeyTypeBrightnessUp: Int32 = 2
    private static let nxKeyTypeBrightnessDown: Int32 = 3
    private static let nxKeyTypeMute: Int32 = 7
    private static let nxSysDefinedEventType: UInt32 = 14
    private static let nxAuxControlSubtype: Int16 = 8

    public enum TapStatusReason: Sendable, Equatable {
        case accessibilityRequired
        case tapCreationFailed
    }

    public private(set) var isAccessibilityTrusted: Bool = false
    public private(set) var isTapActive: Bool = false
    public private(set) var statusReason: TapStatusReason?

    public var lastStatusNote: String? {
        switch statusReason {
        case .accessibilityRequired:
            return L10n.ui(
                "需要授予「辅助功能」权限以监听亮度/音量快捷键。",
                en: "Accessibility permission is required to listen for brightness and volume keys."
            )
        case .tapCreationFailed:
            return L10n.ui(
                "系统暂未放行快捷键监听，请在「系统设置 → 辅助功能」中重新勾选 LumaDial。",
                en: "macOS has not enabled the media key tap. Remove and re-enable LumaDial in System Settings → Accessibility."
            )
        case nil:
            return nil
        }
    }

    private weak var displayManager: DisplayManager?
    private weak var preferences: AppPreferences?
    private var onHUDEvent: ((MediaKeyHUDEvent) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var trustPollTimer: Timer?

    public init() {
        refreshTrustStatus()
    }

    isolated deinit {
        stopTap()
    }

    /// Only intercept unmodified media keys or `Option+Shift` fine-step adjustments,
    /// passing macOS system shortcuts (`Option+F1/F2`, `Command+F1`, `Option+F10-F12`) straight through.
    public nonisolated static func shouldInterceptModifiers(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        let relevant = modifiers.intersection([.shift, .option, .command, .control])
        return relevant.isEmpty || relevant == [.shift, .option]
    }

    public func configure(
        displayManager: DisplayManager,
        preferences: AppPreferences,
        onHUDEvent: @escaping (MediaKeyHUDEvent) -> Void
    ) {
        self.displayManager = displayManager
        self.preferences = preferences
        self.onHUDEvent = onHUDEvent
        syncTapState()
    }

    public func refreshTrustStatus() {
        isAccessibilityTrusted = AXIsProcessTrusted()
    }

    /// Watches Accessibility trust state while the Keyboard & Audio settings pane is open
    /// so granting permission in System Settings unlocks the media-key switches automatically.
    public func beginWatchingTrust() {
        refreshTrustStatus()
        if isAccessibilityTrusted {
            stopTrustPolling()
            syncTapState()
        } else {
            startTrustPollingIfNeeded()
        }
    }

    public func endWatchingTrust() {
        if preferences?.enableBrightnessKeys != true && preferences?.enableVolumeKeysForExternalAudio != true {
            stopTrustPolling()
        }
    }

    /// Prompts macOS Accessibility permission dialog or opens System Settings -> Privacy & Security -> Accessibility.
    public func requestAccessibilityPermission() {
        let promptKey = "AXTrustedCheckOptionPrompt"
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshTrustStatus()

        if !isAccessibilityTrusted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startTrustPollingIfNeeded()
    }

    public func syncTapState() {
        refreshTrustStatus()
        let wantsTap = (preferences?.enableBrightnessKeys ?? false)
            || (preferences?.enableVolumeKeysForExternalAudio ?? false)

        if !wantsTap {
            stopTap()
            stopTrustPolling()
            statusReason = nil
            return
        }

        if !isAccessibilityTrusted {
            stopTap()
            statusReason = .accessibilityRequired
            startTrustPollingIfNeeded()
            return
        }

        stopTrustPolling()
        startTapIfNeeded()
    }

    private func startTapIfNeeded() {
        guard eventTap == nil else {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            isTapActive = true
            statusReason = nil
            return
        }

        let mask = CGEventMask(1 << Self.nxSysDefinedEventType)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(cgEvent)
                }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                return interceptor.handleCGEvent(type: type, cgEvent: cgEvent)
            },
            userInfo: userInfo
        ) else {
            isTapActive = false
            statusReason = .tapCreationFailed
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isTapActive = true
        self.statusReason = nil
    }

    public func stopTap() {
        stopTrustPolling()
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isTapActive = false
    }

    private func startTrustPollingIfNeeded() {
        guard trustPollTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshTrustStatus()
                if self.isAccessibilityTrusted {
                    self.syncTapState()
                }
            }
        }
        t.tolerance = 0.3
        trustPollTimer = t
    }

    private func stopTrustPolling() {
        trustPollTimer?.invalidate()
        trustPollTimer = nil
    }

    // MARK: - Event Handling (Main RunLoop)

    private func handleCGEvent(type: CGEventType, cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        guard type.rawValue == Self.nxSysDefinedEventType,
              let nsEvent = NSEvent(cgEvent: cgEvent),
              nsEvent.subtype.rawValue == Self.nxAuxControlSubtype else {
            return Unmanaged.passUnretained(cgEvent)
        }

        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        let isKeyUp = (keyState == 0x0B)

        guard isKeyDown || isKeyUp else {
            return Unmanaged.passUnretained(cgEvent)
        }

        let modifiers = nsEvent.modifierFlags.intersection([.shift, .option, .command, .control])
        guard Self.shouldInterceptModifiers(modifiers) else {
            return Unmanaged.passUnretained(cgEvent)
        }
        let fineStep = modifiers == [.shift, .option]

        // 1. Brightness keys (F1 / F2)
        if (keyCode == Self.nxKeyTypeBrightnessUp || keyCode == Self.nxKeyTypeBrightnessDown),
           preferences?.enableBrightnessKeys == true,
           let target = resolveTargetExternalDisplayForBrightness() {
            if isKeyDown {
                let applied = target.stepBrightness(
                    up: keyCode == Self.nxKeyTypeBrightnessUp,
                    fine: fineStep
                )
                if applied && preferences?.showLiquidGlassHUD == true {
                    onHUDEvent?(MediaKeyHUDEvent(
                        displayID: target.id,
                        displayName: target.displayName,
                        kind: .brightness(percent: target.brightnessPercent, isSoftware: target.usesSoftwareDimmingOverlay)
                    ))
                }
            }
            return nil // Consume both keyDown and keyUp so macOS doesn't also touch Built-in brightness.
        }

        // 2. Volume / Mute keys (F10 / F11 / F12)
        if (keyCode == Self.nxKeyTypeSoundUp || keyCode == Self.nxKeyTypeSoundDown || keyCode == Self.nxKeyTypeMute),
           preferences?.enableVolumeKeysForExternalAudio == true,
           let displays = displayManager?.displays,
           let target = AudioRoutingMonitor.matchedExternalDisplayForVolumeKey(displays: displays) {
            let canHandleKey = (keyCode == Self.nxKeyTypeMute)
                ? target.supportsHardwareAudioMute
                : target.supportsHardwareAudioVolume
            guard canHandleKey else {
                return Unmanaged.passUnretained(cgEvent)
            }
            if isKeyDown {
                if keyCode == Self.nxKeyTypeMute {
                    target.toggleMute()
                } else {
                    let step = ExternalDisplayController.scaledStep(
                        maxValue: target.maxAudioVolume,
                        fine: fineStep
                    )
                    let delta = (keyCode == Self.nxKeyTypeSoundUp) ? step : -step
                    let nextVol = min(max(0, target.audioVolume + delta), target.maxAudioVolume)
                    target.setAudioVolume(nextVol)
                }
                if preferences?.showLiquidGlassHUD == true {
                    onHUDEvent?(MediaKeyHUDEvent(
                        displayID: target.id,
                        displayName: target.displayName,
                        kind: .volume(percent: target.audioVolumePercent, isMuted: target.isMuted)
                    ))
                }
            }
            return nil
        }

        return Unmanaged.passUnretained(cgEvent)
    }

    private func resolveTargetExternalDisplayForBrightness() -> ExternalDisplayController? {
        guard let displayManager, !displayManager.displays.isEmpty else { return nil }
        let mode = preferences?.brightnessKeyTargetMode ?? .cursorScreen

        switch mode {
        case .externalOnly:
            return displayManager.selectedDisplay

        case .cursorScreen:
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
                  let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return nil
            }
            if CGDisplayIsBuiltin(displayID) != 0 {
                return nil // Pass straight through to macOS native Built-in display brightness!
            }
            return displayManager.displays.first(where: { $0.id == displayID })

        case .focusedWindow:
            guard let screen = NSScreen.main,
                  let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return nil
            }
            if CGDisplayIsBuiltin(displayID) != 0 {
                return nil
            }
            return displayManager.displays.first(where: { $0.id == displayID })
        }
    }
}
