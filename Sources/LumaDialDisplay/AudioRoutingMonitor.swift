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
        guard let output = audioOutput, output.isExternalDisplayTransport,
              !output.supportsNativeVolume, !displays.isEmpty else { return nil }

        let normalizedAudio = output.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Exact case-insensitive name match across ALL connected displays first
        //    (prevents "U2723QE" from matching an earlier-enumerated "U2723Q").
        let names = displays.map { display in
            [display.displayName, display.edidName, display.capabilities?.modelName ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        }
        let exactMatches = displays.indices.filter { names[$0].contains(normalizedAudio) }
        if exactMatches.count == 1 {
            let display = displays[exactMatches[0]]
            return display.supportsHardwareAudio ? display : nil
        }
        if exactMatches.count > 1 {
            return nil
        }

        // 2. Fuzzy substring match only when unambiguous (exactly one display matches).
        let fuzzyMatches = displays.indices.filter { index in
            names[index].contains { cand in
                !normalizedAudio.isEmpty && (normalizedAudio.contains(cand) || cand.contains(normalizedAudio))
            }
        }
        if fuzzyMatches.count == 1 {
            let display = displays[fuzzyMatches[0]]
            return display.supportsHardwareAudio ? display : nil
        }
        if fuzzyMatches.count > 1 {
            return nil
        }

        // 3. Single-display fallback ONLY when genuinely one external display is connected.
        if displays.count == 1 {
            let only = displays[0]
            return only.supportsHardwareAudio ? only : nil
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
