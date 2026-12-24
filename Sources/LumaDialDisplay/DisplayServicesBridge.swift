import Foundation
import CoreGraphics
import Darwin

/// Runtime bridge to Apple's `DisplayServices.framework` for reading and setting native macOS display brightness.
/// Used for MacBook built-in Liquid Retina displays AND external monitors with native macOS brightness
/// (such as macOS 26/27 HDR/EDR displays and Apple Studio Display / Pro Display XDR).
public enum DisplayServicesBridge {
    private final class Symbols: @unchecked Sendable {
        static let shared = Symbols()

        typealias CanChangeFn = @convention(c) (CGDirectDisplayID) -> Bool
        typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

        let canChangeBrightness: CanChangeFn?
        let getBrightness: GetBrightnessFn?
        let setBrightness: SetBrightnessFn?

        private init() {
            let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
            self.canChangeBrightness = Self.load(handle, "DisplayServicesCanChangeBrightness")
            self.getBrightness = Self.load(handle, "DisplayServicesGetBrightness")
            self.setBrightness = Self.load(handle, "DisplayServicesSetBrightness")
        }

        private static func load<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
            guard let handle, let sym = dlsym(handle, name) else { return nil }
            return unsafeBitCast(sym, to: T.self)
        }
    }

    public static var isAvailable: Bool {
        Symbols.shared.getBrightness != nil && Symbols.shared.setBrightness != nil
    }

    public static func canChangeBrightness(for displayID: CGDirectDisplayID) -> Bool {
        Symbols.shared.canChangeBrightness?(displayID) ?? false
    }

    /// Reads the exact macOS perceptual brightness (`0...100`) shown in System Settings → Displays.
    public static func getBrightnessPercent(for displayID: CGDirectDisplayID) -> Int? {
        guard let getFn = Symbols.shared.getBrightness else { return nil }
        var raw: Float = 0
        guard getFn(displayID, &raw) == 0, raw.isFinite else { return nil }
        return Int((min(max(raw, 0), 1) * 100).rounded())
    }

    /// Writes native macOS perceptual brightness (`0...100`), staying in lockstep with System Settings → Displays.
    @discardableResult
    public static func setBrightnessPercent(_ percent: Int, for displayID: CGDirectDisplayID) -> Bool {
        guard let setFn = Symbols.shared.setBrightness else { return false }
        let clamped = min(max(0, percent), 100)
        return setFn(displayID, Float(clamped) / 100.0) == 0
    }
}
