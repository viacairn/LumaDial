//
//  AudioRoutingMonitor.swift
//  LumaDialDisplay
//
//  Inspects macOS CoreAudio default output device to guarantee zero-conflict F10-F12 volume key routing:
//  only intercepts volume keys when the active macOS default audio output is an external DisplayPort / HDMI
//  monitor lacking native macOS software/hardware volume control (leaving MacBook speakers, AirPods, and USB DACs untouched).
//
//  Open-source reference (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — CoreAudio external display transport detection.
//

import Foundation
import CoreAudio

public struct DefaultAudioOutputInfo: Sendable, Equatable {
    public let deviceID: AudioDeviceID
    public let name: String
    public let transportType: UInt32
    public let supportsNativeVolume: Bool

    public var isExternalDisplayTransport: Bool {
        transportType == kAudioDeviceTransportTypeDisplayPort
            || transportType == kAudioDeviceTransportTypeHDMI
            || transportType == kAudioDeviceTransportTypeThunderbolt
    }

    public init(
        deviceID: AudioDeviceID,
        name: String,
        transportType: UInt32,
        supportsNativeVolume: Bool
    ) {
        self.deviceID = deviceID
        self.name = name
        self.transportType = transportType
        self.supportsNativeVolume = supportsNativeVolume
    }
}

public enum AudioRoutingMonitor {
    /// Returns the current macOS default audio output device metadata.
    public static func currentDefaultOutput() -> DefaultAudioOutputInfo? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }

        let name = deviceName(for: deviceID) ?? "Unknown Audio Output"
        let transport = transportType(for: deviceID)
        let nativeVol = supportsSettableVolume(for: deviceID)
        return DefaultAudioOutputInfo(
            deviceID: deviceID,
            name: name,
            transportType: transport,
            supportsNativeVolume: nativeVol
        )
    }

    /// Matches the current CoreAudio output device against connected DDC external displays.
    /// Returns the matched `ExternalDisplayController` ONLY when F10–F12 should be routed via DDC.
    @MainActor
    public static func matchedExternalDisplayForVolumeKey(
        displays: [ExternalDisplayController],
        audioOutput: DefaultAudioOutputInfo? = currentDefaultOutput()
    ) -> ExternalDisplayController? {
        guard let output = audioOutput else { return nil }
        let ddcDisplays = displays.filter { !$0.isSoftwareDimmingOnly }
        guard !ddcDisplays.isEmpty else { return nil }

        // Never hijack volume keys when macOS already natively controls volume (MacBook speakers, AirPods, USB DACs).
        if output.supportsNativeVolume && !output.isExternalDisplayTransport {
            return nil
        }

        let normalizedAudio = output.name.lowercased()

        // 1. Direct name match between CoreAudio device name and display name / EDID model.
        if let exact = ddcDisplays.first(where: { display in
            let candidates = [display.displayName, display.edidName, display.capabilities?.modelName ?? ""]
                .map { $0.lowercased() }
                .filter { !$0.isEmpty }
            return candidates.contains { cand in
                normalizedAudio.contains(cand) || cand.contains(normalizedAudio)
            }
        }) {
            return exact
        }

        // 2. If transport is DisplayPort / HDMI without native macOS volume and only one DDC display is connected.
        if output.isExternalDisplayTransport && !output.supportsNativeVolume && ddcDisplays.count == 1 {
            return ddcDisplays.first
        }

        return nil
    }

    private static func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName)
        guard status == noErr, let str = cfName?.takeRetainedValue() else {
            return nil
        }
        return str as String
    }

    private static func transportType(for deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : 0
    }

    private static func supportsSettableVolume(for deviceID: AudioDeviceID) -> Bool {
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &address) {
                var isSettable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr, isSettable.boolValue {
                    return true
                }
            }
        }
        return false
    }
}
